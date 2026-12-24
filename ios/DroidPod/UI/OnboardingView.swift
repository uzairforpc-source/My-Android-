import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @ObservedObject var vmHost: AndroidVMHost
    @State private var showingFilePicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                Text("DroidPod")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Text("Select your system.erofs image from Files once. DroidPod verifies the EROFS superblock, stages the image, sets up an OverlayFS modification layer, and boots automatically.")
                    .font(.body)
                    .foregroundColor(Color(white: 0.72))
                    .lineSpacing(4)
            }

            VStack(alignment: .leading, spacing: 14) {
                StepRow(index: "01", title: "Pick system.erofs from iOS Files", detail: "Supports Twoyi and standard Android EROFS images")
                StepRow(index: "02", title: "Verify & stage automatically", detail: "Checks 0xE0F5E1E2 superblock and stages into container")
                StepRow(index: "03", title: "Mount OverlayFS layer", detail: "Supports one-tap Unmount, Remount R/W, and R/O")
            }
            .padding(20)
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
                    ProgressView()
                        .tint(.white)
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

            Spacer()
        }
        .padding(24)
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

private struct StepRow: View {
    let index: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text(index)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundColor(.blue)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundColor(Color(white: 0.62))
            }
        }
    }
}
