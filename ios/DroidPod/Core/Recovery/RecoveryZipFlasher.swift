import Foundation
import Combine

struct FlashedModule: Identifiable, Codable, Hashable {
    enum ModuleKind: String, Codable {
        case magisk = "Magisk Module"
        case gapps = "GApps / System Addon"
        case overlay = "System Overlay ZIP"
    }

    let id: UUID
    let name: String
    let version: String
    let author: String
    let kind: ModuleKind
    let extractedPaths: [String]
    let installedAt: Date
    var enabled: Bool
}

final class RecoveryZipFlasher: ObservableObject {
    @Published var isFlashing = false
    @Published var flashLogs: [String] = []
    @Published var flashedModules: [FlashedModule] = []

    private let fm = FileManager.default

    func loadModules(overlayFS: OverlayFSManager) {
        let manifestURL = overlayFS.recoveryDir.appendingPathComponent("modules.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([FlashedModule].self, from: data) else {
            flashedModules = []
            return
        }
        flashedModules = decoded
    }

    @MainActor
    func flashZip(from pickedURL: URL, overlayFS: OverlayFSManager) async -> Bool {
        isFlashing = true
        flashLogs = [
            "DroidPod Recovery v1.1 (OverlayFS Engine)",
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

            // Detect Magisk module.prop or updater-script
            var moduleName = pickedURL.deletingPathExtension().lastPathComponent
            var moduleVersion = "1.0"
            var moduleAuthor = "Unknown"
            var kind: FlashedModule.ModuleKind = .overlay

            if let propEntry = entryNames.first(where: { $0.name == "module.prop" }) {
                kind = .magisk
                var entryCopy = entries[propEntry.index]
                let sz = Int(entryCopy.uncompressed_size)
                var buf = [UInt8](repeating: 0, count: max(sz, 1))
                let read = zip_extract_entry_to_memory(tempZipURL.path, &entryCopy, &buf, buf.count)
                if read > 0, let propText = String(bytes: buf.prefix(Int(read)), encoding: .utf8) {
                    let parsed = parseModuleProp(propText)
                    moduleName = parsed["name"] ?? moduleName
                    moduleVersion = parsed["version"] ?? moduleVersion
                    moduleAuthor = parsed["author"] ?? moduleAuthor
                    appendLog("- Detected Magisk Module: \(moduleName) (\(moduleVersion))")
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
                name: moduleName,
                version: moduleVersion,
                author: moduleAuthor,
                kind: kind,
                extractedPaths: extractedPaths,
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

    func removeModule(_ module: FlashedModule, overlayFS: OverlayFSManager) {
        overlayFS.remountReadWrite()
        for vfsPath in module.extractedPaths {
            let rel = vfsPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let target = overlayFS.upperDir.appendingPathComponent(rel)
            try? fm.removeItem(at: target)
        }
        flashedModules.removeAll { $0.id == module.id }
        saveModules(overlayFS: overlayFS)
        overlayFS.refreshDeltas()
        appendLog("- Uninstalled module \(module.name)")
    }

    private func mapZipEntryToAndroidPath(_ zipName: String) -> String? {
        if zipName.hasPrefix("META-INF/") || zipName == "module.prop" || zipName == "customize.sh" {
            return nil
        }
        if zipName.hasPrefix("system/") || zipName.hasPrefix("product/") || zipName.hasPrefix("system_ext/") || zipName.hasPrefix("vendor/") {
            return zipName
        }
        if zipName.hasPrefix("Core/") || zipName.hasPrefix("GApps/") || zipName.hasPrefix("Optional/") {
            // Standard OpenGApps/NikGApps nested layout: Core/<pkg>/nodpi/... -> system/...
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

    private func appendLog(_ text: String) {
        flashLogs.append(text)
    }
}
