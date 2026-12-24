import Foundation
import Combine

enum SystemMountState: String {
    case unmounted = "Unmounted"
    case mountedRO = "Mounted (R/O)"
    case mountedRW = "Mounted (R/W OverlayFS)"
}

enum VFSSource: String {
    case erofs = "EROFS"
    case overlay = "OverlayFS"
}

struct VFSNode: Identifiable, Hashable {
    var id: String { fullPath }
    let name: String
    let fullPath: String
    let isDirectory: Bool
    let sizeBytes: UInt64
    let source: VFSSource
}

struct OverlayDeltaEntry: Identifiable, Hashable {
    enum Action: String {
        case added = "ADDED"
        case modified = "MODIFIED"
        case whiteout = "WHITEOUT"
    }

    let id = UUID()
    let relativePath: String
    let action: Action
    let sizeBytes: Int
    let updatedAt: Date
}

final class OverlayFSManager: ObservableObject {
    @Published private(set) var mountState: SystemMountState = .unmounted
    @Published private(set) var deltas: [OverlayDeltaEntry] = []
    @Published private(set) var lastLogMessage: String = "OverlayFS idle"

    private let fm = FileManager.default

    var appSupportRoot: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("DroidPod", isDirectory: true)
    }

    var androidRootDir: URL {
        appSupportRoot.appendingPathComponent("AndroidRoot", isDirectory: true)
    }

    var systemErofsURL: URL {
        androidRootDir.appendingPathComponent("system.erofs")
    }

    var overlayBaseDir: URL {
        appSupportRoot.appendingPathComponent("OverlayFS", isDirectory: true)
    }

    var upperDir: URL {
        overlayBaseDir.appendingPathComponent("upper", isDirectory: true)
    }

    var workDir: URL {
        overlayBaseDir.appendingPathComponent("work", isDirectory: true)
    }

    var mergedDir: URL {
        overlayBaseDir.appendingPathComponent("merged", isDirectory: true)
    }

    var dataAppDir: URL {
        appSupportRoot.appendingPathComponent("Data/app", isDirectory: true)
    }

    var recoveryDir: URL {
        appSupportRoot.appendingPathComponent("Recovery", isDirectory: true)
    }

    func prepareDirectories() throws {
        try fm.createDirectory(at: androidRootDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: upperDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: mergedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dataAppDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: recoveryDir, withIntermediateDirectories: true)
    }

    func mountReadOnly() {
        guard fm.fileExists(atPath: systemErofsURL.path) else {
            lastLogMessage = "Cannot mount: system.erofs missing"
            return
        }
        try? prepareDirectories()
        mountState = .mountedRO
        lastLogMessage = "Mounted lower system.erofs read-only"
        refreshDeltas()
    }

    func unmountSystem() {
        mountState = .unmounted
        lastLogMessage = "Unmounted /system cleanly"
    }

    func remountReadWrite() {
        guard fm.fileExists(atPath: systemErofsURL.path) else {
            lastLogMessage = "Cannot remount R/W: system.erofs missing"
            return
        }
        try? prepareDirectories()
        mountState = .mountedRW
        lastLogMessage = "Remounted /system R/W via OverlayFS upperdir"
        refreshDeltas()
    }

    func remountReadOnly() {
        guard fm.fileExists(atPath: systemErofsURL.path) else { return }
        mountState = .mountedRO
        lastLogMessage = "Remounted /system R/O (upper layer locked)"
    }

    func writeSystemFile(relativePath: String, content: String) throws {
        try writeSystemData(relativePath: relativePath, data: Data(content.utf8))
    }

    func writeSystemData(relativePath: String, data: Data) throws {
        guard mountState == .mountedRW else {
            throw NSError(
                domain: "dev.droidpod.overlayfs",
                code: 30,
                userInfo: [NSLocalizedDescriptionKey: "Read-only file system. Remount /system as R/W first."]
            )
        }
        let cleanRel = normalizeRelative(relativePath)
        let targetURL = upperDir.appendingPathComponent(cleanRel)
        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let whiteoutURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".wh.\(targetURL.lastPathComponent)")
        if fm.fileExists(atPath: whiteoutURL.path) {
            try fm.removeItem(at: whiteoutURL)
        }

        try data.write(to: targetURL, options: .atomic)
        lastLogMessage = "Wrote /\(cleanRel) to OverlayFS upper layer"
        refreshDeltas()
    }

    func whiteoutDelete(relativePath: String) throws {
        guard mountState == .mountedRW else {
            throw NSError(
                domain: "dev.droidpod.overlayfs",
                code: 30,
                userInfo: [NSLocalizedDescriptionKey: "Read-only file system. Remount /system as R/W first."]
            )
        }
        let cleanRel = normalizeRelative(relativePath)
        let targetURL = upperDir.appendingPathComponent(cleanRel)
        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
        let whiteoutURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".wh.\(targetURL.lastPathComponent)")
        try Data().write(to: whiteoutURL, options: .atomic)
        lastLogMessage = "Created whiteout marker for /\(cleanRel)"
        refreshDeltas()
    }

    func resetOverlay() throws {
        if fm.fileExists(atPath: upperDir.path) {
            try fm.removeItem(at: upperDir)
        }
        try fm.createDirectory(at: upperDir, withIntermediateDirectories: true)
        deltas = []
        lastLogMessage = "Cleared OverlayFS upper layer; reverted to clean system.erofs"
    }

    // MARK: - Merged VFS (EROFS lower + OverlayFS upper)

    func listMergedDirectory(at path: String) -> [VFSNode] {
        guard mountState != .unmounted else { return [] }
        let normalized = normalizeAbsolute(path)
        var byName: [String: VFSNode] = [:]
        var whiteouts = Set<String>()

        // 1. Inspect OverlayFS upper directory first for whiteouts and overrides
        let upperTarget = normalized == "/"
            ? upperDir
            : upperDir.appendingPathComponent(String(normalized.dropFirst()), isDirectory: true)

        if let items = try? fm.contentsOfDirectory(
            at: upperTarget,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: []
        ) {
            for item in items {
                let name = item.lastPathComponent
                if name.hasPrefix(".wh.") {
                    let hiddenName = String(name.dropFirst(4))
                    whiteouts.insert(hiddenName)
                    continue
                }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let isDir = vals?.isDirectory ?? false
                let size = UInt64(vals?.fileSize ?? 0)
                let childPath = normalized == "/" ? "/\(name)" : "\(normalized)/\(name)"
                byName[name] = VFSNode(
                    name: name,
                    fullPath: childPath,
                    isDirectory: isDir,
                    sizeBytes: size,
                    source: .overlay
                )
            }
        }

        // 2. Query lower EROFS image (if mounted)
        if fm.fileExists(atPath: systemErofsURL.path) {
            let maxEntries = 512
            var entries = [erofs_dir_entry_t](repeating: erofs_dir_entry_t(), count: maxEntries)
            let count = erofs_list_directory(systemErofsURL.path, normalized, &entries, Int32(maxEntries))
            if count > 0 {
                for i in 0..<Int(count) {
                    var rawName = entries[i].name
                    let name = withUnsafeBytes(of: &rawName) { raw -> String in
                        let bytes = raw.prefix { $0 != 0 }
                        return String(bytes: bytes, encoding: .utf8) ?? ""
                    }
                    if name.isEmpty || whiteouts.contains(name) || byName[name] != nil {
                        continue
                    }
                    let isDir = entries[i].file_type == UInt8(EROFS_FT_DIR)
                    let childPath = normalized == "/" ? "/\(name)" : "\(normalized)/\(name)"
                    byName[name] = VFSNode(
                        name: name,
                        fullPath: childPath,
                        isDirectory: isDir,
                        sizeBytes: entries[i].size,
                        source: .erofs
                    )
                }
            }
        }

        // Also expose /data/app inside virtual /data view
        if normalized == "/" && byName["data"] == nil {
            byName["data"] = VFSNode(
                name: "data",
                fullPath: "/data",
                isDirectory: true,
                sizeBytes: 0,
                source: .overlay
            )
        } else if normalized == "/data" {
            byName["app"] = VFSNode(
                name: "app",
                fullPath: "/data/app",
                isDirectory: true,
                sizeBytes: 0,
                source: .overlay
            )
        } else if normalized == "/data/app",
                  let appFolders = try? fm.contentsOfDirectory(at: dataAppDir, includingPropertiesForKeys: [.isDirectoryKey]) {
            for folder in appFolders {
                let name = folder.lastPathComponent
                byName[name] = VFSNode(
                    name: name,
                    fullPath: "/data/app/\(name)",
                    isDirectory: true,
                    sizeBytes: 0,
                    source: .overlay
                )
            }
        }

        return byName.values.sorted {
            if $0.isDirectory != $1.isDirectory {
                return $0.isDirectory && !$1.isDirectory
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func readMergedFileText(at path: String, maxBytes: Int = 262_144) -> String? {
        guard mountState != .unmounted else { return nil }
        let normalized = normalizeAbsolute(path)
        let rel = String(normalized.dropFirst())
        let upperFile = upperDir.appendingPathComponent(rel)
        let whiteoutFile = upperFile.deletingLastPathComponent()
            .appendingPathComponent(".wh.\(upperFile.lastPathComponent)")

        if fm.fileExists(atPath: whiteoutFile.path) {
            return nil
        }
        if fm.fileExists(atPath: upperFile.path),
           let data = try? Data(contentsOf: upperFile) {
            return String(data: data.prefix(maxBytes), encoding: .utf8)
        }

        guard fm.fileExists(atPath: systemErofsURL.path) else { return nil }
        var buf = [UInt8](repeating: 0, count: maxBytes)
        let bytesRead = erofs_read_file_bytes(systemErofsURL.path, normalized, &buf, maxBytes)
        if bytesRead > 0 {
            return String(bytes: buf.prefix(Int(bytesRead)), encoding: .utf8)
        }
        return nil
    }

    func refreshDeltas() {
        var found: [OverlayDeltaEntry] = []
        guard let enumerator = fm.enumerator(
            at: upperDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: []
        ) else {
            deltas = []
            return
        }

        let basePath = upperDir.path
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else {
                continue
            }
            let rel = fileURL.path.replacingOccurrences(of: basePath, with: "")
            let name = fileURL.lastPathComponent
            let isWhiteout = name.hasPrefix(".wh.")
            let displayPath = isWhiteout ? rel.replacingOccurrences(of: ".wh.", with: "") : rel
            found.append(
                OverlayDeltaEntry(
                    relativePath: displayPath.hasPrefix("/") ? displayPath : "/\(displayPath)",
                    action: isWhiteout ? .whiteout : .modified,
                    sizeBytes: values.fileSize ?? 0,
                    updatedAt: values.contentModificationDate ?? Date()
                )
            )
        }
        deltas = found.sorted { $0.relativePath < $1.relativePath }
    }

    private func normalizeRelative(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func normalizeAbsolute(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty ? "/" : "/\(trimmed)"
    }
}
