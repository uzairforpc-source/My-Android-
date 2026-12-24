# DroidPod — iOS Android Container (X-Loader IPA)

DroidPod is an XcodeGen-powered iOS container project compiled automatically into an unsigned `.ipa` via GitHub Actions, designed for direct sideloading via **X-Loader** with zero manual `.ipa` extraction.

## Features
- **First-Launch Files Picker**: Sideload `DroidPod-unsigned.ipa` as-is, open the app, tap **Select `system.erofs` from Files**, and DroidPod verifies the `0xE0F5E1E2` EROFS superblock, stages the image into `Application Support/DroidPod/AndroidRoot/system.erofs`, and provisions OverlayFS automatically.
- **Full System Modifications (OverlayFS)**: Instant **Unmount `/system`**, **Remount R/W**, **Remount R/O**, whiteout deletions (`.wh.*`), and one-tap overlay reset without mutating your base `system.erofs`.
- **iOS Home Screen App Shortcuts**: Embedded loopback `.mobileconfig` generator (`127.0.0.1:49201`) creating WebClip Home Screen icons that deep-link via `droidpod://launch?pkg=<package>`.

## Building the `.ipa` on GitHub
1. Push this repository to your GitHub account.
2. Open the **Actions** tab and run **Build DroidPod Unsigned IPA** (runs automatically on every push to `main`).
3. Download the **`DroidPod-unsigned-ipa`** artifact and sideload `DroidPod-unsigned.ipa` with X-Loader.
4. Launch DroidPod on your iPhone and pick your `system.erofs` file from the iOS Files app.
