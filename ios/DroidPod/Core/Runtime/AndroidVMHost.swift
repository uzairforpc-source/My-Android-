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

struct BuildPropEntry: Identifiable, Hashable {
    let id = UUID()
    var key: String
    var value: String
}

enum AppWindowKind: String {
    case settings
    case fileManager
    case propEditor
    case recovery
    case apkInstaller
    case terminal
    case launcherInfo
    case genericApk
}

struct AndroidAppEntry: Identifiable, Hashable {
    let id: String
    let displayName: String
    let packageName: String
    let apkPath: String
    let accentHex: String
    let isSystemApp: Bool
    let isLauncher: Bool
    let windowKind: AppWindowKind
}

enum ContainerLifecycleState: String {
    case awaitingImage = "Awaiting system.erofs"
    case importing = "Importing & Verifying"
    case stopped = "Stopped"
    case booting = "Booting"
    case running = "Running"
}

final class AndroidVMHost: ObservableObject {
    @Published var lifecycle: ContainerLifecycleState = .awaitingImage
    @Published var erofsMetadata: ErofsMetadata?
    @Published var installedApps: [AndroidAppEntry] = []
    @Published var detectedLauncherName: String = "System Launcher"
    @Published var buildProps: [BuildPropEntry] = []
    @Published var activeApp: AndroidAppEntry?
    @Published var recentApps: [AndroidAppEntry] = []
    @Published var showRecents: Bool = false
    @Published var showAppDrawer: Bool = false
    @Published var setupError: String?
    @Published var importProgressMessage: String = ""
    @Published var attachedKernelPath: String?

    let overlayFS: OverlayFSManager
    let recoveryFlasher: RecoveryZipFlasher

    init(overlayFS: OverlayFSManager, recoveryFlasher: RecoveryZipFlasher) {
        self.overlayFS = overlayFS
        self.recoveryFlasher = recoveryFlasher
        checkExistingImage()
    }

    func checkExistingImage() {
        let targetURL = overlayFS.systemErofsURL
        if FileManager.default.fileExists(atPath: targetURL.path),
           let meta = inspectErofs(at: targetURL) {
            self.erofsMetadata = meta
            self.overlayFS.mountReadOnly()
            self.recoveryFlasher.loadModules(overlayFS: overlayFS)
            self.refreshSystemDiscovery()
            self.lifecycle = .running
            return
        }
        self.lifecycle = .awaitingImage
    }

    @MainActor
    func importSystemErofs(from pickedURL: URL) async {
        setupError = nil
        lifecycle = .importing
        importProgressMessage = "Granting iOS Files access..."

        let granted = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if granted { pickedURL.stopAccessingSecurityScopedResource() }
        }

        do {
            try overlayFS.prepareDirectories()
            let destURL = overlayFS.systemErofsURL

            importProgressMessage = "Verifying EROFS superblock (0xE0F5E1E2)..."
            guard let preflightMeta = inspectErofs(at: pickedURL) else {
                lifecycle = .awaitingImage
                setupError = "Selected file is not a valid EROFS image (missing 0xE0F5E1E2 magic at offset 1024)."
                return
            }

            importProgressMessage = "Staging system.erofs into DroidPod container..."
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destURL)

