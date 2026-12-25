import Foundation
import Combine

struct FlashedModule: Identifiable, Codable, Hashable {
    enum ModuleKind: String, Codable {
        case kernelsu = "KernelSU Module"
        case magisk = "Magisk Module"
        case gapps = "GApps / System Addon"
        case overlay = "System Overlay ZIP"
    }

    let id: UUID
    let moduleId: String
    let name: String
    let version: String
    let author: String
    let descriptionText: String
    let kind: ModuleKind
    let extractedPaths: [String]
    let hasPostFsData: Bool
    let hasServiceScript: Bool
    let postFsDataPreview: String?
    let serviceScriptPreview: String?
    let installedAt: Date
    var enabled: Bool
}

struct OverlaySnapshot: Identifiable, Codable, Hashable {
    let id: UUID
    let label: String
    let fileCount: Int
    let createdAt: Date
    let folderName: String
}

final class RecoveryZipFlasher: ObservableObject {
    @Published var isFlashing = false
    @Published var flashLogs: [String] = []
    @Published var flashedModules: [FlashedModule] = []
    @Published var snapshots: [OverlaySnapshot] = []
    @Published var safeModeTriggered = false
    @Published var failedBootCount = 0

    private let fm = FileManager.default
    private let failedBootKey = "dev.droidpod.failedBootCount"

    init() {
        failedBootCount = UserDefaults.standard.integer(forKey: failedBootKey)
        safeModeTriggered = failedBootCount >= 3
    }

    func recordBootAttempt() {
        failedBootCount += 1
        UserDefaults.standard.set(failedBootCount, forKey: failedBootKey)
        safeModeTriggered = failedBootCount >= 3
    }

    func markBootSucceeded() {
        failedBootCount = 0
        UserDefaults.standard.set(0, forKey: failedBootKey)
        safeModeTriggered = false
    }

    func loadState(overlayFS: OverlayFSManager) {
        loadModules(overlayFS: overlayFS)
        loadSnapshots(overlayFS: overlayFS)
    }

    func loadModules(overlayFS: OverlayFSManager) {
        let manifestURL = overlayFS.recoveryDir.appendingPathComponent("modules.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([FlashedModule].self, from: data) else {
            flashedModules = []
            return
        }
        flashedModules = decoded
    }

    func loadSnapshots(overlayFS: OverlayFSManager) {
        let snapURL = overlayFS.recoveryDir.appendingPathComponent("snapshots.json")
        guard let data = try? Data(contentsOf: snapURL),
              let decoded = try? JSONDecoder().decode([OverlaySnapshot].self, from: data) else {
            snapshots = []
            return
        }
        snapshots = decoded
    }

    @MainActor
    func flashZip(from pickedURL: URL, overlayFS: OverlayFSManager) async -> Bool {
        isFlashing = true
        flashLogs = [
            "DroidPod TWRP Recovery v1.2 (OverlayFS + KernelSU/Magisk Engine)",
            "Opening package: \(pickedURL.lastPathComponent)"
        ]

        let granted = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if granted { pickedURL.stopAccessingSecurityScopedResource() }
            isFlashing = false
        }

