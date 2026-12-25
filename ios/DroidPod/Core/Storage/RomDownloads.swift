import Foundation

struct VerifiedRomDownload: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let sizeLabel: String
    let actionLabel: String
    let url: URL
    let needsUnzipNote: Bool
}

enum RomDownloads {
    static let all: [VerifiedRomDownload] = [
        VerifiedRomDownload(
            id: "trebledroid-aosp",
            title: "TrebleDroid AOSP (ARM64)",
            subtitle: "Clean system image · No Google bloat · Best starter ROM",
            sizeLabel: "718 MB · .img.xz",
            actionLabel: "Download ROM",
            url: URL(string: "https://github.com/TrebleDroid/treble_experimentations/releases/download/ci-20250415/system-td-arm64-ab-vanilla.img.xz")!,
            needsUnzipNote: true
        ),
        VerifiedRomDownload(
            id: "ponces-aosp16",
            title: "Ponces AOSP 16 (ARM64)",
            subtitle: "Latest Android 16 Vanilla system image",
            sizeLabel: "841 MB · .img.xz",
            actionLabel: "Download ROM",
            url: URL(string: "https://github.com/ponces/treble_aosp/releases/download/v2025.06.25/aosp-arm64-ab-vanilla-16.0-20250625.img.xz")!,
            needsUnzipNote: true
        ),
        VerifiedRomDownload(
            id: "lawnchair-apk",
            title: "Lawnchair Launcher APK",
            subtitle: "Clean, fast home screen launcher ready for the Launcher slot",
            sizeLabel: "4 MB · .apk",
            actionLabel: "Download APK",
            url: URL(string: "https://github.com/LawnchairLauncher/lawnchair/releases/download/1.2.0.1884/Lawnchair-1.2.0.1884.apk")!,
            needsUnzipNote: false
        ),
        VerifiedRomDownload(
            id: "andyyan-lineage21",
            title: "AndyYan LineageOS 21",
            subtitle: "Pick the arm64_bvN file inside the folder",
            sizeLabel: "SourceForge folder",
            actionLabel: "Open Folder",
            url: URL(string: "https://sourceforge.net/projects/andyyan-gsi/files/lineage-21-td/")!,
            needsUnzipNote: true
        ),
        VerifiedRomDownload(
            id: "waydroid-system",
            title: "Waydroid LineageOS System",
            subtitle: "Official ARM64 container system image",
            sizeLabel: "SourceForge folder",
            actionLabel: "Open Folder",
            url: URL(string: "https://sourceforge.net/projects/waydroid/files/images/system/lineage/waydroid_arm64/")!,
            needsUnzipNote: false
        ),
        VerifiedRomDownload(
            id: "waydroid-vendor",
            title: "Waydroid ARM64 Vendor",
            subtitle: "Matching optional vendor.img files for Waydroid",
            sizeLabel: "SourceForge folder",
            actionLabel: "Open Folder",
            url: URL(string: "https://sourceforge.net/projects/waydroid/files/images/vendor/")!,
            needsUnzipNote: false
        )
    ]
}
