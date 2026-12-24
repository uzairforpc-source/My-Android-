import SwiftUI

struct LauncherDesktopView: View {
    @ObservedObject var vmHost: AndroidVMHost
    let availableWidth: CGFloat
    let onOpenApp: (AndroidAppEntry) -> Void
    let onAddHomeShortcut: (AndroidAppEntry) -> Void

    @State private var searchText = ""

    private var filteredApps: [AndroidAppEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return vmHost.installedApps }
        return vmHost.installedApps.filter {
            $0.displayName.lowercased().contains(q) || $0.packageName.lowercased().contains(q)
        }
    }

    private var gridColumns: [GridItem] {
        let count = availableWidth > 540 ? 6 : 4
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var dockApps: [AndroidAppEntry] {
        let preferred: [AppWindowKind] = [.fileManager, .recovery, .propEditor, .settings]
        return preferred.compactMap { kind in
            vmHost.installedApps.first { $0.windowKind == kind }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Android Clock / Device Header Card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Android \(vmHost.propValue(for: "ro.build.version.release", fallback: "14"))")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.blue)
                    Text("·")
                        .foregroundColor(.gray)
                    Text(vmHost.propValue(for: "ro.product.model", fallback: "Twoyi Container"))
                        .font(.caption)
                        .foregroundColor(Color(white: 0.72))
                    Spacer()
                    Text("\(vmHost.installedApps.count) apps")
                        .font(.caption.monospaced())
                        .foregroundColor(Color(white: 0.6))
                }

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundColor(.gray)
                    TextField("Search \(vmHost.detectedLauncherName) apps...", text: $searchText)
                        .font(.subheadline)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.08))
                .cornerRadius(10)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(filteredApps) { app in
                        Button {
                            onOpenApp(app)
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color(droidHex: app.accentHex))
                                    .frame(width: 54, height: 54)
                                    .overlay(
                                        Image(systemName: iconSymbol(for: app))
                                            .font(.system(size: 22, weight: .semibold))
                                            .foregroundColor(.white)
                                    )

                                Text(app.displayName)
                                    .font(.caption2.weight(.medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .contextMenu {
                            Button {
                                onOpenApp(app)
                            } label: {
                                Label("Open App", systemImage: "arrow.up.right.square")
                            }
                            Button {
                                onAddHomeShortcut(app)
                            } label: {
                                Label("Add to iOS Home Screen", systemImage: "plus.square.on.square")
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            // Bottom Twoyi Quick Dock
            if !dockApps.isEmpty {
                HStack(spacing: 16) {
                    ForEach(dockApps) { dockApp in
                        Button {
                            onOpenApp(dockApp)
                        } label: {
                            VStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color(droidHex: dockApp.accentHex))
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Image(systemName: iconSymbol(for: dockApp))
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundColor(.white)
                                    )
                                Text(dockApp.displayName)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(Color(white: 0.78))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.white.opacity(0.05))
                .overlay(Divider().background(Color.white.opacity(0.08)), alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.09, blue: 0.16),
                    Color(red: 0.04, green: 0.05, blue: 0.09)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func iconSymbol(for app: AndroidAppEntry) -> String {
        switch app.windowKind {
        case .settings: return "gearshape.fill"
        case .fileManager: return "folder.fill"
        case .propEditor: return "slider.horizontal.below.rectangle"
        case .recovery: return "bolt.shield.fill"
        case .apkInstaller: return "shippingbox.fill"
        case .terminal: return "terminal.fill"
        case .launcherInfo: return "square.grid.2x2.fill"
        case .genericApk: return "app.fill"
        }
    }
}

extension Color {
    init(droidHex: String) {
        let cleaned = droidHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
