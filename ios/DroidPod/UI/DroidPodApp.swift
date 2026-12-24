import SwiftUI

@main
struct DroidPodApp: App {
    @StateObject private var overlayFS: OverlayFSManager
    @StateObject private var vmHost: AndroidVMHost

    init() {
        let fs = OverlayFSManager()
        _overlayFS = StateObject(wrappedValue: fs)
        _vmHost = StateObject(wrappedValue: AndroidVMHost(overlayFS: fs))
        WebClipServer.shared.startIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if vmHost.lifecycle == .awaitingImage || vmHost.lifecycle == .importing {
                    OnboardingView(vmHost: vmHost)
                } else {
                    ContainerDashboardView(vmHost: vmHost, overlayFS: overlayFS)
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                vmHost.handleDeepLink(url)
            }
        }
    }
}
