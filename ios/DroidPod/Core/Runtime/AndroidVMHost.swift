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

enum ActiveContainerMode: String {
    case livePlayer = "Live Android"
    case recoveryManager = "Recovery Manager"
}

final class AndroidVMHost: ObservableObject {
    @Published var lifecycle: ContainerLifecycleState = .awaitingImage
    @Published var containerMode: ActiveContainerMode = .livePlayer
    @Published var erofsMetadata: ErofsMetadata?
    @Published var installedApps: [AndroidAppEntry] = []
    @Published var detectedLauncherName: String = "Home Launcher"
    @Published var buildProps: [BuildPropEntry] = []
    @Published var activeApp: AndroidAppEntry?
    @Published var recentApps: [AndroidAppEntry] = []
    @Published var showRecents: Bool = false
    @Published var showControlSheet: Bool = false
    @Published var showSharedFiles: Bool = false
    @Published var showRomDownloads: Bool = false
    @Published var setupError: String?
    @Published var importProgressMessage: String = ""

    // Guided Setup Slots (Zero-Jargon Twoyi-style flow)
    @Published var systemSlot: RomSlotSelection?
    @Published var vendorSlot: RomSlotSelection?
    @Published var bootSlot: RomSlotSelection?
    @Published var launcherSlot: RomSlotSelection?
    @Published var slotError: String?
    @Published var busySlot: RomSlotKind?

    // Graphics & Clean-Room ARM64 AOT Telemetry (120 Hz ProMotion default on iPhone 13 Pro Max+)
    @Published var targetRefreshHz: Int = UIScreen.main.maximumFramesPerSecond >= 120 ? 120 : 60
    @Published var supports120Hz: Bool = UIScreen.main.maximumFramesPerSecond >= 120
    @Published var measuredFps: Double = 0
    @Published var gfxDeviceName: String = "Apple GPU"
    @Published var gfxApiVersion: String = "Metal / MoltenVK"
    @Published var jitAvailable: Bool = false
    @Published var aotBundleLoaded: Bool = false
    @Published var aotManifestCount: Int = 0
    @Published var activeExecutionLabel: String = "Pre-compiled ARM64"

    let overlayFS: OverlayFSManager
    let recoveryFlasher: RecoveryZipFlasher
    let sharedFiles: SharedFilesManager

    init(
        overlayFS: OverlayFSManager,
        recoveryFlasher: RecoveryZipFlasher,
        sharedFiles: SharedFilesManager
    ) {
        self.overlayFS = overlayFS
        self.recoveryFlasher = recoveryFlasher
        self.sharedFiles = sharedFiles
        configureRuntimeShim()
        checkExistingImage()
    }

