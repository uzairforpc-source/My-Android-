import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @State private var showingFilePicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("DroidPod")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text("Select a custom ARM64 EROFS system image once from Files. DroidPod mounts OverlayFS, binds MoltenVK/Metal at 60/120Hz, links your Shared Files folder, and boots straight into the Launcher.")
                        .font(.subheadline)
                        .foregroundColor(Color(white: 0.72))
                        .lineSpacing(3)
                }
                .padding(.top, 28)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Best Recommended ARM64 ROMs")
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.blue)
                    RomRecommendationRow(rank: "1", title: "TrebleDroid AOSP 13 / 14", variant: "arm64_bvN · Vanilla · EROFS")
                    RomRecommendationRow(rank: "2", title: "AndyYan LineageOS 20 / 21", variant: "arm64_bvN · Vanilla · EROFS")
                    RomRecommendationRow(rank: "3", title: "Waydroid LineageOS ARM64", variant: "Minimal container system image")
                    Text("Pick Vanilla (no GApps) and flash GApps, KernelSU, or Magisk modules afterward inside Recovery Manager.")
                        .font(.caption2)
                        .foregroundColor(Color(white: 0.6))
                }
                .padding(16)
                .background(Color(red: 0.08, green: 0.11, blue: 0.16))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
                .cornerRadius(14)

                if let error = vmHost.setupError {
                    Text(error)
                        .font(.footnote)
                        .foregroundColor(Color(red: 0.98, green: 0.45, blue: 0.45))
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12))
                        .cornerRadius(10)
                }

                if vmHost.lifecycle == .importing {
                    HStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text(vmHost.importProgressMessage)
                            .font(.subheadline.monospaced())
                            .foregroundColor(.white)
                    }
                    .padding(.vertical, 12)
                } else {
                    Button {
                        showingFilePicker = true
                    } label: {
                        HStack {
                            Image(systemName: "folder.badge.plus")
                            Text("Select system.erofs from Files")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                }
            }
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.04, green: 0.06, blue: 0.09).ignoresSafeArea())
        .fileImporter(
            isPresented: $showingFilePicker,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    await vmHost.importSystemErofs(from: url)
                }
            case .failure(let error):
                vmHost.setupError = error.localizedDescription
            }
        }
    }
}

private struct RomRecommendationRow: View {
    let rank: String
    let title: String
    let variant: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(rank)
                .font(.caption.monospaced().weight(.bold))
                .foregroundColor(.blue)
                .frame(width: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                Text(variant)
                    .font(.caption2.monospaced())
                    .foregroundColor(Color(white: 0.62))
            }
        }
    }
}
