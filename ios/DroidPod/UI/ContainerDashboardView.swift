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
    @State private var showAdvancedTools = false
    @State private var toastMessage: String?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Live 60/120 Hz Metal / MoltenVK Presentation Surface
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

                // Full-Screen Android Home / App Content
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
                        .opacity(0.97)
                    }

                    if !hideNavBar && vmHost.lifecycle == .running {
                        bottomNavBar
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)

                // Single Floating Menu Button (Twoyi-style)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            vmHost.refreshRuntimeStatus()
                            showAdvancedTools = false
                            vmHost.showControlSheet = true
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.black.opacity(0.68))
                                .overlay(
                                    Circle().stroke(Color.white.opacity(0.22), lineWidth: 1)
                                )
                                .clipShape(Circle())
                        }
                        .accessibilityLabel("Open quick menu")
                        .padding(.trailing, 16)
                        .padding(.bottom, hideNavBar ? 24 : 66)
                    }
                }

                if let toast = toastMessage {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Color.black.opacity(0.88))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .cornerRadius(10)
                            .padding(.top, 14)
                        Spacer()
                    }
                    .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(isPresented: $vmHost.showControlSheet) {
            simpleQuickMenuSheet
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
                    showToast("Loaded new ROM file")
                case .apkPackage:
                    let msg = await vmHost.installApkFromFiles(url: url)
                    showToast(msg)
                case .zipPackage:
                    vmHost.containerMode = .recoveryManager
                    let ok = await recoveryFlasher.flashZip(from: url, overlayFS: overlayFS)
                    if ok {
                        vmHost.refreshSystemDiscovery()
                        showToast("Installed ZIP package")
                    } else {
                        showToast("Could not install ZIP — open Advanced Tools")
                    }
                }
            }
        }
    }

    // Simple, Zero-Jargon Floating Menu
    private var simpleQuickMenuSheet: some View {
        NavigationView {
            List {
                Section("Quick Actions") {
                    Button {
                        vmHost.showControlSheet = false
                        activeImportKind = .apkPackage
                        isImporterPresented = true
                    } label: {
                        Label("Install an App (.apk)", systemImage: "plus.app")
                    }

                    Button {
                        vmHost.showControlSheet = false
                        vmHost.showSharedFiles = true
                    } label: {
                        Label("Shared iPhone Files", systemImage: "folder")
                    }

                    Button {
                        vmHost.containerMode = .livePlayer
                        vmHost.activeApp = nil
                        vmHost.showControlSheet = false
                    } label: {
                        Label("Go to Home Screen", systemImage: "square.grid.2x2")
                    }
                }

                Section("Display Smoothness") {
                    Picker("Screen Speed", selection: $vmHost.targetRefreshHz) {
                        Text("60 Hz").tag(60)
                        Text("120 Hz Smooth").tag(120)
                    }
                    .pickerStyle(.segmented)

                    Toggle("Hide Bottom Buttons", isOn: $hideNavBar)
                }

                Section("Power & ROM") {
                    Button("Restart Android") {
                        vmHost.showControlSheet = false
                        vmHost.bootContainer(into: .livePlayer)
                    }

                    Button("Change ROM Files") {
                        vmHost.reopenSetupWizard()
                    }

                    Button("Turn Off", role: .destructive) {
                        vmHost.stopContainer()
                    }
                }

                Section {
                    DisclosureGroup("Advanced Tools", isExpanded: $showAdvancedTools) {
                        Button {
                            vmHost.containerMode = .recoveryManager
                            vmHost.showControlSheet = false
                        } label: {
                            Label("Recovery & Root Modules", systemImage: "bolt.shield")
                        }

                        Button {
                            vmHost.showControlSheet = false
                            activeImportKind = .zipPackage
                            isImporterPresented = true
                        } label: {
                            Label("Install ZIP Add-on", systemImage: "archivebox")
                        }

                        HStack {
                            Text("Graphics")
                            Spacer()
                            Text(vmHost.gfxApiVersion)
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                        }

                        HStack {
                            Text("Refresh Rate")
                            Spacer()
                            Text(String(format: "%.0f fps", vmHost.measuredFps))
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                        }

                        HStack {
                            Text("Run Mode")
                            Spacer()
                            Text(vmHost.activeExecutionLabel)
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                    }
                } footer: {
                    Text("All technical tools stay tucked inside Advanced Tools so the main screen stays simple.")
                }
            }
            .navigationTitle("Quick Menu")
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
                    .frame(width: 68, height: 44)
            }
            .accessibilityLabel("Back")
            Spacer()
            Button {
                vmHost.navigateHome()
            } label: {
                Circle()
                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: 18, height: 18)
                    .frame(width: 68, height: 44)
            }
            .accessibilityLabel("Home")
            Spacer()
            Button {
                vmHost.toggleRecents()
            } label: {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.white.opacity(0.9), lineWidth: 2)
                    .frame(width: 15, height: 15)
                    .frame(width: 68, height: 44)
            }
            .accessibilityLabel("Recent apps")
            Spacer()
        }
        .background(Color.black.opacity(0.76))
        .overlay(Divider().background(Color.white.opacity(0.1)), alignment: .top)
    }

    private var bootingOverlay: some View {
        VStack(spacing: 14) {
            ProgressView().tint(.white)
            Text("Opening \(vmHost.detectedLauncherName)...")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.043, green: 0.059, blue: 0.090))
    }

    private var stoppedOverlay: some View {
        VStack(spacing: 16) {
            Image(systemName: "power")
                .font(.system(size: 34))
                .foregroundColor(Color(red: 0.23, green: 0.51, blue: 0.96))
            Text("Android is turned off")
                .font(.headline)
                .foregroundColor(.white)
            HStack(spacing: 12) {
                Button("Launch Android") {
                    vmHost.bootContainer(into: .livePlayer)
                }
                .buttonStyle(.borderedProminent)
                Button("Change ROM") {
                    vmHost.reopenSetupWizard()
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.043, green: 0.059, blue: 0.090))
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
                Text("No apps opened yet")
                    .font(.subheadline)
                    .foregroundColor(.gray)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(vmHost.recentApps) { recent in
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(droidHex: recent.accentHex))
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Text(String(recent.displayName.prefix(1)))
                                            .font(.headline.bold())
                                            .foregroundColor(.white)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(recent.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                    Text("Android App")
                                        .font(.caption)
                                        .foregroundColor(.gray)
                                }
                                Spacer()
                                Button("Open") { vmHost.openApp(recent) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                            .padding(12)
                            .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                            .cornerRadius(14)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.043, green: 0.059, blue: 0.090))
    }

    private func addHomeShortcut(_ app: AndroidAppEntry) {
        if let profileURL = WebClipServer.shared.prepareShortcutProfile(
            appName: app.displayName,
            packageName: app.packageName,
            accentHex: app.accentHex
        ) {
            showToast("Adding \(app.displayName) shortcut...")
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
