import Foundation
import Network
import UIKit

final class WebClipServer {
    static let shared = WebClipServer()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "dev.droidpod.webclip.server")
    private var latestPayloadData: Data = Data()
    private let portNumber: UInt16 = 49201

    private init() {}

    func startIfNeeded() {
        guard listener == nil else { return }
        do {
            let port = NWEndpoint.Port(rawValue: portNumber)!
            let listener = try NWListener(using: .tcp, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            print("WebClipServer failed to bind port \(portNumber): \(error)")
        }
    }

    func prepareShortcutProfile(appName: String, packageName: String, accentHex: String) -> URL? {
        startIfNeeded()
        let iconBase64 = renderIconBase64(title: appName, hex: accentHex)
        let clipUUID = UUID().uuidString
        let rootUUID = UUID().uuidString
        let launchURL = "droidpod://launch?pkg=\(packageName)"

        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>PayloadContent</key>
            <array>
                <dict>
                    <key>FullScreen</key>
                    <true/>
                    <key>Icon</key>
                    <data>\(iconBase64)</data>
                    <key>IgnoreManifestScope</key>
                    <true/>
                    <key>IsRemovable</key>
                    <true/>
                    <key>Label</key>
                    <string>\(xmlEscape(appName))</string>
                    <key>PayloadDescription</key>
                    <string>Launches \(xmlEscape(appName)) inside DroidPod</string>
                    <key>PayloadDisplayName</key>
                    <string>\(xmlEscape(appName)) Shortcut</string>
                    <key>PayloadIdentifier</key>
                    <string>dev.droidpod.webclip.\(xmlEscape(packageName))</string>
                    <key>PayloadType</key>
                    <string>com.apple.webClip.managed</string>
                    <key>PayloadUUID</key>
                    <string>\(clipUUID)</string>
                    <key>PayloadVersion</key>
                    <integer>1</integer>
                    <key>Precomposed</key>
                    <true/>
                    <key>URL</key>
                    <string>\(xmlEscape(launchURL))</string>
                </dict>
            </array>
            <key>PayloadDescription</key>
            <string>Installs an iOS Home Screen shortcut for \(xmlEscape(appName)) (\(xmlEscape(packageName)))</string>
            <key>PayloadDisplayName</key>
            <string>DroidPod · \(xmlEscape(appName))</string>
            <key>PayloadIdentifier</key>
            <string>dev.droidpod.profile.\(xmlEscape(packageName))</string>
            <key>PayloadOrganization</key>
            <string>DroidPod</string>
            <key>PayloadType</key>
            <string>Configuration</string>
            <key>PayloadUUID</key>
            <string>\(rootUUID)</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
        </dict>
        </plist>
        """

        latestPayloadData = Data(plist.utf8)
        return URL(string: "http://127.0.0.1:\(portNumber)/shortcut.mobileconfig")
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            let body = self.latestPayloadData
            let header = [
                "HTTP/1.1 200 OK",
                "Content-Type: application/x-apple-aspen-config",
                "Content-Disposition: attachment; filename=\"DroidPodShortcut.mobileconfig\"",
                "Content-Length: \(body.count)",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")

            var responseData = Data(header.utf8)
            responseData.append(body)

            connection.send(content: responseData, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    private func renderIconBase64(title: String, hex: String) -> String {
        let size = CGSize(width: 180, height: 180)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIColor(hex: hex).setFill()
            ctx.fill(rect)

            let letter = String(title.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 88, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let textSize = letter.size(withAttributes: attrs)
            let point = CGPoint(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2
            )
            letter.draw(at: point, withAttributes: attrs)
        }
        return (image.pngData() ?? Data()).base64EncodedString()
    }

    private func xmlEscape(_ input: String) -> String {
        input
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private extension UIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}
