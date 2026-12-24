import SwiftUI

struct AndroidAppWindowRouter: View {
    let app: AndroidAppEntry
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    @ObservedObject var recoveryFlasher: RecoveryZipFlasher
    let onTriggerImport: (ActiveFileImportKind) -> Void
    let onAddHomeShortcut: (AndroidAppEntry) -> Void
    let onToast: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // App Window Title Bar
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(droidHex: app.accentHex))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Text(String(app.displayName.prefix(1)))
                            .font(.caption.bold())
                            .foregroundColor(.white)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Text(app.packageName)
                        .font(.caption2.monospaced())
                        .foregroundColor(.gray)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    onAddHomeShortcut(app)
                } label: {
                    Image(systemName: "plus.square.on.square")
                        .font(.caption)
                        .foregroundColor(.blue)
                        .padding(6)
                        .background(Color.blue.opacity(0.15))
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(red: 0.08, green: 0.11, blue: 0.16))
            .overlay(Divider().background(Color.white.opacity(0.08)), alignment: .bottom)

            switch app.windowKind {
            case .recovery:
                RecoveryFlasherGUI(
                    overlayFS: overlayFS,
                    recoveryFlasher: recoveryFlasher,
                    onPickZip: { onTriggerImport(.zipPackage) },
                    onRefreshApps: { vmHost.refreshSystemDiscovery() }
                )
            case .fileManager:
                RootFileManagerGUI(overlayFS: overlayFS, onToast: onToast)
            case .propEditor:
                PropEditorGUI(vmHost: vmHost, overlayFS: overlayFS, onToast: onToast)
            case .apkInstaller:
                ApkInstallerGUI(
                    vmHost: vmHost,
                    onPickApk: { onTriggerImport(.apkPackage) },
                    onOpenApp: { vmHost.openApp($0) },
                    onAddShortcut: onAddHomeShortcut
                )
            case .settings:
                AndroidSettingsGUI(
                    vmHost: vmHost,
                    overlayFS: overlayFS,
                    onPickErofs: { onTriggerImport(.erofsImage) },
                    onToast: onToast
                )
            case .terminal:
                RootShellGUI(vmHost: vmHost, overlayFS: overlayFS)
            case .launcherInfo, .genericApk:
                GenericApkWindowGUI(
                    app: app,
                    vmHost: vmHost,
                    overlayFS: overlayFS,
                    onAddShortcut: { onAddHomeShortcut(app) }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09))
    }
}

// MARK: - 1. Recovery ZIP Flasher GUI (GApps, Magisk, updater-script)

private struct RecoveryFlasherGUI: View {
    @ObservedObject var overlayFS: OverlayFSManager
    @ObservedObject var recoveryFlasher: RecoveryZipFlasher
    let onPickZip: () -> Void
    let onRefreshApps: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TWRP-Style OverlayFS Recovery")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Select any flashable ZIP (GApps, Magisk modules, or system overlays) from Files. DroidPod automatically mounts /system R/W and extracts payloads into OverlayFS.")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.68))

                    Button(action: onPickZip) {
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
                    .padding(.top, 4)
                }
                .padding(14)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Recovery Console Output")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.gray)

                    if recoveryFlasher.flashLogs.isEmpty {
                        Text("Waiting for ZIP selection...")
                            .font(.caption.monospaced())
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
                .background(Color.black.opacity(0.55))
                .cornerRadius(12)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Flashed Packages & Modules (\(recoveryFlasher.flashedModules.count))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)

                    if recoveryFlasher.flashedModules.isEmpty {
                        Text("No ZIP packages flashed yet.")
                            .font(.caption)
                            .foregroundColor(.gray)
                    } else {
                        ForEach(recoveryFlasher.flashedModules) { mod in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mod.name)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundColor(.white)
                                    Text("\(mod.kind.rawValue) · \(mod.extractedPaths.count) files")
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.gray)
                                }
                                Spacer()
                                Button("Remove") {
                                    recoveryFlasher.removeModule(mod, overlayFS: overlayFS)
                                    onRefreshApps()
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .tint(.red)
                            }
                            .padding(10)
                            .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                            .cornerRadius(10)
                        }
                    }
                }
            }
            .padding(14)
        }
    }
}

// MARK: - 2. Root File Manager GUI

private struct RootFileManagerGUI: View {
    @ObservedObject var overlayFS: OverlayFSManager
    let onToast: (String) -> Void