    private func configureRuntimeShim() {
        let fwDir = Bundle.main.privateFrameworksURL?.path ?? ""
        dp_runtime_configure_paths(fwDir, sharedFiles.sharedFolderURL.path, overlayFS.upperDir.path)

        if let fwURL = Bundle.main.privateFrameworksURL,
           let items = try? FileManager.default.contentsOfDirectory(at: fwURL, includingPropertiesForKeys: nil) {
            for item in items where item.lastPathComponent.hasPrefix("DroidPodAOT_") {
                let dylib = item.appendingPathComponent(item.deletingPathExtension().lastPathComponent).path
                _ = dp_runtime_probe_aot_dylib(dylib)
            }
        }

        if let manifestURL = Bundle.main.url(forResource: "aot_manifest", withExtension: "json"),
           let data = try? Data(contentsOf: manifestURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let apks = json["apks"] as? [[String: Any]] {
            aotManifestCount = apks.count
        }

        refreshRuntimeStatus()
    }

    func refreshRuntimeStatus() {
        var st = dp_runtime_status_t()
        dp_runtime_get_status(&st)
        jitAvailable = st.jit_available
        aotBundleLoaded = st.aot_bundle_loaded
        if st.aot_bundle_loaded {
            activeExecutionLabel = "Native ARM64 Active"
        } else if st.jit_available {
            activeExecutionLabel = "Fast Mode Active"
        } else {
            activeExecutionLabel = "Standard Mode (No JIT)"
        }
    }

    func updateGraphicsTelemetry(fps: Double, deviceName: String, apiVersion: String, supports120Hz: Bool) {
        self.measuredFps = fps
        self.gfxDeviceName = deviceName
        self.gfxApiVersion = apiVersion
        self.supports120Hz = supports120Hz
    }

    func pushGuestTouch(phase: Int32, normX: CGFloat, normY: CGFloat) {
        dp_runtime_push_touch(phase, Float(normX), Float(normY))
    }

    var canLaunchFromSetup: Bool {
        systemSlot != nil
    }

    func checkExistingImage() {
        let targetURL = overlayFS.systemErofsURL
        if FileManager.default.fileExists(atPath: targetURL.path) {
            let result = RomImageDetector.inspect(url: targetURL, expectedSlot: .system)
            if result.valid {
                systemSlot = RomSlotSelection(
                    id: .system,
                    fileName: "system.erofs",
                    format: result.format,
                    fileSizeBytes: result.fileSizeBytes,
                    storedURL: targetURL,
                    summary: result.friendlySummary,
                    launcherHint: result.launcherHint,
                    erofsMeta: result.erofsMeta
                )
                self.erofsMetadata = result.erofsMeta
                self.overlayFS.mountReadOnly()
                self.recoveryFlasher.loadState(overlayFS: overlayFS)
                self.refreshSystemDiscovery()
                self.containerMode = .livePlayer
                self.recoveryFlasher.markBootSucceeded()
                self.lifecycle = .running
                return
            }
        }
        self.lifecycle = .awaitingImage
    }

    @MainActor
    func importRomSlot(_ slot: RomSlotKind, from pickedURL: URL) async {
        slotError = nil
        setupError = nil
        busySlot = slot
        defer { busySlot = nil }

        let granted = pickedURL.startAccessingSecurityScopedResource()
        defer {
            if granted { pickedURL.stopAccessingSecurityScopedResource() }
        }

        let detection = RomImageDetector.inspect(url: pickedURL, expectedSlot: slot)
        guard detection.valid else {
            slotError = detection.errorMessage ?? "Could not use that file. Please try another ROM file."
            return
        }

        do {
            try overlayFS.prepareDirectories()
            sharedFiles.ensureFolders()

            let destFileName: String
            switch slot {
            case .system, .singleBundle:
                destFileName = "system.erofs"
            case .vendor:
                destFileName = "vendor.img"
            case .boot:
                destFileName = "boot.img"
            case .launcherApk:
                destFileName = "launcher.apk"
            }

            let destURL = overlayFS.androidRootDir.appendingPathComponent(destFileName)
            if FileManager.default.fileExists(atPath: destURL.path) {
                try FileManager.default.removeItem(at: destURL)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destURL)

            let selection = RomSlotSelection(
                id: slot == .singleBundle ? .system : slot,
                fileName: pickedURL.lastPathComponent,
                format: detection.format,
                fileSizeBytes: detection.fileSizeBytes,
                storedURL: destURL,
                summary: detection.friendlySummary,
                launcherHint: detection.launcherHint,
                erofsMeta: detection.erofsMeta
            )

            switch slot {
            case .system, .singleBundle:
                systemSlot = selection
                erofsMetadata = detection.erofsMeta ?? ErofsMetadata(
                    volumeName: pickedURL.deletingPathExtension().lastPathComponent,
                    blockSize: 4096,
                    totalBlocks: UInt32(max(1, detection.fileSizeBytes / 4096)),
                    totalInodes: 0,
                    uuid: "",
                    fileSizeBytes: detection.fileSizeBytes
                )
                if let hint = detection.launcherHint, launcherSlot == nil {
                    detectedLauncherName = hint
                }
            case .vendor:
                vendorSlot = selection
            case .boot:
                bootSlot = selection
            case .launcherApk:
                launcherSlot = selection
                if let hint = detection.launcherHint {
                    detectedLauncherName = hint
                }
                _ = await installApkFromFiles(url: destURL)
            }
        } catch {
            slotError = "Couldn't save that file: \(error.localizedDescription)"
        }
    }

    @MainActor
    func clearRomSlot(_ slot: RomSlotKind) {
        switch slot {
        case .system, .singleBundle: systemSlot = nil
        case .vendor: vendorSlot = nil
        case .boot: bootSlot = nil
        case .launcherApk: launcherSlot = nil
        }
    }

    @MainActor
    func launchFromSetup() {
        guard systemSlot != nil else {
            slotError = "Choose a System image (or a single .erofs / .zip ROM) first."
            return
        }
        lifecycle = .booting
        overlayFS.mountReadOnly()
        recoveryFlasher.loadState(overlayFS: overlayFS)
        configureRuntimeShim()
        refreshSystemDiscovery()
        if let hint = launcherSlot?.launcherHint ?? systemSlot?.launcherHint {
            detectedLauncherName = hint
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self.containerMode = .livePlayer
            self.activeApp = nil
            self.showRecents = false
            self.lifecycle = .running
        }
    }

    func reopenSetupWizard() {
        showControlSheet = false
        lifecycle = .awaitingImage
    }

    @MainActor
    func importSystemErofs(from pickedURL: URL) async {
        await importRomSlot(.system, from: pickedURL)
        if systemSlot != nil {
            launchFromSetup()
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

        detectedLauncherName = foundLauncherTitle.map(prettifyAppName) ?? "Trebuchet / System Launcher"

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
                displayName: "Recovery",
                packageName: "dev.droidpod.recovery",
                apkPath: "/system/priv-app/RecoveryManager/RecoveryManager.apk",
                accentHex: "#D97706",
                isSystemApp: true,
                isLauncher: false,
                windowKind: .recovery
            ),
            AndroidAppEntry(
                id: "dev.droidpod.apkinstaller",
                displayName: "Install APK",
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
                discovered.insert(tool, at: 0)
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
            return "Staged \(baseName) (\(sanitizedPkg))"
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

    // MARK: - Navigation & Mode Switching

    func openApp(_ app: AndroidAppEntry) {
        if lifecycle != .running {
            lifecycle = .running
        }
        if app.windowKind == .recovery {
            containerMode = .recoveryManager
            showControlSheet = false
            return
        }
        containerMode = .livePlayer
        activeApp = app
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
        if containerMode == .recoveryManager {
            containerMode = .livePlayer
        } else if showRecents {
            showRecents = false
        } else if activeApp != nil {
            activeApp = nil
        }
    }

    func navigateHome() {
        containerMode = .livePlayer
        showRecents = false
        activeApp = nil
    }

    func toggleRecents() {
        containerMode = .livePlayer
        showRecents.toggle()
    }

    func bootContainer(into mode: ActiveContainerMode = .livePlayer) {
        guard erofsMetadata != nil else { return }
        if overlayFS.mountState == .unmounted {
            overlayFS.mountReadOnly()
        }
        lifecycle = .booting
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            self.refreshSystemDiscovery()
            self.refreshRuntimeStatus()
            self.containerMode = mode
            self.activeApp = nil
            self.lifecycle = .running
        }
    }

    func stopContainer() {
        activeApp = nil
        showRecents = false
        showControlSheet = false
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
        if appName.contains("launcher") || appName.contains("twoyi") || appName.contains("trebuchet") { return .launcherInfo }
        return .genericApk
    }

    private func inferPackageName(from name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("settings") { return "com.android.settings" }
        if lower.contains("launcher3") || lower.contains("trebuchet") { return "com.android.launcher3" }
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
        ro.product.model=DroidPod-ARM64
        ro.product.manufacturer=TrebleDroid
        ro.sf.lcd_density=420
        ro.debuggable=1
        persist.sys.timezone=UTC
        """
    }
}