        do {
            try overlayFS.prepareDirectories()
            let tempZipURL = overlayFS.recoveryDir.appendingPathComponent("staging.zip")
            if fm.fileExists(atPath: tempZipURL.path) {
                try fm.removeItem(at: tempZipURL)
            }
            try fm.copyItem(at: pickedURL, to: tempZipURL)

            let maxEntries = 2048
            var entries = [zip_entry_info_t](repeating: zip_entry_info_t(), count: maxEntries)
            let count = zip_list_entries(tempZipURL.path, &entries, Int32(maxEntries))

            if count <= 0 {
                appendLog("! Invalid or empty ZIP archive.")
                return false
            }

            appendLog("- Found \(count) archive entries")
            overlayFS.remountReadWrite()
            appendLog("- Mounted /system R/W via OverlayFS")

            var entryNames: [(index: Int, name: String)] = []
            for i in 0..<Int(count) {
                var raw = entries[i].name
                let name = withUnsafeBytes(of: &raw) { ptr -> String in
                    let bytes = ptr.prefix { $0 != 0 }
                    return String(bytes: bytes, encoding: .utf8) ?? ""
                }
                entryNames.append((i, name))
            }

            var moduleId = pickedURL.deletingPathExtension().lastPathComponent
                .lowercased()
                .replacingOccurrences(of: " ", with: "_")
            var moduleName = pickedURL.deletingPathExtension().lastPathComponent
            var moduleVersion = "1.0"
            var moduleAuthor = "Community"
            var moduleDesc = "Staged in OverlayFS upper layer."
            var kind: FlashedModule.ModuleKind = .overlay

            if let propEntry = entryNames.first(where: { $0.name == "module.prop" }) {
                var entryCopy = entries[propEntry.index]
                let sz = Int(entryCopy.uncompressed_size)
                var buf = [UInt8](repeating: 0, count: max(sz, 1))
                let read = zip_extract_entry_to_memory(tempZipURL.path, &entryCopy, &buf, buf.count)
                if read > 0, let propText = String(bytes: buf.prefix(Int(read)), encoding: .utf8) {
                    let parsed = parseModuleProp(propText)
                    moduleId = parsed["id"] ?? moduleId
                    moduleName = parsed["name"] ?? moduleName
                    moduleVersion = parsed["version"] ?? moduleVersion
                    moduleAuthor = parsed["author"] ?? moduleAuthor
                    moduleDesc = parsed["description"] ?? moduleDesc
                    let lowerAll = (propText + pickedURL.lastPathComponent).lowercased()
                    kind = (lowerAll.contains("kernelsu") || lowerAll.contains("ksu")) ? .kernelsu : .magisk
                    appendLog("- Detected \(kind.rawValue): \(moduleName) (\(moduleVersion))")
                }
            } else if entryNames.contains(where: {
                $0.name.lowercased().contains("gapps") ||
                $0.name.hasPrefix("Core/") ||
                $0.name.hasPrefix("GApps/") ||
                $0.name.hasPrefix("product/") ||
                $0.name.hasPrefix("system_ext/")
            }) {
                kind = .gapps
                appendLog("- Detected GApps / System Addon payload")
            }

            var postFsPreview: String?
            var servicePreview: String?

            if let postEntry = entryNames.first(where: { $0.name == "post-fs-data.sh" }) {
                var copy = entries[postEntry.index]
                let sz = min(Int(copy.uncompressed_size), 4096)
                var buf = [UInt8](repeating: 0, count: max(sz, 1))
                let read = zip_extract_entry_to_memory(tempZipURL.path, &copy, &buf, buf.count)
                if read > 0 {
                    postFsPreview = String(bytes: buf.prefix(Int(read)), encoding: .utf8)
                    appendLog("- Indexed post-fs-data.sh hook")
                }
            }

            if let svcEntry = entryNames.first(where: { $0.name == "service.sh" }) {
                var copy = entries[svcEntry.index]
                let sz = min(Int(copy.uncompressed_size), 4096)
                var buf = [UInt8](repeating: 0, count: max(sz, 1))
                let read = zip_extract_entry_to_memory(tempZipURL.path, &copy, &buf, buf.count)
                if read > 0 {
                    servicePreview = String(bytes: buf.prefix(Int(read)), encoding: .utf8)
                    appendLog("- Indexed service.sh hook")
                }
            }

            if let scriptEntry = entryNames.first(where: { $0.name == "META-INF/com/google/android/updater-script" }) {
                var entryCopy = entries[scriptEntry.index]
                let sz = Int(entryCopy.uncompressed_size)
                var buf = [UInt8](repeating: 0, count: max(sz, 1))
                let read = zip_extract_entry_to_memory(tempZipURL.path, &entryCopy, &buf, buf.count)
                if read > 0, let script = String(bytes: buf.prefix(Int(read)), encoding: .utf8) {
                    appendLog("- Parsing updater-script directives...")
                    applyUpdaterScript(script, overlayFS: overlayFS)
                }
            }

            var extractedPaths: [String] = []
            for item in entryNames {
                let entry = entries[item.index]
                if entry.is_directory { continue }
                guard let mappedPath = mapZipEntryToAndroidPath(item.name) else { continue }

                let destURL = overlayFS.upperDir.appendingPathComponent(mappedPath)
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                var mutableEntry = entry
                if zip_extract_entry_to_file(tempZipURL.path, &mutableEntry, destURL.path) {
                    let vfsPath = "/\(mappedPath)"
                    extractedPaths.append(vfsPath)
                    if extractedPaths.count <= 25 || vfsPath.hasSuffix(".apk") {
                        appendLog("  + \(vfsPath)")
                    }
                }
            }

            if extractedPaths.count > 25 {
                appendLog("  ... and \(extractedPaths.count - 25) more files extracted")
            }

            try? fm.removeItem(at: tempZipURL)
            overlayFS.refreshDeltas()

            let record = FlashedModule(
                id: UUID(),
                moduleId: moduleId,
                name: moduleName,
                version: moduleVersion,
                author: moduleAuthor,
                descriptionText: moduleDesc,
                kind: kind,
                extractedPaths: extractedPaths,
                hasPostFsData: postFsPreview != nil,
                hasServiceScript: servicePreview != nil,
                postFsDataPreview: postFsPreview,
                serviceScriptPreview: servicePreview,
                installedAt: Date(),
                enabled: true
            )
            flashedModules.insert(record, at: 0)
            saveModules(overlayFS: overlayFS)
            appendLog("- Flash complete! \(extractedPaths.count) files staged in OverlayFS.")
            return true
        } catch {
            appendLog("! Flash error: \(error.localizedDescription)")
            return false
        }
    }

    func toggleModule(_ module: FlashedModule, overlayFS: OverlayFSManager) {
        guard let idx = flashedModules.firstIndex(where: { $0.id == module.id }) else { return }
        flashedModules[idx].enabled.toggle()
        let isEnabled = flashedModules[idx].enabled

        // Mirror KernelSU/Magisk disable flag inside OverlayFS
        let markerRel = "data/adb/modules/\(module.moduleId)/disable"
        overlayFS.remountReadWrite()
        if isEnabled {
            try? fm.removeItem(at: overlayFS.upperDir.appendingPathComponent(markerRel))
            appendLog("- Enabled module \(module.name)")
        } else {
            try? overlayFS.writeSystemFile(relativePath: markerRel, content: "disabled\n")
            appendLog("- Disabled module \(module.name) (created disable marker)")
        }
        saveModules(overlayFS: overlayFS)
        overlayFS.refreshDeltas()
    }

    func disableAllModulesSafeMode(overlayFS: OverlayFSManager) {
        overlayFS.remountReadWrite()
        for idx in flashedModules.indices {
            flashedModules[idx].enabled = false
            let markerRel = "data/adb/modules/\(flashedModules[idx].moduleId)/disable"
            try? overlayFS.writeSystemFile(relativePath: markerRel, content: "safemode\n")
        }
        saveModules(overlayFS: overlayFS)
        markBootSucceeded()
        appendLog("- Safe Mode: disabled all modules cleanly")
    }

    func removeModule(_ module: FlashedModule, overlayFS: OverlayFSManager) {
        overlayFS.remountReadWrite()
        for vfsPath in module.extractedPaths {
            let rel = vfsPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let target = overlayFS.upperDir.appendingPathComponent(rel)
            try? fm.removeItem(at: target)
        }
        let modDir = overlayFS.upperDir.appendingPathComponent("data/adb/modules/\(module.moduleId)")
        try? fm.removeItem(at: modDir)
        flashedModules.removeAll { $0.id == module.id }
        saveModules(overlayFS: overlayFS)
        overlayFS.refreshDeltas()
        appendLog("- Uninstalled module \(module.name)")
    }

    // MARK: - OverlayFS Snapshot Backup & Restore

    func createSnapshot(label: String, overlayFS: OverlayFSManager) {
        let folderName = "snap_\(Int(Date().timeIntervalSince1970))"
        let snapsRoot = overlayFS.recoveryDir.appendingPathComponent("Snapshots", isDirectory: true)
        let dest = snapsRoot.appendingPathComponent(folderName, isDirectory: true)
        do {
            try fm.createDirectory(at: snapsRoot, withIntermediateDirectories: true)
            if fm.fileExists(atPath: overlayFS.upperDir.path) {
                try fm.copyItem(at: overlayFS.upperDir, to: dest)
            } else {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            }
            let record = OverlaySnapshot(
                id: UUID(),
                label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Checkpoint" : label,
                fileCount: overlayFS.deltas.count,
                createdAt: Date(),
                folderName: folderName
            )
            snapshots.insert(record, at: 0)
            saveSnapshots(overlayFS: overlayFS)
            appendLog("- Created snapshot: \(record.label) (\(record.fileCount) overlay files)")
        } catch {
            appendLog("! Snapshot failed: \(error.localizedDescription)")
        }
    }

    func restoreSnapshot(_ snapshot: OverlaySnapshot, overlayFS: OverlayFSManager) {
        let src = overlayFS.recoveryDir
            .appendingPathComponent("Snapshots", isDirectory: true)
            .appendingPathComponent(snapshot.folderName, isDirectory: true)
        guard fm.fileExists(atPath: src.path) else {
            appendLog("! Snapshot missing on disk.")
            return
        }
        do {
            if fm.fileExists(atPath: overlayFS.upperDir.path) {
                try fm.removeItem(at: overlayFS.upperDir)
            }
            try fm.copyItem(at: src, to: overlayFS.upperDir)
            overlayFS.remountReadWrite()
            overlayFS.refreshDeltas()
            appendLog("- Restored snapshot: \(snapshot.label)")
        } catch {
            appendLog("! Restore failed: \(error.localizedDescription)")
        }
    }

    func deleteSnapshot(_ snapshot: OverlaySnapshot, overlayFS: OverlayFSManager) {
        let src = overlayFS.recoveryDir
            .appendingPathComponent("Snapshots", isDirectory: true)
            .appendingPathComponent(snapshot.folderName, isDirectory: true)
        try? fm.removeItem(at: src)
        snapshots.removeAll { $0.id == snapshot.id }
        saveSnapshots(overlayFS: overlayFS)
        appendLog("- Deleted snapshot: \(snapshot.label)")
    }

    private func mapZipEntryToAndroidPath(_ zipName: String) -> String? {
        if zipName.hasPrefix("META-INF/") || zipName == "module.prop" || zipName == "customize.sh" {
            return nil
        }
        if zipName.hasPrefix("system/") || zipName.hasPrefix("product/") || zipName.hasPrefix("system_ext/") || zipName.hasPrefix("vendor/") {
            return zipName
        }
        if zipName.hasPrefix("Core/") || zipName.hasPrefix("GApps/") || zipName.hasPrefix("Optional/") {
            if let range = zipName.range(of: "/system/") {
                return String(zipName[range.upperBound...]).isEmpty ? nil : "system/" + String(zipName[range.upperBound...])
            }
            if let range = zipName.range(of: "/product/") {
                return "system/product/" + String(zipName[range.upperBound...])
            }
        }
        return nil
    }

    private func applyUpdaterScript(_ script: String, overlayFS: OverlayFSManager) {
        let lines = script.components(separatedBy: .newlines)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ui_print(") {
                let msg = trimmed
                    .replacingOccurrences(of: "ui_print(", with: "")
                    .replacingOccurrences(of: ");", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                if !msg.isEmpty { appendLog("  [script] \(msg)") }
            } else if trimmed.hasPrefix("delete(") || trimmed.hasPrefix("delete_recursive(") {
                let inner = trimmed
                    .replacingOccurrences(of: "delete_recursive(", with: "")
                    .replacingOccurrences(of: "delete(", with: "")
                    .replacingOccurrences(of: ");", with: "")
                let paths = inner.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\"", with: "")
                }
                for p in paths where p.hasPrefix("/system") {
                    try? overlayFS.whiteoutDelete(relativePath: p)
                    appendLog("  [whiteout] \(p)")
                }
            }
        }
    }

    private func parseModuleProp(_ raw: String) -> [String: String] {
        var dict: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                dict[String(parts[0]).trimmingCharacters(in: .whitespaces)] =
                    String(parts[1]).trimmingCharacters(in: .whitespaces)
            }
        }
        return dict
    }

    private func saveModules(overlayFS: OverlayFSManager) {
        let manifestURL = overlayFS.recoveryDir.appendingPathComponent("modules.json")
        if let data = try? JSONEncoder().encode(flashedModules) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }

    private func saveSnapshots(overlayFS: OverlayFSManager) {
        let snapURL = overlayFS.recoveryDir.appendingPathComponent("snapshots.json")
        if let data = try? JSONEncoder().encode(snapshots) {
            try? data.write(to: snapURL, options: .atomic)
        }
    }

    private func appendLog(_ text: String) {
        flashLogs.append(text)
    }
}