    @State private var currentPath = "/"
    @State private var nodes: [VFSNode] = []
    @State private var editingFilePath: String?
    @State private var editingContent: String = ""
    @State private var newFileName: String = ""
    @State private var showingNewFilePrompt = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    navigateUp()
                } label: {
                    Image(systemName: "arrow.up.left")
                        .font(.caption)
                        .padding(6)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(6)
                }
                .disabled(currentPath == "/")

                Text(currentPath)
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

                Button {
                    showingNewFilePrompt.toggle()
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.caption)
                        .padding(6)
                        .background(Color.blue.opacity(0.2))
                        .foregroundColor(.blue)
                        .cornerRadius(6)
                }

                Button(overlayFS.mountState == .mountedRW ? "R/W" : "Mount R/W") {
                    overlayFS.remountReadWrite()
                    reload()
                    onToast("Mounted /system R/W")
                }
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(overlayFS.mountState == .mountedRW ? Color.orange.opacity(0.25) : Color.white.opacity(0.08))
                .foregroundColor(overlayFS.mountState == .mountedRW ? .orange : .white)
                .cornerRadius(6)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(red: 0.06, green: 0.08, blue: 0.12))

            if showingNewFilePrompt {
                HStack {
                    TextField("filename (e.g. hosts)", text: $newFileName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospaced())
                    Button("Create") {
                        let clean = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        let full = currentPath == "/" ? "/\(clean)" : "\(currentPath)/\(clean)"
                        overlayFS.remountReadWrite()
                        try? overlayFS.writeSystemFile(relativePath: full, content: "")
                        newFileName = ""
                        showingNewFilePrompt = false
                        reload()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }

            if let editPath = editingFilePath {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(editPath)
                            .font(.caption.monospaced())
                            .foregroundColor(.blue)
                        Spacer()
                        Button("Close") { editingFilePath = nil }
                            .font(.caption)
                    }
                    TextEditor(text: $editingContent)
                        .font(.caption.monospaced())
                        .cornerRadius(8)
                    HStack {
                        Button("Save via OverlayFS") {
                            do {
                                if overlayFS.mountState != .mountedRW {
                                    overlayFS.remountReadWrite()
                                }
                                try overlayFS.writeSystemFile(relativePath: editPath, content: editingContent)
                                onToast("Saved \(editPath)")
                                editingFilePath = nil
                                reload()
                            } catch {
                                onToast(error.localizedDescription)
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Delete (Whiteout)") {
                            if overlayFS.mountState != .mountedRW {
                                overlayFS.remountReadWrite()
                            }
                            try? overlayFS.whiteoutDelete(relativePath: editPath)
                            onToast("Deleted \(editPath)")
                            editingFilePath = nil
                            reload()
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }
                }
                .padding(14)
            } else if overlayFS.mountState == .unmounted {
                VStack(spacing: 12) {
                    Text("/system is unmounted")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                    Button("Mount R/O") {
                        overlayFS.mountReadOnly()
                        reload()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(nodes) { node in
                    Button {
                        if node.isDirectory {
                            currentPath = node.fullPath
                            reload()
                        } else {
                            editingFilePath = node.fullPath
                            editingContent = overlayFS.readMergedFileText(at: node.fullPath) ?? "[Binary or compressed file — editing creates OverlayFS override]"
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: node.isDirectory ? "folder.fill" : "doc.text")
                                .foregroundColor(node.isDirectory ? .blue : .gray)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.name)
                                    .font(.subheadline.monospaced())
                                    .foregroundColor(.white)
                                Text("\(node.source.rawValue) · \(node.sizeBytes) B")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(node.source == .overlay ? .orange : .gray)
                            }
                            Spacer()
                        }
                    }
                    .listRowBackground(Color(red: 0.06, green: 0.08, blue: 0.12))
                }
                .listStyle(.plain)
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        nodes = overlayFS.listMergedDirectory(at: currentPath)
    }

    private func navigateUp() {
        guard currentPath != "/" else { return }
        let comps = currentPath.split(separator: "/").dropLast()
        currentPath = comps.isEmpty ? "/" : "/" + comps.joined(separator: "/")
        reload()
    }
}

// MARK: - 3. build.prop Visual Prop Editor GUI

