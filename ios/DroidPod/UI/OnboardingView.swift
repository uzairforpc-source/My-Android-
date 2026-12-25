import SwiftUI
import UniformTypeIdentifiers

private enum SetupMode: String, CaseIterable, Identifiable {
    case guided = "Guided ROM Parts"
    case single = "Single File"
    var id: String { rawValue }
}

struct OnboardingView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @Environment(\.openURL) private var openURL

    @State private var mode: SetupMode = .guided
    @State private var pendingSlot: RomSlotKind = .system
    @State private var showingPicker = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(red: 0.043, green: 0.059, blue: 0.090)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Clean Header
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DroidPod")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        Text("Choose your Android ROM files and launcher app below, then tap Launch Android.")
                            .font(.subheadline)
                            .foregroundColor(Color(white: 0.72))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 18)

                    // Mode Switcher
                    Picker("Setup Mode", selection: $mode) {
                        ForEach(SetupMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    if mode == .guided {
                        VStack(spacing: 12) {
                            slotCard(
                                step: "1",
                                title: "System Image",
                                requiredLabel: "Required",
                                hint: "Pick system.img or system.erofs",
                                slot: .system,
                                selection: vmHost.systemSlot
                            )
                            slotCard(
                                step: "2",
                                title: "Vendor Image",
                                requiredLabel: "Optional",
                                hint: "Pick vendor.img if your ROM includes one",
                                slot: .vendor,
                                selection: vmHost.vendorSlot
                            )
                            slotCard(
                                step: "3",
                                title: "Boot Image",
                                requiredLabel: "Optional",
                                hint: "Pick boot.img if your ROM includes one",
                                slot: .boot,
                                selection: vmHost.bootSlot
                            )
                            slotCard(
                                step: "4",
                                title: "Launcher App",
                                requiredLabel: "Optional",
                                hint: "Pick a launcher .apk (like Lawnchair)",
                                slot: .launcherApk,
                                selection: vmHost.launcherSlot
                            )
                        }
                    } else {
                        VStack(spacing: 12) {
                            slotCard(
                                step: "1",
                                title: "ROM Bundle File",
                                requiredLabel: "Required",
                                hint: "Pick one .erofs file or one .zip ROM",
                                slot: .singleBundle,
                                selection: vmHost.systemSlot
                            )
                            slotCard(
                                step: "2",
                                title: "Launcher App",
                                requiredLabel: "Optional",
                                hint: "Pick a launcher .apk (or auto-detect)",
                                slot: .launcherApk,
                                selection: vmHost.launcherSlot
                            )
                        }
                    }

                    // Friendly error banner
                    if let err = vmHost.slotError ?? vmHost.setupError {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(Color(red: 0.98, green: 0.65, blue: 0.25))
                            Text(err)
                                .font(.footnote)
                                .foregroundColor(.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(red: 0.98, green: 0.45, blue: 0.20).opacity(0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color(red: 0.98, green: 0.55, blue: 0.25).opacity(0.35), lineWidth: 1)
                        )
                        .cornerRadius(12)
                    }

                    // Verified Download Helper Trigger
                    Button {
                        vmHost.showRomDownloads = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.title3)
                                .foregroundColor(Color(red: 0.23, green: 0.51, blue: 0.96))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Need a ROM or Launcher APK?")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.white)
                                Text("Get verified free downloads in one tap")
                                    .font(.caption)
                                    .foregroundColor(Color(white: 0.65))
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.gray)
                        }
                        .padding(14)
                        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .cornerRadius(14)
                    }

                    // Plain-English Honesty Note
                    Text("No mounting steps needed—DroidPod prepares files automatically. Note: on a non-jailbroken iPhone without JIT, newly picked APKs cannot execute raw Android OS code on-device; only pre-built ARM64 modules run natively.")
                        .font(.caption2)
                        .foregroundColor(Color(white: 0.52))
                        .lineSpacing(2)
                        .padding(.bottom, 108)
                }
                .padding(.horizontal, 20)
            }

            // Sticky Thumb-Zone Launch Button
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        Color(red: 0.043, green: 0.059, blue: 0.090).opacity(0),
                        Color(red: 0.043, green: 0.059, blue: 0.090)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 24)

                VStack(spacing: 6) {
                    Button {
                        vmHost.launchFromSetup()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill")
                            Text("Launch Android")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(vmHost.canLaunchFromSetup ? Color(red: 0.23, green: 0.51, blue: 0.96) : Color.white.opacity(0.12))
                        .foregroundColor(vmHost.canLaunchFromSetup ? .white : Color(white: 0.5))
                        .cornerRadius(14)
                    }
                    .disabled(!vmHost.canLaunchFromSetup || vmHost.busySlot != nil)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
                .background(Color(red: 0.043, green: 0.059, blue: 0.090))
            }
        }
        .fileImporter(
            isPresented: $showingPicker,
            allowedContentTypes: [.data, .item, .zip],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                let target = pendingSlot
                Task { @MainActor in
                    await vmHost.importRomSlot(target, from: url)
                }
            }
        }
        .sheet(isPresented: $vmHost.showRomDownloads) {
            downloadsSheet
        }
    }

    private func slotCard(
        step: String,
        title: String,
        requiredLabel: String,
        hint: String,
        slot: RomSlotKind,
        selection: RomSlotSelection?
    ) -> some View {
        let isBusy = vmHost.busySlot == slot
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Text(step)
                    .font(.caption.bold())
                    .foregroundColor(selection != nil ? .white : Color(white: 0.72))
                    .frame(width: 28, height: 28)
                    .background(selection != nil ? Color.green.opacity(0.85) : Color.white.opacity(0.1))
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        Text("· \(requiredLabel)")
                            .font(.caption)
                            .foregroundColor(requiredLabel == "Required" ? Color(red: 0.45, green: 0.68, blue: 1.0) : Color(white: 0.55))
                    }
                    if let sel = selection {
                        Text("\(sel.fileName) · \(sel.summary)")
                            .font(.caption)
                            .foregroundColor(Color(red: 0.45, green: 0.90, blue: 0.62))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(hint)
                            .font(.caption)
                            .foregroundColor(Color(white: 0.60))
                    }
                }

                Spacer()

                if isBusy {
                    ProgressView().tint(.white)
                } else {
                    Button(selection != nil ? "Change" : "Choose") {
                        pendingSlot = slot
                        showingPicker = true
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(selection != nil ? Color.white.opacity(0.10) : Color(red: 0.23, green: 0.51, blue: 0.96).opacity(0.22))
                    .foregroundColor(selection != nil ? .white : Color(red: 0.50, green: 0.72, blue: 1.0))
                    .cornerRadius(10)
                }
            }

            if selection != nil {
                HStack {
                    Spacer()
                    Button("Remove file") {
                        vmHost.clearRomSlot(slot)
                    }
                    .font(.caption2)
                    .foregroundColor(Color(white: 0.55))
                }
            }
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.11, blue: 0.16))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(selection != nil ? Color.green.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 1)
        )
        .cornerRadius(14)
    }

    private var downloadsSheet: some View {
        NavigationView {
            List {
                Section {
                    Text("Tap any link below to download directly in Safari. If a file ends in .img.xz, extract it once in your Files app to get the .img file, then pick it inside DroidPod.")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.72))
                        .listRowBackground(Color(red: 0.07, green: 0.09, blue: 0.14))
                }

                Section("Official ROM & Launcher Downloads") {
                    ForEach(RomDownloads.all) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.white)
                                Text(item.subtitle)
                                    .font(.caption)
                                    .foregroundColor(Color(white: 0.65))
                                Text(item.sizeLabel)
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.blue)
                            }
                            Button(item.actionLabel) {
                                openURL(item.url)
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(red: 0.23, green: 0.51, blue: 0.96))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(Color(red: 0.08, green: 0.11, blue: 0.16))
                    }
                }
            }
            .navigationTitle("Get Free ROMs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { vmHost.showRomDownloads = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
