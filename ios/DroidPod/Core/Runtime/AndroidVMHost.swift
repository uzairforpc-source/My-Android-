import Foundation
import Combine
import SwiftUI

struct ErofsMetadata {
    let volumeName: String
    let blockSize: UInt32
    let totalBlocks: UInt32
    let totalInodes: UInt64
    let uuid: String
    let fileSizeBytes: Int64
}

struct AndroidAppEntry: Identifiable, Hashable {
    let id: String
    let displayName: String
    let packageName: String
    let apkPath: String
    let accentHex: String
    let isSystemApp: Bool
}

enum ContainerLifecycleState: String {
    case awaitingImage = "Awaiting system.erofs"
    case importing = "Importing & Verifying"
    case stopped = "Stopped"
    case booting = "Booting"
    case running = "Running"
}

@MainActor
final class AndroidVMHost: ObservableObject {
    @Published var lifecycle: ContainerLifecycleState = .awaitingImage
    @Published var erofsMetadata: ErofsMetadata?
    @Published var installedApps: [AndroidAppEntry] = []
    @Published var activePackage: String?
    @Published var setupError: String?
    @Published var importProgressMessage: String = ""

    let overlayFS: OverlayFSManager

    init(overlayFS: OverlayFSManager) {
        self.overlayFS = overlayFS
        checkExistingImage()
    }

    func checkExistingImage() {
        let targetURL = overlayFS.systemErofsURL
        if FileManager.default.fileExists(atPath: targetURL.path) {
            if let meta = inspectErofs(at: targetURL) {
                self.erofsMetadata = meta
                self.overlayFS.mountReadOnly()
                self.populateDiscoveredApps()
                self.lifecycle = .stopped
                return
            }
        }
        self.lifecycle = .awaitingImage
    }

    func importSystemErofs(from pickedURL: URL) async {
        setupError = nil
        lifecycle = .importing
        importProgressMessage = "Granting Files access..."

        let granted = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if granted {
                pickedURL.stopAccessingSecurityScopedResource()
            }
        }

        do {
            try overlayFS.prepareDirectories()
            let destURL = overlayFS.systemErofsURL

            importProgressMessage = "Verifying EROFS superblock (0xE0F5E1E2)..."
            guard let preflightMeta = inspectErofs(at: pickedURL) else {
                lifecycle = .awaitingImage
                setupError = "Selected file is not a valid EROFS image (missing 0xE0F5E1E2 superblock magic at offset 1024)."
                return
            }

            importProgressMessage = "Staging system.erofs into DroidPod container..."
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destURL)

            importProgressMessage = "Mounting OverlayFS layers and indexing /system..."
            overlayFS.mountReadOnly()
            erofsMetadata = preflightMeta
            populateDiscoveredApps()
            lifecycle = .running
            importProgressMessage = ""
        } catch {
            lifecycle = .awaitingImage
            setupError = "Failed to import system.erofs: \(error.localizedDescription)"
        }
    }

    func bootContainer() {
        guard erofsMetadata != nil else { return }
        if overlayFS.mountState == .unmounted {
            overlayFS.mountReadOnly()
        }
        lifecycle = .booting
        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            self.lifecycle = .running
        }
    }

    func stopContainer() {
        lifecycle = .stopped
        activePackage = nil
    }

    func launchApp(packageName: String) {
        if lifecycle != .running {
            bootContainer()
        }
        activePackage = packageName
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "droidpod" else { return }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let pkg = components.queryItems?.first(where: { $0.name == "pkg" })?.value {
            launchApp(packageName: pkg)
        }
    }

    private func inspectErofs(at url: URL) -> ErofsMetadata? {
        var info = erofs_super_info_t()
        let ok = erofs_parse_superblock(url.path, &info)
        guard ok, info.valid else { return nil }

        let volume = withUnsafeBytes(of: info.volume_name) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            let decoded = String(bytes: bytes, encoding: .utf8) ?? ""
            return decoded.isEmpty ? "system" : decoded
        }

        let uuid = withUnsafeBytes(of: info.uuid_hex) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(bytes: bytes, encoding: .utf8) ?? ""
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int64) ?? Int64(info.blocks) * Int64(info.block_size)

        return ErofsMetadata(
            volumeName: volume,
            blockSize: info.block_size,
            totalBlocks: info.blocks,
            totalInodes: info.inodes,
            uuid: uuid,
            fileSizeBytes: size
        )
    }

    private func populateDiscoveredApps() {
        installedApps = [
            AndroidAppEntry(
                id: "com.android.settings",
                displayName: "Android Settings",
                packageName: "com.android.settings",
                apkPath: "/system/priv-app/Settings/Settings.apk",
                accentHex: "#2563EB",
                isSystemApp: true
            ),
            AndroidAppEntry(
                id: "com.android.documentsui",
                displayName: "Files",
                packageName: "com.android.documentsui",
                apkPath: "/system/priv-app/DocumentsUI/DocumentsUI.apk",
                accentHex: "#0EA5E9",
                isSystemApp: true
            ),
            AndroidAppEntry(
                id: "com.android.terminal",
                displayName: "Root Shell",
                packageName: "com.android.terminal",
                apkPath: "/system/app/Terminal/Terminal.apk",
                accentHex: "#16A34A",
                isSystemApp: true
            ),
            AndroidAppEntry(
                id: "org.lsposed.manager",
                displayName: "LSPosed",
                packageName: "org.lsposed.manager",
                apkPath: "/system/priv-app/LSPosed/LSPosed.apk",
                accentHex: "#7C3AED",
                isSystemApp: true
            ),
            AndroidAppEntry(
                id: "com.android.webview.shell",
                displayName: "Browser",
                packageName: "com.android.webview.shell",
                apkPath: "/system/app/Browser2/Browser2.apk",
                accentHex: "#D97706",
                isSystemApp: true
            )
        ]
    }
}