private struct PropEditorGUI: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    let onToast: (String) -> Void

    @State private var props: [BuildPropEntry] = []
    @State private var newKey = ""
    @State private var newValue = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("/system/build.prop")
                    .font(.caption.monospaced())
                    .foregroundColor(.gray)
                Spacer()
                Button("Save All to OverlayFS") {
                    do {
                        try vmHost.saveBuildProps(props)
                        onToast("Saved build.prop to OverlayFS")
                    } catch {
                        onToast(error.localizedDescription)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(12)
            .background(Color(red: 0.06, green: 0.08, blue: 0.12))

            ScrollView {
                VStack(spacing: 10) {
                    ForEach($props) { $prop in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(prop.key)
                                .font(.caption2.monospaced())
                                .foregroundColor(.blue)
                            TextField("Value", text: $prop.value)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption.monospaced())
                        }
                        .padding(10)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                        .cornerRadius(8)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add New Property")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                        TextField("Property key (e.g. persist.sys.usb.config)", text: $newKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                        TextField("Value", text: $newValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                        Button("Add Property") {
                            guard !newKey.isEmpty else { return }
                            props.append(BuildPropEntry(key: newKey, value: newValue))
                            newKey = ""
                            newValue = ""
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(12)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                    .cornerRadius(10)
                }
                .padding(14)
            }
        }
        .onAppear {
            props = vmHost.buildProps
        }
    }
}

// MARK: - 4. APK Installer GUI

private struct ApkInstallerGUI: View {
    @ObservedObject var vmHost: AndroidVMHost
    let onPickApk: () -> Void
    let onOpenApp: (AndroidAppEntry) -> Void
    let onAddShortcut: (AndroidAppEntry) -> Void

    private var userApps: [AndroidAppEntry] {
        vmHost.installedApps.filter { !$0.isSystemApp }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Install APK from iOS Files")
                        .font(.headline)
                        .foregroundColor(.white)
                    Text("Pick any .apk file from the iOS Files app to stage it into /data/app and add it to your Android Launcher and iOS Home Screen shortcut list.")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.68))

                    Button(action: onPickApk) {
                        HStack {
                            Image(systemName: "plus.app.fill")
                            Text("Select .apk from Files")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.purple)
                        .foregroundColor(.white)
                        .cornerRadius(10)
                    }
                }
                .padding(14)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                Text("User Installed APKs (\(userApps.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)

                if userApps.isEmpty {
                    Text("No user APKs installed yet.")
                        .font(.caption)
                        .foregroundColor(.gray)
                } else {
                    ForEach(userApps) { uApp in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(uApp.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.white)
                                Text(uApp.packageName)
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            Button("Home") { onAddShortcut(uApp) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Open") { onOpenApp(uApp) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                        .cornerRadius(10)
                    }
                }
            }
            .padding(14)
        }
    }
}

// MARK: - 5. Android Settings GUI

private struct AndroidSettingsGUI: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    let onPickErofs: () -> Void
    let onToast: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("System Partition & OverlayFS")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                    Text("State: \(overlayFS.mountState.rawValue)")
                        .font(.caption.monospaced())
                        .foregroundColor(.blue)
                    HStack(spacing: 8) {
                        Button("Unmount") { overlayFS.unmountSystem() }
                            .buttonStyle(.bordered)
                        Button("Remount R/W") { overlayFS.remountReadWrite() }
                            .buttonStyle(.borderedProminent)
                        Button("Remount R/O") { overlayFS.remountReadOnly() }
                            .buttonStyle(.bordered)
                    }
                    if !overlayFS.deltas.isEmpty {
                        Button("Reset OverlayFS Deltas (\(overlayFS.deltas.count))") {
                            try? overlayFS.resetOverlay()
                            vmHost.refreshSystemDiscovery()
                            onToast("OverlayFS reset")
                        }
                        .font(.caption)
                        .tint(.red)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                if let meta = vmHost.erofsMetadata {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("EROFS System Image")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        SettingMetric(label: "Volume", value: meta.volumeName)
                        SettingMetric(label: "Detected Launcher", value: vmHost.detectedLauncherName)
                        SettingMetric(label: "Magic", value: "0xE0F5E1E2")
                        SettingMetric(label: "Block Size", value: "\(meta.blockSize) B")
                        SettingMetric(label: "Total Blocks", value: "\(meta.totalBlocks)")
                        SettingMetric(label: "Inodes", value: "\(meta.totalInodes)")
                        SettingMetric(
                            label: "Image Size",
                            value: ByteCountFormatter.string(fromByteCount: meta.fileSizeBytes, countStyle: .file)
                        )
                    }
                    .padding(14)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                    .cornerRadius(12)
                }

                Button("Switch / Replace system.erofs from Files") {
                    onPickErofs()
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
    }
}

private struct SettingMetric: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.gray)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .foregroundColor(.white)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 6. Root Shell Terminal GUI

private struct RootShellGUI: View {
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager

