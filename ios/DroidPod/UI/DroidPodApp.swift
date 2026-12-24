import SwiftUI

@main
struct DroidPodApp: App {
    @StateObject private var overlayFS: OverlayFSManager
    @StateObject private var recoveryFlasher: RecoveryZipFlasher
    @StateObject private var vmHost: AndroidVMHost

    init() {
        let fs = OverlayFSManager()
        let flasher = RecoveryZipFlasher()
        _overlayFS = StateObject(wrappedValue: fs)
        _recoveryFlasher = StateObject(wrappedValue: flasher)
        _vmHost = StateObject(wrappedValue: AndroidVMHost(overlayFS: fs, recoveryFlasher: flasher))
        WebClipServer.shared.startIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if vmHost.lifecycle == .awaitingImage || vmHost.lifecycle == .importing {
                    OnboardingView(vmHost: vmHost)
                } else {
                    ContainerDashboardView(
                        vmHost: vmHost,
                        overlayFS: overlayFS,
                        recoveryFlasher: recoveryFlasher
                    )
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                vmHost.handleDeepLink(url)
            }
        }
    }
}
