import SwiftUI
import UniformTypeIdentifiers

enum ActiveFileImportKind: Identifiable {
    case zipPackage
    case apkPackage
    case erofsImage

    var id: String {
        switch self {
        case .zipPackage: return "zip"
        case .apkPackage: return "apk"
        case .erofsImage: return "erofs"
        }
    }
}

struct ContainerDashboardView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    @ObservedObject var recoveryFlasher: RecoveryZipFlasher
    @ObservedObject var sharedFiles: SharedFilesManager
    @Environment(\.openURL) private var openURL

    @State private var activeImportKind: ActiveFileImportKind?
    @State private var isImporterPresented = false
    @State private var hideNavBar = false
    @State private var toastMessage: String?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Live Vulkan / MoltenVK 60/120Hz Metal Presentation Surface
                VulkanMetalViewport(
                    targetHz: vmHost.targetRefreshHz,
                    onTelemetry: { fps, device, api, supports120 in
                        DispatchQueue.main.async {
                            vmHost.updateGraphicsTelemetry(
                                fps: fps,
                                deviceName: device,
                                apiVersion: api,
                                supports120Hz: supports120
                            )
                        }
                    },
                    onTouch: { phase, nx, ny in
                        vmHost.pushGuestTouch(phase: phase, normX: nx, normY: ny)
                    }
                )
                .ignoresSafeArea()

                // Foreground Container Content
                VStack(spacing: 0) {
                    if vmHost.lifecycle == .stopped {
                        stoppedOverlay
                    } else if vmHost.lifecycle == .booting {
                        bootingOverlay
                    } else if vmHost.containerMode == .recoveryManager {
                        RecoveryManagerView(
                            vmHost: vmHost,
                            overlayFS: overlayFS,
                            recoveryFlasher: recoveryFlasher,
                            onTriggerImport: { kind in
                                activeImportKind = kind
                                isImporterPresented = true
                            },
                            onToast: showToast
                        )
                    } else if vmHost.showRecents {
                        recentsView
                    } else if let currentApp = vmHost.activeApp {
                        AndroidAppWindowRouter(
                            app: currentApp,
                            vmHost: vmHost,
                            overlayFS: overlayFS,
                            recoveryFlasher: recoveryFlasher,
                            onTriggerImport: { kind in
                                activeImportKind = kind
                                isImporterPresented = true
                            },
                            onAddHomeShortcut: addHomeShortcut,
                            onToast: showToast
                        )
                    } else {
                        LauncherDesktopView(
                            vmHost: vmHost,
                            availableWidth: geo.size.width,
                            onOpenApp: { app in vmHost.openApp(app) },
                            onAddHomeShortcut: addHomeShortcut
                        )
                        .opacity(0.96)
                    }

                    if !hideNavBar && vmHost.lifecycle == .running {
                        bottomNavBar
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)

                // Twoyi-style Floating Edge Control Handle
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            vmHost.refreshRuntimeStatus()
                            vmHost.showControlSheet = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 42, height: 42)
                                .background(Color.black.opacity(0.68))
                                .overlay(
                                    Circle().stroke(Color.white.opacity(0.2), lineWidth: 1)
                                )
                                .clipShape(Circle())
                        }
                        .padding(.trailing, 14)
                        .padding(.bottom, hideNavBar ? 20 : 62)
                    }
                }

                if let toast = toastMessage {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.86))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .cornerRadius(8)
                            .padding(.top, 12)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $vmHost.showControlSheet) {
            twoyiControlSheet
        }
        .sheet(isPresented: $vmHost.showSharedFiles) {
            SharedFilesSheetView(
                sharedFiles: sharedFiles,
                vmHost: vmHost,
                overlayFS: overlayFS,
                recoveryFlasher: recoveryFlasher,
                onToast: showToast
            )
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.data, .item, .zip],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            let kind = activeImportKind ?? .erofsImage
            Task { @MainActor in
                switch kind {
                case .erofsImage:
                    await vmHost.importSystemErofs(from: url)
                    showToast("Loaded custom system.erofs")
                case .apkPackage:
                    let msg = await vmHost.installApkFromFiles(url: url)
                    showToast(msg)
                case .zipPackage:
                    vmHost.containerMode = .recoveryManager
                    let ok = await recoveryFlasher.flashZip(from: url, overlayFS: overlayFS)
                    if ok {
                        vmHost.refreshSystemDiscovery()
                        showToast("Flashed ZIP to OverlayFS")
                    } else {
                        showToast("Flash failed — check Recovery console")
                    }
                }
            }
        }
    }

    private var twoyiControlSheet: some View {
        NavigationView {
            List {
                Section("Display & Vulkan Engine") {
                    HStack {
                        Text("Graphics")
                        Spacer()
                        Text(vmHost.gfxApiVersion)
                            .font(.caption.monospaced())
                            .foregroundColor(.blue)
                    }
                    HStack {
                        Text("GPU")
                        Spacer()
                        Text(vmHost.gfxDeviceName)
                            .font(.caption.monospaced())
                            .foregroundColor(.gray)
                            .lineLimit(1)
                    }
                    HStack {
                        Text("Measured FPS")
                        Spacer()
                        Text(String(format: "%.1f fps", vmHost.measuredFps))
                            .font(.caption.monospaced())
                            .foregroundColor(.green)
                    }
                    Picker("Target Refresh", selection: $vmHost.targetRefreshHz) {
                        Text("60 Hz").tag(60)
                        Text("120 Hz ProMotion").tag(120)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Hide Bottom Nav Bar (Fullscreen)", isOn: $hideNavBar)
                }

                Section("ARM64 AOT Runtime") {
                    HStack {
                        Text("Execution Mode")
                        Spacer()
                        Text(vmHost.activeExecutionLabel)
                            .font(.caption2.monospaced())
                            .foregroundColor(vmHost.aotBundleLoaded ? .green : .orange)
                    }
                    HStack {
                        Text("Pre-translated APKs")
                        Spacer()
                        Text("\(vmHost.aotManifestCount)")
                            .font(.caption.monospaced())
                    }
                    HStack {
                        Text("OverlayFS")
                        Spacer()
                        Text(overlayFS.mountState.rawValue)
                            .font(.caption2.monospaced())
                            .foregroundColor(overlayFS.mountState == .mountedRW ? .orange : .green)
                    }
                }

                Section("Quick Switch") {
                    Button {
                        vmHost.containerMode = .livePlayer
                        vmHost.activeApp = nil
                        vmHost.showControlSheet = false
                    } label: {
                        Label("Live Android Launcher", systemImage: "square.grid.2x2")
                    }
                    Button {
                        vmHost.containerMode = .recoveryManager
                        vmHost.showControlSheet = false
                    } label: {
                        Label("TWRP & KernelSU/Magisk Recovery", systemImage: "bolt.shield")
                    }
                    Button {
                        vmHost.showControlSheet = false
                        vmHost.showSharedFiles = true
                    } label: {
                        Label("Shared iOS Files Bridge", systemImage: "folder")
                    }
                    Button {
                        vmHost.showControlSheet = false
                        activeImportKind = .apkPackage
                        isImporterPresented = true
                    } label: {
                        Label("Install ARM64 APK from Files", systemImage: "plus.app")
                    }
                    Button {
                        vmHost.showControlSheet = false
                        activeImportKind = .zipPackage
                        isImporterPresented = true
                    } label: {
                        Label("Flash Recovery ZIP (GApps / Module)", systemImage: "archivebox")
                    }
                }

                Section("Container Power") {
                    Button("Reboot to Android") {
                        vmHost.showControlSheet = false
                        vmHost.bootContainer(into: .livePlayer)
                    }
                    Button("Reboot to Recovery") {
                        vmHost.showControlSheet = false
                        vmHost.bootContainer(into: .recoveryManager)
                    }
                    Button("Replace system.erofs from Files") {
                        vmHost.showControlSheet = false
                        activeImportKind = .erofsImage
                        isImporterPresented = true
                    }
                    Button("Power Off Container", role: .destructive) {
                        vmHost.stopContainer()
                    }
                }
            }
            .navigationTitle("DroidPod Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { vmHost.showControlSheet = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var bottomNavBar: some View {
        HStack {
            Spacer()
            Button {
                vmHost.navigateBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(vmHost.activeApp != nil || vmHost.showRecents || vmHost.containerMode == .recoveryManager ? .white : .gray)
                    .frame(width: 64, height: 38)
            }
            Spacer()
            Button {
                vmHost.navigateHome()
            } label: {
                Circle()
                    .stroke(Color.white.opacity(0.88), lineWidth: 2)
                    .frame(width: 18, height: 18)
                    .frame(width: 64, height: 38)
            }
            Spacer()
            Button {
                vmHost.toggleRecents()
            } label: {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.white.opacity(0.88), lineWidth: 2)
                    .frame(width: 15, height: 15)
                    .frame(width: 64, height: 38)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.75))
        .overlay(Divider().background(Color.white.opacity(0.1)), alignment: .top)
    }

    private var bootingOverlay: some View {
        VStack(spacing: 14) {
            ProgressView().tint(.white)
            Text("Starting \(vmHost.detectedLauncherName)...")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.white)
            Text("\(vmHost.gfxApiVersion) · \(vmHost.targetRefreshHz) Hz")
                .font(.caption.monospaced())
                .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09))
    }

    private var stoppedOverlay: some View {
        VStack(spacing: 16) {
            Image(systemName: "power")
                .font(.system(size: 34))
                .foregroundColor(.blue)
            Text("Container Powered Off")
                .font(.headline)
                .foregroundColor(.white)
            HStack(spacing: 12) {
                Button("Boot Android") {
                    vmHost.bootContainer(into: .livePlayer)
                }
                .buttonStyle(.borderedProminent)
                Button("Recovery") {
                    vmHost.bootContainer(into: .recoveryManager)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09))
    }

    private var recentsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Recent Apps")
                    .font(.headline)
                    .foregroundColor(.white)
                Spacer()
                if !vmHost.recentApps.isEmpty {
                    Button("Clear All") {
                        vmHost.recentApps.removeAll()
                        vmHost.showRecents = false
                    }
                    .font(.caption)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            if vmHost.recentApps.isEmpty {
                Spacer()
                Text("No recent apps open")
                    .font(.subheadline)
                    .foregroundColor(.gray)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(vmHost.recentApps) { recent in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(Color(droidHex: recent.accentHex))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Text(String(recent.displayName.prefix(1)))
                                            .font(.headline.bold())
                                            .foregroundColor(.white)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(recent.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                    Text(recent.packageName)
                                        .font(.caption.monospaced())
                                        .foregroundColor(.gray)
                                }
                                Spacer()
                                Button("Open") { vmHost.openApp(recent) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                            .padding(12)
                            .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                            .cornerRadius(12)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09))
    }

    private func addHomeShortcut(_ app: AndroidAppEntry) {
        if let profileURL = WebClipServer.shared.prepareShortcutProfile(
            appName: app.displayName,
            packageName: app.packageName,
            accentHex: app.accentHex
        ) {
            showToast("Installing shortcut for \(app.displayName)...")
            openURL(profileURL)
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}
