import Foundation
import Combine

enum SystemMountState: String {
    case unmounted = "Unmounted"
    case mountedRO = "Mounted (R/O)"
    case mountedRW = "Mounted (R/W OverlayFS)"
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

    func prepareDirectories() throws {
        try fm.createDirectory(at: androidRootDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: upperDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: mergedDir, withIntermediateDirectories: true)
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
        lastLogMessage = "Unmounted /system cleanly (safe for image swap or inspection)"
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
        guard fm.fileExists(atPath: systemErofsURL.path) else {
            return
        }
        mountState = .mountedRO
        lastLogMessage = "Remounted /system R/O (upper layer locked)"
    }

    func writeSystemFile(relativePath: String, content: String) throws {
        guard mountState == .mountedRW else {
            throw NSError(
                domain: "dev.droidpod.overlayfs",
                code: 30,
                userInfo: [NSLocalizedDescriptionKey: "Read-only file system. Remount /system as R/W first."]
            )
        }
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetURL = upperDir.appendingPathComponent(cleanRel)
        try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        // Remove any existing whiteout marker for this file
        let whiteoutURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".wh.\(targetURL.lastPathComponent)")
        if fm.fileExists(atPath: whiteoutURL.path) {
            try fm.removeItem(at: whiteoutURL)
        }

        try Data(content.utf8).write(to: targetURL, options: .atomic)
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
        let cleanRel = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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

    func refreshDeltas() {
        var found: [OverlayDeltaEntry] = []
        guard let enumerator = fm.enumerator(
            at: upperDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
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
            let displayPath = isWhiteout
                ? rel.replacingOccurrences(of: ".wh.", with: "")
                : rel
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
}
