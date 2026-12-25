export interface RomDownloadItem {
  id: string;
  title: string;
  subtitle: string;
  sizeLabel: string;
  actionLabel: string;
  url: string;
  needsUnzipNote?: boolean;
  kind: 'system' | 'launcher' | 'vendor';
}

export const VERIFIED_ROM_DOWNLOADS: RomDownloadItem[] = [
  {
    id: 'trebledroid-aosp',
    title: 'TrebleDroid AOSP (ARM64)',
    subtitle: 'Clean system image with no Google bloat. Best starter ROM.',
    sizeLabel: '718 MB · .img.xz',
    actionLabel: 'Download ROM',
    url: 'https://github.com/TrebleDroid/treble_experimentations/releases/download/ci-20250415/system-td-arm64-ab-vanilla.img.xz',
    needsUnzipNote: true,
    kind: 'system',
  },
  {
    id: 'ponces-aosp16',
    title: 'Ponces AOSP 16 (ARM64)',
    subtitle: 'Latest Android 16 Vanilla system image.',
    sizeLabel: '841 MB · .img.xz',
    actionLabel: 'Download ROM',
    url: 'https://github.com/ponces/treble_aosp/releases/download/v2025.06.25/aosp-arm64-ab-vanilla-16.0-20250625.img.xz',
    needsUnzipNote: true,
    kind: 'system',
  },
  {
    id: 'lawnchair-apk',
    title: 'Lawnchair Launcher APK',
    subtitle: 'Fast, clean home screen launcher for the Launcher App slot.',
    sizeLabel: '4 MB · .apk',
    actionLabel: 'Download APK',
    url: 'https://github.com/LawnchairLauncher/lawnchair/releases/download/1.2.0.1884/Lawnchair-1.2.0.1884.apk',
    needsUnzipNote: false,
    kind: 'launcher',
  },
  {
    id: 'andyyan-lineage21',
    title: 'AndyYan LineageOS 21',
    subtitle: 'Choose the arm64_bvN Vanilla file inside the folder.',
    sizeLabel: 'SourceForge folder',
    actionLabel: 'Open Folder',
    url: 'https://sourceforge.net/projects/andyyan-gsi/files/lineage-21-td/',
    needsUnzipNote: true,
    kind: 'system',
  },
  {
    id: 'waydroid-system',
    title: 'Waydroid LineageOS System',
    subtitle: 'Official ARM64 container system image.',
    sizeLabel: 'SourceForge folder',
    actionLabel: 'Open Folder',
    url: 'https://sourceforge.net/projects/waydroid/files/images/system/lineage/waydroid_arm64/',
    needsUnzipNote: false,
    kind: 'system',
  },
  {
    id: 'waydroid-vendor',
    title: 'Waydroid ARM64 Vendor',
    subtitle: 'Optional matching vendor.img files for Waydroid.',
    sizeLabel: 'SourceForge folder',
    actionLabel: 'Open Folder',
    url: 'https://sourceforge.net/projects/waydroid/files/images/vendor/',
    needsUnzipNote: false,
    kind: 'vendor',
  },
];
