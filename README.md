# DroidPod — Twoyi-Style iOS Android Container (X-Loader IPA)

DroidPod is an XcodeGen-powered iOS container project compiled automatically into an unsigned `.ipa` via GitHub Actions, designed for direct sideloading via **X-Loader** with zero manual `.ipa` extraction.

## Features
- **First-Launch Files Picker**: Sideload `DroidPod-unsigned.ipa` as-is, tap **Select `system.erofs` from Files**, and DroidPod verifies the `0xE0F5E1E2` EROFS superblock, scans `/system` for the real Launcher and APKs, stages the image, and boots straight into the Twoyi-style desktop.
- **Edge-to-Edge Twoyi Android GUI**: Responsive full-screen desktop with search, dock, All Apps drawer, `Back / Home / Recents` navigation bar, and interactive GUI apps (Settings, Root File Manager, `build.prop` Prop Editor, Root Shell, Recovery Flasher, and APK Installer).
- **Recovery Flashable ZIP Engine (`libz`)**: Flash GApps, Magisk modules (`module.prop`), and `META-INF/com/google/android/updater-script` packages directly into the OverlayFS `upper` layer with one-tap module removal.
- **APK Installer & Root File Manager**: Sideload `.apk` files from iOS Files into `/data/app` and browse or edit the merged EROFS + OverlayFS filesystem live.
- **iOS Home Screen App Shortcuts**: Embedded loopback `.mobileconfig` generator (`127.0.0.1:49201`) creating WebClip Home Screen icons that deep-link via `droidpod://launch?pkg=<package>`.

## Building the `.ipa` on GitHub
1. Push this repository to your GitHub account.
2. Open the **Actions** tab and run **Build DroidPod Unsigned IPA** (runs automatically on every push to `main`).
3. Download the **`DroidPod-unsigned-ipa`** artifact and sideload `DroidPod-unsigned.ipa` with X-Loader.
4. Launch DroidPod on your iPhone and pick your `system.erofs` file from the iOS Files app.
