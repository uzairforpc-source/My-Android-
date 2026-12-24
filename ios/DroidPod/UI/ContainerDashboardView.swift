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
    @Environment(\.openURL) private var openURL

    @State private var activeImportKind: ActiveFileImportKind?
    @State private var isImporterPresented = false
    @State private var toastMessage: String?

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topToolbar

                ZStack {
                    if vmHost.lifecycle == .stopped {
                        stoppedOverlay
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
                    }

                    if let toast = toastMessage {
                        VStack {
                            Text(toast)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.black.opacity(0.85))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.white.opacity(0.15), lineWidth: 1)
                                )
                                .cornerRadius(8)
                                .padding(.top, 10)
                            Spacer()
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                bottomNavBar
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background(Color(red: 0.04, green: 0.06, blue: 0.09))
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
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
                    showToast("Loaded system.erofs")
                case .apkPackage:
                    let msg = await vmHost.installApkFromFiles(url: url)
                    showToast(msg)
                case .zipPackage:
                    if let recoveryApp = vmHost.installedApps.first(where: { $0.windowKind == .recovery }) {
                        vmHost.openApp(recoveryApp)
                    }
                    let ok = await recoveryFlasher.flashZip(from: url, overlayFS: overlayFS)
                    if ok {
                        vmHost.refreshSystemDiscovery()
                        showToast("Flashed ZIP to OverlayFS")
                    } else {
                        showToast("Flash failed — check Recovery logs")
                    }
                }
            }
        }
    }

    private var topToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(mountIndicatorColor)
                    .frame(width: 8, height: 8)
                Text(vmHost.detectedLauncherName)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("·")
                    .foregroundColor(.gray)
                Text(shortMountLabel)
                    .font(.caption2.monospaced())
                    .foregroundColor(mountIndicatorColor)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                activeImportKind = .zipPackage
                isImporterPresented = true
            } label: {
                Label("Flash ZIP", systemImage: "bolt.shield")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.2))
                    .foregroundColor(.orange)
                    .cornerRadius(7)
            }

            Button {
                activeImportKind = .apkPackage
                isImporterPresented = true
            } label: {
                Label("APK", systemImage: "plus.app")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.blue.opacity(0.2))
                    .foregroundColor(.blue)
                    .cornerRadius(7)
            }

            Menu {
                Button("Remount /system R/W (OverlayFS)") {
                    overlayFS.remountReadWrite()
                    showToast("Mounted /system R/W")
                }
                Button("Remount /system R/O") {
                    overlayFS.remountReadOnly()
                    showToast("Mounted /system R/O")
                }
                Button("Unmount /system") {
                    overlayFS.unmountSystem()
                    showToast("Unmounted /system")
                }
                Divider()
                Button("Reboot Container") {
                    vmHost.bootContainer()
                    showToast("Rebooted container")
                }
                Button("Stop Container") {
                    vmHost.stopContainer()
                }
                Button("Replace system.erofs from Files") {
                    activeImportKind = .erofsImage
                    isImporterPresented = true
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(7)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(7)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(red: 0.06, green: 0.08, blue: 0.12))
        .overlay(Divider().background(Color.white.opacity(0.08)), alignment: .bottom)
    }

    private var bottomNavBar: some View {
        HStack {
            Spacer()
            Button {
                vmHost.navigateBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(vmHost.activeApp != nil || vmHost.showRecents || vmHost.showAppDrawer ? .white : .gray)
                    .frame(width: 64, height: 38)
            }

            Spacer()

            Button {
                vmHost.navigateHome()
            } label: {
                Circle()
                    .stroke(Color.white.opacity(0.85), lineWidth: 2)
                    .frame(width: 18, height: 18)
                    .frame(width: 64, height: 38)
            }

            Spacer()

            Button {
                vmHost.toggleRecents()
            } label: {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color.white.opacity(0.85), lineWidth: 2)
                    .frame(width: 15, height: 15)
                    .frame(width: 64, height: 38)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .background(Color(red: 0.05, green: 0.07, blue: 0.10))
        .overlay(Divider().background(Color.white.opacity(0.08)), alignment: .top)
    }

    private var stoppedOverlay: some View {
        VStack(spacing: 16) {
            Image(systemName: "power")
                .font(.system(size: 34))
                .foregroundColor(.blue)
            Text("Container Stopped")
                .font(.headline)
                .foregroundColor(.white)
            Button("Boot Android Container") {
                vmHost.bootContainer()
            }
            .buttonStyle(.borderedProminent)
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
                                Button("Open") {
                                    vmHost.openApp(recent)
                                }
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

    private var mountIndicatorColor: Color {
        switch overlayFS.mountState {
        case .mountedRO: return .green
        case .mountedRW: return .orange
        case .unmounted: return .red
        }
    }

    private var shortMountLabel: String {
        switch overlayFS.mountState {
        case .mountedRO: return "R/O"
        case .mountedRW: return "R/W"
        case .unmounted: return "UNMOUNTED"
        }
    }

    private func addHomeShortcut(_ app: AndroidAppEntry) {
        if let profileURL = WebClipServer.shared.prepareShortcutProfile(
            appName: app.displayName,
            packageName: app.packageName,
            accentHex: app.accentHex
        ) {
            showToast("Installing iOS Home shortcut for \(app.displayName)...")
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
