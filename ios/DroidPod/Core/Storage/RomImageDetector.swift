import Foundation

enum RomFileFormat: String, Codable {
    case erofs = "EROFS Image"
    case sparseImg = "Android Sparse Image"
    case ext4Img = "Android System Image"
    case bootImg = "Android Boot Image"
    case romZip = "ROM Bundle (.zip)"
    case apk = "Android App (.apk)"
    case compressedXz = "Compressed (.xz)"
    case unknown = "Unknown File"
}

enum RomSlotKind: String, Identifiable {
    case system
    case vendor
    case boot
    case launcherApk
    case singleBundle

    var id: String { rawValue }
}

struct RomSlotSelection: Identifiable {
    let id: RomSlotKind
    let fileName: String
    let format: RomFileFormat
    let fileSizeBytes: Int64
    let storedURL: URL
    let summary: String
    let launcherHint: String?
    let erofsMeta: ErofsMetadata?
}

struct RomDetectionResult {
    let valid: Bool
    let format: RomFileFormat
    let fileSizeBytes: Int64
    let friendlySummary: String
    let errorMessage: String?
    let launcherHint: String?
    let erofsMeta: ErofsMetadata?
    let zipFoundParts: [String]
}

enum RomImageDetector {
    static func inspect(url: URL, expectedSlot: RomSlotKind) -> RomDetectionResult {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let sizeBytes = (attrs?[.size] as? Int64) ?? 0
        let ext = url.pathExtension.lowercased()
        let lowerName = url.lastPathComponent.lowercased()

        // Helpful message when a user picks a still-compressed .img.xz download
        if ext == "xz" || lowerName.hasSuffix(".img.xz") || lowerName.hasSuffix(".erofs.xz") {
            return RomDetectionResult(
                valid: false,
                format: .compressedXz,
                fileSizeBytes: sizeBytes,
                friendlySummary: "",
                errorMessage: "This file is still compressed (.xz). Unzip it once in your Files app or unzip tool, then pick the .img file inside.",
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        // Check Launcher APK slot
        if expectedSlot == .launcherApk {
            guard ext == "apk" else {
                return RomDetectionResult(
                    valid: false,
                    format: .unknown,
                    fileSizeBytes: sizeBytes,
                    friendlySummary: "",
                    errorMessage: "Please choose an Android launcher file ending in .apk.",
                    launcherHint: nil,
                    erofsMeta: nil,
                    zipFoundParts: []
                )
            }
            var entries = [zip_entry_info_t](repeating: zip_entry_info_t(), count: 128)
            let count = zip_list_entries(url.path, &entries, 128)
            guard count > 0 else {
                return RomDetectionResult(
                    valid: false,
                    format: .unknown,
                    fileSizeBytes: sizeBytes,
                    friendlySummary: "",
                    errorMessage: "This .apk file looks incomplete or damaged. Try downloading it again.",
                    launcherHint: nil,
                    erofsMeta: nil,
                    zipFoundParts: []
                )
            }
            let title = prettifyTitle(url.deletingPathExtension().lastPathComponent)
            return RomDetectionResult(
                valid: true,
                format: .apk,
                fileSizeBytes: sizeBytes,
                friendlySummary: "\(title) · Ready",
                errorMessage: nil,
                launcherHint: title,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        // Read first 2048 bytes to identify image format automatically
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return RomDetectionResult(
                valid: false,
                format: .unknown,
                fileSizeBytes: sizeBytes,
                friendlySummary: "",
                errorMessage: "Could not read this file. Make sure it is downloaded locally on your iPhone.",
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }
        let header = (try? handle.read(upToCount: 2048)) ?? Data()
        try? handle.close()
        let bytes = [UInt8](header)

        // 1. EROFS superblock magic (0xE0F5E1E2 little-endian at offset 1024)
        if bytes.count >= 1028 &&
            bytes[1024] == 0xE2 && bytes[1025] == 0xE1 &&
            bytes[1026] == 0xF5 && bytes[1027] == 0xE0 {
            var info = erofs_super_info_t()
            var meta: ErofsMetadata?
            if erofs_parse_superblock(url.path, &info), info.valid {
                let volume = withUnsafeBytes(of: &info.volume_name) { raw -> String in
                    let sub = raw.prefix { $0 != 0 }
                    let s = String(bytes: sub, encoding: .utf8) ?? ""
                    return s.isEmpty ? "Android System" : s
                }
                let uuid = withUnsafeBytes(of: &info.uuid_hex) { raw -> String in
                    String(bytes: raw.prefix { $0 != 0 }, encoding: .utf8) ?? ""
                }
                meta = ErofsMetadata(
                    volumeName: volume,
                    blockSize: info.block_size,
                    totalBlocks: info.blocks,
                    totalInodes: info.inodes,
                    uuid: uuid,
                    fileSizeBytes: sizeBytes
                )
            }
            return RomDetectionResult(
                valid: true,
                format: .erofs,
                fileSizeBytes: sizeBytes,
                friendlySummary: "EROFS ROM · \(formatSize(sizeBytes))",
                errorMessage: nil,
                launcherHint: nil,
                erofsMeta: meta,
                zipFoundParts: []
            )
        }

        // 2. Android Sparse Image (0xED26FF3A little-endian at offset 0)
        if bytes.count >= 4 &&
            bytes[0] == 0x3A && bytes[1] == 0xFF &&
            bytes[2] == 0x26 && bytes[3] == 0xED {
            return RomDetectionResult(
                valid: true,
                format: .sparseImg,
                fileSizeBytes: sizeBytes,
                friendlySummary: "Android Sparse Image · \(formatSize(sizeBytes))",
                errorMessage: nil,
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        // 3. Android Boot Image ("ANDROID!" ASCII at offset 0)
        if bytes.count >= 8 &&
            bytes[0] == 0x41 && bytes[1] == 0x4E && bytes[2] == 0x44 && bytes[3] == 0x52 &&
            bytes[4] == 0x4F && bytes[5] == 0x49 && bytes[6] == 0x44 && bytes[7] == 0x21 {
            return RomDetectionResult(
                valid: true,
                format: .bootImg,
                fileSizeBytes: sizeBytes,
                friendlySummary: "Boot Image · \(formatSize(sizeBytes))",
                errorMessage: nil,
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        // 4. Raw EXT4 image (0xEF53 little-endian at offset 1024 + 0x38 = 1080)
        if bytes.count >= 1082 && bytes[1080] == 0x53 && bytes[1081] == 0xEF {
            return RomDetectionResult(
                valid: true,
                format: .ext4Img,
                fileSizeBytes: sizeBytes,
                friendlySummary: "Android Image (.img) · \(formatSize(sizeBytes))",
                errorMessage: nil,
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        // 5. ZIP ROM bundle (PK\x03\x04)
        if (bytes.count >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) || ext == "zip" {
            var entries = [zip_entry_info_t](repeating: zip_entry_info_t(), count: 512)
            let count = zip_list_entries(url.path, &entries, 512)
            if count > 0 {
                var foundParts: [String] = []
                var launcherHint: String?
                for i in 0..<Int(count) {
                    var nameTuple = entries[i].name
                    let name = withUnsafeBytes(of: &nameTuple) { ptr in
                        String(bytes: ptr.prefix { $0 != 0 }, encoding: .utf8) ?? ""
                    }
                    let lower = name.lowercased()
                    if lower.hasSuffix("system.img") || lower.hasSuffix("system.erofs") ||
                       lower.hasSuffix("vendor.img") || lower.hasSuffix("boot.img") {
                        foundParts.append((name as NSString).lastPathComponent)
                    }
                    if launcherHint == nil && lower.hasSuffix(".apk") &&
                       (lower.contains("launcher") || lower.contains("lawnchair") || lower.contains("trebuchet")) {
                        launcherHint = prettifyTitle(((name as NSString).lastPathComponent as NSString).deletingPathExtension)
                    }
                }
                let summary = foundParts.isEmpty
                    ? "ROM ZIP · \(count) files · \(formatSize(sizeBytes))"
                    : "ZIP with \(foundParts.prefix(3).joined(separator: ", "))"
                return RomDetectionResult(
                    valid: true,
                    format: .romZip,
                    fileSizeBytes: sizeBytes,
                    friendlySummary: summary,
                    errorMessage: nil,
                    launcherHint: launcherHint,
                    erofsMeta: nil,
                    zipFoundParts: foundParts
                )
            }
        }

        // 6. Accept generic .img files >= 1 MB for vendor/boot/system compatibility
        if ext == "img" && sizeBytes >= 1_048_576 {
            return RomDetectionResult(
                valid: true,
                format: expectedSlot == .boot ? .bootImg : .ext4Img,
                fileSizeBytes: sizeBytes,
                friendlySummary: "Image file (.img) · \(formatSize(sizeBytes))",
                errorMessage: nil,
                launcherHint: nil,
                erofsMeta: nil,
                zipFoundParts: []
            )
        }

        return RomDetectionResult(
            valid: false,
            format: .unknown,
            fileSizeBytes: sizeBytes,
            friendlySummary: "",
            errorMessage: "This file isn't a recognized Android image. Choose a .img, .erofs, or .zip file.",
            launcherHint: nil,
            erofsMeta: nil,
            zipFoundParts: []
        )
    }

    static func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func prettifyTitle(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
