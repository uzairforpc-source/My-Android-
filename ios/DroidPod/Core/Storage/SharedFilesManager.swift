import Foundation
import Combine

struct SharedFileItem: Identifiable, Hashable {
    enum FileKind: String {
        case apk = "APK"
        case zip = "Recovery ZIP"
        case erofs = "EROFS Image"
        case other = "File"
    }

    var id: String { url.path }
    let name: String
    let url: URL
    let sizeBytes: Int64
    let modifiedAt: Date
    let kind: FileKind
}

final class SharedFilesManager: ObservableObject {
    @Published private(set) var items: [SharedFileItem] = []
    @Published private(set) var lastStatus: String = "Shared folder ready"

    private let fm = FileManager.default

    var sharedFolderURL: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("Shared", isDirectory: true)
    }

    var aotQueueURL: URL {
        sharedFolderURL.appendingPathComponent("AOT-Queue", isDirectory: true)
    }

    init() {
        ensureFolders()
        refresh()
    }

    func ensureFolders() {
        try? fm.createDirectory(at: sharedFolderURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: aotQueueURL, withIntermediateDirectories: true)
        let readmeURL = sharedFolderURL.appendingPathComponent("README.txt")
        if !fm.fileExists(atPath: readmeURL.path) {
            let text = """
            DroidPod Shared iOS Files Bridge
            --------------------------------
            Guest Android mount points:
              /sdcard/iOS-Shared
              /mnt/shared

            Drop .apk, .zip (GApps / Magisk / KernelSU), or custom .erofs files here
            from the iOS Files app (On My iPhone > DroidPod > Shared).
            """
            try? Data(text.utf8).write(to: readmeURL, options: .atomic)
        }
    }

    func refresh() {
        ensureFolders()
        guard let urls = try? fm.contentsOfDirectory(
            at: sharedFolderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            items = []
            return
        }

        var loaded: [SharedFileItem] = []
        for url in urls {
            let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
            guard vals?.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            let kind: SharedFileItem.FileKind
            switch ext {
            case "apk": kind = .apk
            case "zip": kind = .zip
            case "erofs", "img": kind = .erofs
            default: kind = .other
            }
            loaded.append(
                SharedFileItem(
                    name: url.lastPathComponent,
                    url: url,
                    sizeBytes: Int64(vals?.fileSize ?? 0),
                    modifiedAt: vals?.contentModificationDate ?? Date(),
                    kind: kind
                )
            )
        }
        items = loaded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func importFile(from pickedURL: URL) -> String {
        ensureFolders()
        let granted = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if granted { pickedURL.stopAccessingSecurityScopedResource() }
        }
        let dest = sharedFolderURL.appendingPathComponent(pickedURL.lastPathComponent)
        do {
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: pickedURL, to: dest)
            refresh()
            lastStatus = "Added \(pickedURL.lastPathComponent) to Shared bridge"
            return lastStatus
        } catch {
            lastStatus = "Import failed: \(error.localizedDescription)"
            return lastStatus
        }
    }

    func queueApkForAot(_ item: SharedFileItem) -> String {
        ensureFolders()
        let dest = aotQueueURL.appendingPathComponent(item.name)
        do {
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: item.url, to: dest)
            lastStatus = "Queued \(item.name) in Shared/AOT-Queue for CI AOT"
            return lastStatus
        } catch {
            lastStatus = "Queue failed: \(error.localizedDescription)"
            return lastStatus
        }
    }

    func deleteItem(_ item: SharedFileItem) {
        try? fm.removeItem(at: item.url)
        refresh()
        lastStatus = "Removed \(item.name)"
    }
}
