import SwiftUI

enum RecoveryTab: String, CaseIterable, Identifiable {
    case flash = "Flash ZIP"
    case modules = "Modules"
    case mounts = "Mounts & Wipe"
    case snapshots = "Snapshots"
    case shell = "Shell"

    var id: String { rawValue }
}

struct RecoveryManagerView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    @ObservedObject var recoveryFlasher: RecoveryZipFlasher
    let onTriggerImport: (ActiveFileImportKind) -> Void
    let onToast: (String) -> Void

    @State private var selectedTab: RecoveryTab = .flash
    @State private var snapshotLabel = ""
    @State private var inspectedModule: FlashedModule?
    @State private var shellInput = ""
    @State private var shellLines: [String] = [
        "DroidPod Recovery Shell (OverlayFS + KernelSU/Magisk)",
        "Commands: id, mount, ls [path], cat <path>, getprop, clear"
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Recovery Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TWRP & Module Recovery")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Text("OverlayFS: \(overlayFS.mountState.rawValue)")
                        .font(.caption2.monospaced())
                        .foregroundColor(overlayFS.mountState == .mountedRW ? .orange : .green)
                }
                Spacer()
                Button("Boot Android") {
                    vmHost.bootContainer(into: .livePlayer)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Color.blue)
                .foregroundColor(.white)
                .cornerRadius(8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(red: 0.07, green: 0.09, blue: 0.14))
            .overlay(Divider().background(Color.white.opacity(0.08)), alignment: .bottom)

            if recoveryFlasher.safeModeTriggered {
                HStack(spacing: 10) {
                    Text("Safe Mode triggered after repeated boot failures.")
                        .font(.caption)
                        .foregroundColor(.white)
                    Spacer()
                    Button("Disable All") {
                        recoveryFlasher.disableAllModulesSafeMode(overlayFS: overlayFS)
                        onToast("All modules disabled")
                    }
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(6)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.22))
            }

            // Segmented Tabs
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RecoveryTab.allCases) { tab in
                        Button {
                            selectedTab = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(selectedTab == tab ? Color.orange.opacity(0.25) : Color.white.opacity(0.06))
                                .foregroundColor(selectedTab == tab ? .orange : Color(white: 0.72))
                                .cornerRadius(8)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .background(Color(red: 0.05, green: 0.07, blue: 0.11))

            switch selectedTab {
            case .flash:
                flashTab
            case .modules:
                modulesTab
            case .mounts:
                mountsTab
            case .snapshots:
                snapshotsTab
            case .shell:
                shellTab
            }
        }
        .background(Color(red: 0.04, green: 0.06, blue: 0.09))
        .sheet(item: $inspectedModule) { mod in
            moduleScriptSheet(mod)
        }
    }

    private var flashTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Flash ZIP Package")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Text("Supports GApps, KernelSU modules, Magisk modules, and updater-script system overlays.")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.68))
                    Button {
                        onTriggerImport(.zipPackage)
                    } label: {
                        HStack {
                            Image(systemName: "bolt.shield.fill")
                            Text(recoveryFlasher.isFlashing ? "Flashing..." : "Select & Flash ZIP from Files")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.orange)
                        .foregroundColor(.black)
                        .cornerRadius(10)
                    }
                    .disabled(recoveryFlasher.isFlashing)
                }
                .padding(14)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Recovery Console")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.gray)
                    if recoveryFlasher.flashLogs.isEmpty {
                        Text("Ready to flash.")
                            .font(.caption2.monospaced())
                            .foregroundColor(.gray)
                    } else {
                        ForEach(Array(recoveryFlasher.flashLogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundColor(line.hasPrefix("!") ? .red : (line.hasPrefix("  +") ? .green : .white))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.6))
                .cornerRadius(12)
            }
            .padding(14)
        }
    }

    private var modulesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if recoveryFlasher.flashedModules.isEmpty {
                    VStack(spacing: 10) {
                        Text("No KernelSU / Magisk modules installed.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                        Button("Flash Module ZIP") {
                            onTriggerImport(.zipPackage)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    ForEach(recoveryFlasher.flashedModules) { mod in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mod.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(.white)
                                    Text("\(mod.kind.rawValue) · v\(mod.version) · \(mod.author)")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(Color(white: 0.65))
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { mod.enabled },
                                    set: { _ in
                                        recoveryFlasher.toggleModule(mod, overlayFS: overlayFS)
                                        onToast(mod.enabled ? "Disabled \(mod.name)" : "Enabled \(mod.name)")
                                    }
                                ))
                                .labelsHidden()
                            }

                            Text(mod.descriptionText)
                                .font(.caption)
                                .foregroundColor(Color(white: 0.72))

                            HStack(spacing: 8) {
                                Text("\(mod.extractedPaths.count) files")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.gray)
                                if mod.hasPostFsData || mod.hasServiceScript {
                                    Button("Inspect Scripts") {
                                        inspectedModule = mod
                                    }
                                    .font(.caption2)
                                    .foregroundColor(.blue)
                                }
                                Spacer()
                                Button("Remove") {
                                    recoveryFlasher.removeModule(mod, overlayFS: overlayFS)
                                    vmHost.refreshSystemDiscovery()
                                    onToast("Removed \(mod.name)")
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.red)
                            }
                        }
                        .padding(14)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                        .cornerRadius(12)
                    }
                }
            }
            .padding(14)
        }
    }

    private var mountsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Partition Mount Controls")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Text("/system (system.erofs + OverlayFS): \(overlayFS.mountState.rawValue)")
                        .font(.caption.monospaced())
                        .foregroundColor(.blue)
                    HStack(spacing: 8) {
                        Button("Mount R/O") {
                            overlayFS.remountReadOnly()
                            onToast("Mounted R/O")
                        }
                        .buttonStyle(.bordered)
                        Button("Remount R/W") {
                            overlayFS.remountReadWrite()
                            onToast("Mounted R/W")
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Unmount") {
                            overlayFS.unmountSystem()
                            onToast("Unmounted /system")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Wipe & Recovery Actions")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Button("Disable All Modules (Safe Mode)") {
                        recoveryFlasher.disableAllModulesSafeMode(overlayFS: overlayFS)
                        onToast("All modules disabled")
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)

                    Button("Wipe OverlayFS Layer (Reset /system to clean EROFS)") {
                        try? overlayFS.resetOverlay()
                        vmHost.refreshSystemDiscovery()
                        onToast("OverlayFS wiped cleanly")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)
            }
            .padding(14)
        }
    }

    private var snapshotsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    TextField("Snapshot label (e.g. Before GApps)", text: $snapshotLabel)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("Backup") {
                        recoveryFlasher.createSnapshot(label: snapshotLabel, overlayFS: overlayFS)
                        snapshotLabel = ""
                        onToast("Snapshot created")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if recoveryFlasher.snapshots.isEmpty {
                    Text("No snapshots saved yet. Create a checkpoint before flashing risky modules.")
                        .font(.caption)
                        .foregroundColor(.gray)
                } else {
                    ForEach(recoveryFlasher.snapshots) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.white)
                                Text("\(snap.fileCount) overlay files")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            Button("Restore") {
                                recoveryFlasher.restoreSnapshot(snap, overlayFS: overlayFS)
                                vmHost.refreshSystemDiscovery()
                                onToast("Restored \(snap.label)")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            Button("Delete") {
                                recoveryFlasher.deleteSnapshot(snap, overlayFS: overlayFS)
                            }
                            .font(.caption)
                            .foregroundColor(.red)
                        }
                        .padding(12)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                        .cornerRadius(10)
                    }
                }
            }
            .padding(14)
        }
    }

    private var shellTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(shellLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.caption2.monospaced())
                            .foregroundColor(line.hasPrefix("# ") ? .green : .white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
            HStack(spacing: 8) {
                Text("#")
                    .font(.caption.monospaced().bold())
                    .foregroundColor(.green)
                TextField("ls /system", text: $shellInput)
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
                    .onSubmit(runShell)
                Button("Run", action: runShell)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(10)
            .background(Color(red: 0.06, green: 0.08, blue: 0.12))
        }
        .background(Color.black)
    }

    private func runShell() {
        let trimmed = shellInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        shellLines.append("# \(trimmed)")
        shellInput = ""
        let parts = trimmed.split(separator: " ").map(String.init)
        switch parts.first ?? "" {
        case "clear":
            shellLines = []
        case "id":
            shellLines.append("uid=0(root) gid=0(root) context=u:r:su:s0")
        case "mount":
            shellLines.append("system.erofs on /system type erofs+overlay (\(overlayFS.mountState.rawValue))")
        case "ls":
            let path = parts.count > 1 ? parts[1] : "/system"
            let nodes = overlayFS.listMergedDirectory(at: path)
            shellLines.append(nodes.isEmpty ? "(empty)" : nodes.map { $0.isDirectory ? "\($0.name)/" : $0.name }.joined(separator: "  "))
        case "cat":
            guard parts.count > 1 else { shellLines.append("usage: cat <path>"); return }
            shellLines.append(overlayFS.readMergedFileText(at: parts[1]) ?? "unreadable")
        case "getprop":
            shellLines.append(contentsOf: vmHost.buildProps.map { "[\($0.key)]: [\($0.value)]" })
        default:
            shellLines.append("sh: \(trimmed): unknown command")
        }
    }

    private func moduleScriptSheet(_ mod: FlashedModule) -> some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let post = mod.postFsDataPreview {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("post-fs-data.sh")
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundColor(.orange)
                            Text(post)
                                .font(.caption2.monospaced())
                                .foregroundColor(.white)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black)
                        .cornerRadius(8)
                    }
                    if let svc = mod.serviceScriptPreview {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("service.sh")
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundColor(.green)
                            Text(svc)
                                .font(.caption2.monospaced())
                                .foregroundColor(.white)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black)
                        .cornerRadius(8)
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.04, green: 0.06, blue: 0.09))
            .navigationTitle(mod.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { inspectedModule = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
