import SwiftUI
import UniformTypeIdentifiers

struct SharedFilesSheetView: View {
    @ObservedObject var sharedFiles: SharedFilesManager
    @ObservedObject var vmHost: AndroidVMHost
    @ObservedObject var overlayFS: OverlayFSManager
    @ObservedObject var recoveryFlasher: RecoveryZipFlasher
    let onToast: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var showingImporter = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Guest mounts: /sdcard/iOS-Shared · /mnt/shared")
                        .font(.caption.monospaced())
                        .foregroundColor(.blue)
                    Text("Place APKs, GApps/KernelSU ZIPs, or media inside On My iPhone › DroidPod › Shared in the iOS Files app.")
                        .font(.caption)
                        .foregroundColor(Color(white: 0.68))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(red: 0.07, green: 0.09, blue: 0.14))

                if sharedFiles.items.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 32))
                            .foregroundColor(.blue)
                        Text("Shared folder is empty")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                        Button("Import File from iOS Files") {
                            showingImporter = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(sharedFiles.items) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.white)
                                        Text("\(item.kind.rawValue) · \(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(.gray)
                                    }
                                    Spacer()
                                }

                                HStack(spacing: 8) {
                                    if item.kind == .apk {
                                        Button("Install") {
                                            Task { @MainActor in
                                                let msg = await vmHost.installApkFromFiles(url: item.url)
                                                onToast(msg)
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)

                                        Button("Queue AOT") {
                                            let msg = sharedFiles.queueApkForAot(item)
                                            onToast(msg)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    } else if item.kind == .zip {
                                        Button("Flash in Recovery") {
                                            Task { @MainActor in
                                                vmHost.containerMode = .recoveryManager
                                                dismiss()
                                                let ok = await recoveryFlasher.flashZip(from: item.url, overlayFS: overlayFS)
                                                if ok {
                                                    vmHost.refreshSystemDiscovery()
                                                    onToast("Flashed \(item.name)")
                                                }
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.orange)
                                        .controlSize(.small)
                                    } else if item.kind == .erofs {
                                        Button("Boot Image") {
                                            Task { @MainActor in
                                                await vmHost.importSystemErofs(from: item.url)
                                                dismiss()
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                    Spacer()
                                    Button("Delete") {
                                        sharedFiles.deleteItem(item)
                                    }
                                    .font(.caption)
                                    .foregroundColor(.red)
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(Color(red: 0.08, green: 0.11, blue: 0.16))
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(Color(red: 0.04, green: 0.06, blue: 0.09))
            .navigationTitle("Shared iOS Files Bridge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Import") { showingImporter = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.data, .item, .zip],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let msg = sharedFiles.importFile(from: url)
                    onToast(msg)
                }
            }
            .onAppear { sharedFiles.refresh() }
        }
        .preferredColorScheme(.dark)
    }
}