    @State private var command = ""
    @State private var outputLines: [String] = [
        "DroidPod Android Root Shell (OverlayFS VFS)",
        "Type 'help' for supported commands (ls, cat, getprop, mount, pm list packages)."
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(outputLines.enumerated()), id: \.offset) { _, line in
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
                TextField("ls /system", text: $command)
                    .font(.caption.monospaced())
                    .foregroundColor(.white)
                    .onSubmit(runCommand)
                Button("Run", action: runCommand)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(10)
            .background(Color(red: 0.06, green: 0.08, blue: 0.12))
        }
        .background(Color.black)
    }

    private func runCommand() {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        outputLines.append("# \(trimmed)")
        command = ""

        let parts = trimmed.split(separator: " ").map(String.init)
        let cmd = parts.first ?? ""

        switch cmd {
        case "clear":
            outputLines = []
        case "help":
            outputLines.append("Commands: id, uname -a, mount, ls [path], cat <path>, getprop [key], pm list packages, clear")
        case "id":
            outputLines.append("uid=0(root) gid=0(root) context=u:r:su:s0")
        case "uname":
            outputLines.append("Linux droidpod-arm64 6.1.75-android14 #1 SMP PREEMPT aarch64")
        case "mount":
            outputLines.append("system.erofs on /system type erofs+overlay (\(overlayFS.mountState.rawValue))")
        case "ls":
            let path = parts.count > 1 ? parts[1] : "/system"
            let entries = overlayFS.listMergedDirectory(at: path)
            if entries.isEmpty {
                outputLines.append("ls: \(path): empty or unmounted")
            } else {
                outputLines.append(entries.map { $0.isDirectory ? "\($0.name)/" : $0.name }.joined(separator: "  "))
            }
        case "cat":
            guard parts.count > 1 else {
                outputLines.append("usage: cat <path>")
                return
            }
            if let text = overlayFS.readMergedFileText(at: parts[1]) {
                outputLines.append(contentsOf: text.components(separatedBy: .newlines))
            } else {
                outputLines.append("cat: \(parts[1]): unreadable or not found")
            }
        case "getprop":
            if parts.count > 1 {
                outputLines.append(vmHost.propValue(for: parts[1], fallback: ""))
            } else {
                outputLines.append(contentsOf: vmHost.buildProps.map { "[\($0.key)]: [\($0.value)]" })
            }
        case "pm":
            outputLines.append(contentsOf: vmHost.installedApps.map { "package:\($0.packageName)" })
        default:
            outputLines.append("sh: \(cmd): command not found")
        }
    }
}

// MARK: - 7. Discovered EROFS / User APK Inspector Window

private struct GenericApkWindowGUI: View {
    let app: AndroidAppEntry
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    let onAddShortcut: () -> Void

    @State private var apkEntries: [String] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(app.displayName)
                        .font(.title3.bold())
                        .foregroundColor(.white)
                    SettingMetric(label: "Package", value: app.packageName)
                    SettingMetric(label: "APK Path", value: app.apkPath)
                    SettingMetric(label: "Origin", value: app.isSystemApp ? "System (EROFS / OverlayFS)" : "User (/data/app)")
                    SettingMetric(label: "Mount Mode", value: overlayFS.mountState.rawValue)

                    HStack(spacing: 10) {
                        Button("Add to iOS Home Screen") {
                            onAddShortcut()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .cornerRadius(12)

                if !apkEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("APK Archive Contents (\(apkEntries.count) entries)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        ForEach(apkEntries.prefix(30), id: \.self) { item in
                            Text(item)
                                .font(.caption2.monospaced())
                                .foregroundColor(Color(white: 0.7))
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                    .cornerRadius(12)
                }
            }
            .padding(14)
        }
        .onAppear {
            loadApkEntries()
        }
    }

    private func loadApkEntries() {
        let rel = app.apkPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let candidateURL: URL
        if app.apkPath.hasPrefix("/data/app/") {
            let sub = app.apkPath.replacingOccurrences(of: "/data/app/", with: "")
            candidateURL = overlayFS.dataAppDir.appendingPathComponent(sub)
        } else {
            candidateURL = overlayFS.upperDir.appendingPathComponent(rel)
        }

        guard FileManager.default.fileExists(atPath: candidateURL.path) else { return }
        var raw = [zip_entry_info_t](repeating: zip_entry_info_t(), count: 128)
        let count = zip_list_entries(candidateURL.path, &raw, 128)
        if count > 0 {
            apkEntries = (0..<Int(count)).map { idx in
                var nameTuple = raw[idx].name
                return withUnsafeBytes(of: &nameTuple) { ptr in
                    let bytes = ptr.prefix { $0 != 0 }
                    return String(bytes: bytes, encoding: .utf8) ?? ""
                }
            }.filter { !$0.isEmpty }
        }
    }
}
