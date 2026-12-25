export type StudioTab = 'pipeline' | 'launcher' | 'mount' | 'shortcuts' | 'source';

export interface BuildConfig {
  appName: string;
  bundleId: string;
  urlScheme: string;
  minIOSVersion: '15.0' | '16.0' | '17.0' | '18.0';
}

export interface ErofsSuperblock {
  valid: boolean;
  fileName: string;
  fileSizeBytes: number;
  magicHex: string;
  blockSize: number;
  totalBlocks: number;
  totalInodes: number;
  volumeName: string;
  uuid: string;
  featureCompatHex: string;
  featureIncompatHex: string;
  isSample: boolean;
}

export type MountMode = 'unmounted' | 'mounted_ro' | 'mounted_rw';

export interface OverlayDelta {
  id: string;
  path: string;
  action: 'MODIFIED' | 'ADDED' | 'WHITEOUT';
  sizeBytes: number;
  content?: string;
  updatedAt: string;
}

export interface BuildPropItem {
  key: string;
  value: string;
}

export interface FlashedZipRecord {
  id: string;
  moduleId: string;
  name: string;
  version: string;
  author: string;
  kind: 'KernelSU Module' | 'Magisk Module' | 'GApps / System Addon' | 'System Overlay ZIP';
  fileCount: number;
  extractedPaths: string[];
  hasPostFsData?: boolean;
  hasServiceScript?: boolean;
  enabled: boolean;
  flashedAt: string;
}

export interface OverlaySnapshotRecord {
  id: string;
  label: string;
  fileCount: number;
  createdAt: string;
}

export interface SharedFileEntry {
  id: string;
  name: string;
  kind: 'APK' | 'Recovery ZIP' | 'EROFS Image' | 'File';
  sizeBytes: number;
  addedAt: string;
  queuedForAot?: boolean;
}

export interface AndroidAppItem {
  id: string;
  displayName: string;
  packageName: string;
  apkPath: string;
  accentColor: string;
  systemApp: boolean;
  windowType?: 'settings' | 'files' | 'propedit' | 'recovery' | 'apk' | 'shell' | 'generic';
}

export interface RepoFileEntry {
  path: string;
  language: string;
  sizeBytes: number;
  content: string;
}