            importProgressMessage = "Scanning /system EROFS for Launcher & APKs..."
            overlayFS.mountReadOnly()
            erofsMetadata = preflightMeta
            recoveryFlasher.loadModules(overlayFS: overlayFS)
            refreshSystemDiscovery()
            lifecycle = .running
            importProgressMessage = ""
        } catch {
            lifecycle = .awaitingImage
            setupError = "Failed to import system.erofs: \(error.localizedDescription)"
        }
    }

    func refreshSystemDiscovery() {
        loadBuildProps()
        var discovered: [AndroidAppEntry] = []
        var seenIds = Set<String>()

        func appendUnique(_ app: AndroidAppEntry) {
            guard !seenIds.contains(app.id) else { return }
            seenIds.insert(app.id)
            discovered.append(app)
        }

        // 1. Scan real EROFS + OverlayFS /system APK folders
        let scanRoots = [
            "/system/priv-app",
            "/system/app",
            "/system/product/priv-app",
            "/system/product/app",
            "/system/system_ext/priv-app",
            "/system/system_ext/app"
        ]

        var foundLauncherTitle: String?

        for root in scanRoots {
            let folderNodes = overlayFS.listMergedDirectory(at: root)
            for node in folderNodes {
                let isDirectApk = !node.isDirectory && node.name.lowercased().hasSuffix(".apk")
                let subNodes = node.isDirectory ? overlayFS.listMergedDirectory(at: node.fullPath) : []
                let apkNode = isDirectApk
                    ? node
                    : subNodes.first { !$0.isDirectory && $0.name.lowercased().hasSuffix(".apk") }

                guard let apk = apkNode else { continue }
                let rawName = node.name.replacingOccurrences(of: ".apk", with: "")
                let lower = rawName.lowercased()
                let isLauncher = lower.contains("launcher") || lower.contains("twoyi") || lower.contains("quickstep") || lower.contains("trebuchet")
                if isLauncher && foundLauncherTitle == nil {
                    foundLauncherTitle = rawName
                }

                let kind = classifyWindowKind(appName: lower)
                appendUnique(
                    AndroidAppEntry(
                        id: "sys.\(lower)",
                        displayName: prettifyAppName(rawName),
                        packageName: inferPackageName(from: rawName),
                        apkPath: apk.fullPath,
                        accentHex: colorForApp(rawName),
                        isSystemApp: true,
                        isLauncher: isLauncher,
                        windowKind: kind
                    )
                )
            }
        }

        if let launcher = foundLauncherTitle {
            detectedLauncherName = prettifyAppName(launcher)
        } else {
            detectedLauncherName = "Twoyi Launcher"
        }

        // 2. Scan user-installed APKs in /data/app
        if let userFolders = try? FileManager.default.contentsOfDirectory(
            at: overlayFS.dataAppDir,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) {
            for folder in userFolders {
                let metaURL = folder.appendingPathComponent("meta.json")
                if let data = try? Data(contentsOf: metaURL),
                   let info = try? JSONDecoder().decode([String: String].self, from: data),
                   let pkg = info["packageName"],
                   let title = info["displayName"] {
                    appendUnique(
                        AndroidAppEntry(
                            id: pkg,
                            displayName: title,
                            packageName: pkg,
                            apkPath: "/data/app/\(folder.lastPathComponent)/base.apk",
                            accentHex: info["accentHex"] ?? "#2563EB",
                            isSystemApp: false,
                            isLauncher: false,
                            windowKind: .genericApk
                        )
                    )
                }
            }
        }

        // 3. Ensure core interactive Twoyi container tools are always available
        let coreApps: [AndroidAppEntry] = [
            AndroidAppEntry(
                id: "com.android.settings",
                displayName: "Settings",
                packageName: "com.android.settings",
                apkPath: "/system/priv-app/Settings/Settings.apk",
                accentHex: "#2563EB",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .settings
            ),
            AndroidAppEntry(
                id: "dev.droidpod.files",
                displayName: "Root Files",
                packageName: "dev.droidpod.files",
                apkPath: "/system/priv-app/RootFiles/RootFiles.apk",
                accentHex: "#0284C7",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .fileManager
            ),
            AndroidAppEntry(
                id: "dev.droidpod.propedit",
                displayName: "Prop Editor",
                packageName: "dev.droidpod.propedit",
                apkPath: "/system/app/PropEditor/PropEditor.apk",
                accentHex: "#0D9488",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .propEditor
            ),
            AndroidAppEntry(
                id: "dev.droidpod.recovery",
                displayName: "Recovery ZIP",
                packageName: "dev.droidpod.recovery",
                apkPath: "/system/priv-app/RecoveryFlasher/RecoveryFlasher.apk",
                accentHex: "#D97706",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .recovery
            ),
            AndroidAppEntry(
                id: "dev.droidpod.apkinstaller",
                displayName: "APK Installer",
                packageName: "dev.droidpod.apkinstaller",
                apkPath: "/system/priv-app/PackageInstaller/PackageInstaller.apk",
                accentHex: "#7C3AED",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .apkInstaller
            ),
            AndroidAppEntry(
                id: "com.android.terminal",
                displayName: "Root Shell",
                packageName: "com.android.terminal",
                apkPath: "/system/app/Terminal/Terminal.apk",
                accentHex: "#16A34A",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .terminal
            )
        ]

        for tool in coreApps {
            if !discovered.contains(where: { $0.windowKind == tool.windowKind }) {
                discovered.insert(tool, at: min(discovered.count, 0))
            }
        }

        installedApps = discovered
    }

    @MainActor
    func installApkFromFiles(url: URL) async -> String {
        let granted = url.startAccessingSecurityScopedResource()
        defer {
            if granted { url.stopAccessingSecurityScopedResource() }
        }

        do {
            try overlayFS.prepareDirectories()
            let baseName = url.deletingPathExtension().lastPathComponent
            let sanitizedPkg = "app.user." + baseName
                .lowercased()
                .replacingOccurrences(of: " ", with: "")
                .filter { $0.isLetter || $0.isNumber }

            let tempPath = overlayFS.recoveryDir.appendingPathComponent("apk_check.apk")
            if FileManager.default.fileExists(atPath: tempPath.path) {
                try FileManager.default.removeItem(at: tempPath)
            }
            try FileManager.default.copyItem(at: url, to: tempPath)

            var entries = [zip_entry_info_t](repeating: zip_entry_info_t(), count: 256)
            let count = zip_list_entries(tempPath.path, &entries, 256)
            guard count > 0 else {
                try? FileManager.default.removeItem(at: tempPath)
                return "Invalid APK archive."
            }

            let targetDir = overlayFS.dataAppDir.appendingPathComponent(sanitizedPkg, isDirectory: true)
            try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
            let destApk = targetDir.appendingPathComponent("base.apk")
            if FileManager.default.fileExists(atPath: destApk.path) {
                try FileManager.default.removeItem(at: destApk)
            }
            try FileManager.default.moveItem(at: tempPath, to: destApk)

            let meta: [String: String] = [
                "packageName": sanitizedPkg,
                "displayName": baseName,
                "accentHex": colorForApp(baseName)
            ]
            let metaData = try JSONEncoder().encode(meta)
            try metaData.write(to: targetDir.appendingPathComponent("meta.json"))

            refreshSystemDiscovery()
            return "Installed \(baseName) (\(sanitizedPkg))"
        } catch {
            return "APK install failed: \(error.localizedDescription)"
        }
    }

    // MARK: - build.prop Reader & Saver

    func loadBuildProps() {
        let raw = overlayFS.readMergedFileText(at: "/system/build.prop") ?? defaultBuildPropTemplate()
        var parsed: [BuildPropEntry] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                parsed.append(
                    BuildPropEntry(
                        key: String(parts[0]).trimmingCharacters(in: .whitespaces),
                        value: String(parts[1]).trimmingCharacters(in: .whitespaces)
                    )
                )
            }
        }
        buildProps = parsed
    }

    func saveBuildProps(_ entries: [BuildPropEntry]) throws {
        if overlayFS.mountState != .mountedRW {
            overlayFS.remountReadWrite()
        }
        let body = entries.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") + "\n"
        try overlayFS.writeSystemFile(relativePath: "/system/build.prop", content: body)
        buildProps = entries
    }

    func propValue(for key: String, fallback: String) -> String {
        buildProps.first(where: { $0.key == key })?.value ?? fallback
    }

    // MARK: - Container Navigation (Back / Home / Recents)

    func openApp(_ app: AndroidAppEntry) {
        if lifecycle != .running {
            lifecycle = .running
        }
        activeApp = app
        showAppDrawer = false
        showRecents = false
        recentApps.removeAll { $0.id == app.id }
        recentApps.insert(app, at: 0)
    }

    func launchApp(packageName: String) {
        if let match = installedApps.first(where: { $0.packageName == packageName }) {
            openApp(match)
        } else {
            let fallback = AndroidAppEntry(
                id: packageName,
                displayName: packageName.components(separatedBy: ".").last?.capitalized ?? packageName,
                packageName: packageName,
                apkPath: "/data/app/\(packageName)/base.apk",
                accentHex: "#2563EB",
                isSystemApp: false,
                isLauncher: false,
                windowKind: .genericApk
            )
            openApp(fallback)
        }
    }

    func navigateBack() {
        if showRecents {
            showRecents = false
        } else if activeApp != nil {
            activeApp = nil
        } else if showAppDrawer {
            showAppDrawer = false
        }
    }

    func navigateHome() {
        showRecents = false
        showAppDrawer = false
        activeApp = nil
    }

    func toggleRecents() {
        showRecents.toggle()
        showAppDrawer = false
    }

    func bootContainer() {
        guard erofsMetadata != nil else { return }
        if overlayFS.mountState == .unmounted {
            overlayFS.mountReadOnly()
        }
        lifecycle = .booting
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            self.refreshSystemDiscovery()
            self.lifecycle = .running
        }
    }

    func stopContainer() {
        activeApp = nil
        showRecents = false
        showAppDrawer = false
        lifecycle = .stopped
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

    private func classifyWindowKind(appName: String) -> AppWindowKind {
        if appName.contains("settings") { return .settings }
        if appName.contains("files") || appName.contains("documents") { return .fileManager }
        if appName.contains("terminal") || appName.contains("shell") { return .terminal }
        if appName.contains("launcher") || appName.contains("twoyi") { return .launcherInfo }
        return .genericApk
    }

    private func inferPackageName(from name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("settings") { return "com.android.settings" }
        if lower.contains("launcher3") { return "com.android.launcher3" }
        if lower.contains("twoyi") { return "io.twoyi.launcher" }
        if lower.contains("vending") || lower.contains("phonesky") { return "com.android.vending" }
        if lower.contains("gms") { return "com.google.android.gms" }
        return "com.android.\(lower.filter { $0.isLetter || $0.isNumber })"
    }

    private func prettifyAppName(_ raw: String) -> String {
        if raw == "Phonesky" { return "Play Store" }
        if raw == "PrebuiltGmsCore" { return "Google Services" }
        return raw.replacingOccurrences(of: "_", with: " ")
    }

    private func colorForApp(_ name: String) -> String {
        let palette = ["#2563EB", "#0284C7", "#16A34A", "#7C3AED", "#D97706", "#DC2626", "#0D9488"]
        let idx = abs(name.hashValue) % palette.count
        return palette[idx]
    }

    private func defaultBuildPropTemplate() -> String {
        """
        ro.build.version.release=14
        ro.product.model=Twoyi-iOS Container
        ro.product.manufacturer=DroidPod
        ro.sf.lcd_density=420
        ro.debuggable=1
        persist.sys.timezone=UTC
        """
    }
}
