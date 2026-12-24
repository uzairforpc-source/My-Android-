import SwiftUI
import UniformTypeIdentifiers

struct ContainerDashboardView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    @Environment(\.openURL) private var openURL

    @State private var selectedTab: DashboardTab = .apps
    @State private var showingReplacePicker = false
    @State private var customFilePath = "/system/etc/hosts"
    @State private var customFileBody = "127.0.0.1 localhost\n::1 ip6-localhost\n"
    @State private var statusBanner: String?

    enum DashboardTab: String, CaseIterable {
        case apps = "Apps"
        case system = "System Mount"
        case image = "EROFS"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $selectedTab) {
                    ForEach(DashboardTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if let banner = statusBanner {
                    Text(banner)
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.blue.opacity(0.25))
                }

                switch selectedTab {
                case .apps:
                    appsGridView
                case .system:
                    systemMountView
                case .image:
                    erofsInfoView
                }
            }
            .background(Color(red: 0.04, green: 0.06, blue: 0.09).ignoresSafeArea())
            .navigationTitle("DroidPod")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(vmHost.lifecycle == .running ? "Stop" : "Boot") {
                        if vmHost.lifecycle == .running {
                            vmHost.stopContainer()
                        } else {
                            vmHost.bootContainer()
                        }
                    }
                }
            }
            .fileImporter(
                isPresented: $showingReplacePicker,
                allowedContentTypes: [.data, .item],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task {
                        await vmHost.importSystemErofs(from: url)
                    }
                }
            }
        }
    }

    private var appsGridView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let active = vmHost.activePackage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Active Foreground Package")
                            .font(.caption)
                            .foregroundColor(Color(white: 0.6))
                        Text(active)
                            .font(.headline.monospaced())
                            .foregroundColor(.green)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                    .cornerRadius(12)
                }

                ForEach(vmHost.installedApps) { app in
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.blue.opacity(0.22))
                            .frame(width: 44, height: 44)
                            .overlay(
                                Text(String(app.displayName.prefix(1)))
                                    .font(.headline.bold())
                                    .foregroundColor(.white)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Text(app.packageName)
                                .font(.caption.monospaced())
                                .foregroundColor(Color(white: 0.62))
                        }

                        Spacer()

                        Button("Home Icon") {
                            if let profileURL = WebClipServer.shared.prepareShortcutProfile(
                                appName: app.displayName,
                                packageName: app.packageName,
                                accentHex: app.accentHex
                            ) {
                                statusBanner = "Opening Safari to install \(app.displayName) Home Screen profile..."
                                openURL(profileURL)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)

                        Button("Launch") {
                            vmHost.launchApp(packageName: app.packageName)
                            statusBanner = "Launched \(app.packageName)"
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(12)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                    .cornerRadius(12)
                }
            }
            .padding(16)
        }
    }

    private var systemMountView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Mount State: \(overlayFS.mountState.rawValue)")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(overlayFS.lastLogMessage)
                        .font(.caption.monospaced())
                        .foregroundColor(Color(white: 0.65))

                    HStack(spacing: 10) {
                        Button("Unmount") { overlayFS.unmountSystem() }
                            .buttonStyle(.bordered)
                        Button("Remount R/W") { overlayFS.remountReadWrite() }
                            .buttonStyle(.borderedProminent)
                        Button("Remount R/O") { overlayFS.remountReadOnly() }
                            .buttonStyle(.bordered)
                    }
                    .padding(.top, 4)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Modify /system via OverlayFS")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)

                    TextField("Path inside /system", text: $customFilePath)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())

                    TextEditor(text: $customFileBody)
                        .frame(height: 96)
                        .font(.caption.monospaced())
                        .cornerRadius(8)

                    HStack {
                        Button("Write to Upper Layer") {
                            do {
                                try overlayFS.writeSystemFile(relativePath: customFilePath, content: customFileBody)
                                statusBanner = "Saved \(customFilePath) to OverlayFS upperdir"
                            } catch {
                                statusBanner = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Whiteout Delete") {
                            do {
                                try overlayFS.whiteoutDelete(relativePath: customFilePath)
                                statusBanner = "Created whiteout for \(customFilePath)"
                            } catch {
                                statusBanner = error.localizedDescription
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("OverlayFS Upper Deltas (\(overlayFS.deltas.count))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Button("Reset Overlay") {
                            try? overlayFS.resetOverlay()
                        }
                        .font(.caption)
                    }

                    if overlayFS.deltas.isEmpty {
                        Text("No modifications written yet. system.erofs remains unmodified.")
                            .font(.caption)
                            .foregroundColor(Color(white: 0.6))
                    } else {
                        ForEach(overlayFS.deltas) { delta in
                            HStack {
                                Text(delta.action.rawValue)
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundColor(delta.action == .whiteout ? .red : .orange)
                                Text(delta.relativePath)
                                    .font(.caption.monospaced())
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(delta.sizeBytes) B")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(Color(white: 0.6))
                            }
                        }
                    }
                }
                .padding(16)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)
            }
            .padding(16)
        }
    }

    private var erofsInfoView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let meta = vmHost.erofsMetadata {
                    InfoRow(label: "Volume", value: meta.volumeName)
                    InfoRow(label: "Superblock Magic", value: "0xE0F5E1E2")
                    InfoRow(label: "Block Size", value: "\(meta.blockSize) bytes")
                    InfoRow(label: "Total Blocks", value: "\(meta.totalBlocks)")
                    InfoRow(label: "Inodes", value: "\(meta.totalInodes)")
                    InfoRow(label: "UUID", value: meta.uuid)
                    InfoRow(label: "Staged Size", value: ByteCountFormatter.string(fromByteCount: meta.fileSizeBytes, countStyle: .file))
                }

                Button("Replace system.erofs from Files") {
                    showingReplacePicker = true
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 8)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(Color(white: 0.6))
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .foregroundColor(.white)
        }
        .padding(.vertical, 6)
        .overlay(Divider(), alignment: .bottom)
    }
}
