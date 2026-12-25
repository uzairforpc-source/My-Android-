import { useRef, useState } from 'react';
import JSZip from 'jszip';
import {
  AlertTriangle,
  Archive,
  CheckCircle2,
  ChevronLeft,
  Circle,
  ExternalLink,
  FolderOpen,
  MoreHorizontal,
  Play,
  Plus,
  Search,
  ShieldAlert,
  Square,
  Trash2,
  Zap,
} from 'lucide-react';
import type {
  AndroidAppItem,
  BuildPropItem,
  FlashedZipRecord,
  MountMode,
  OverlayDelta,
  OverlaySnapshotRecord,
  SharedFileEntry,
} from '../types';
import { VERIFIED_ROM_DOWNLOADS } from '../data/romDownloads';

interface RecoveryAndTwoyiViewProps {
  apps: AndroidAppItem[];
  onAddApp: (app: AndroidAppItem) => void;
  mountMode: MountMode;
  onSetMountMode: (mode: MountMode) => void;
  deltas: OverlayDelta[];
  onSetDeltas: (deltas: OverlayDelta[]) => void;
  buildProps: BuildPropItem[];
  onSetBuildProps: (props: BuildPropItem[]) => void;
  flashedZips: FlashedZipRecord[];
  onAddFlashedZip: (record: FlashedZipRecord) => void;
  onToggleFlashedZip: (id: string) => void;
  onRemoveFlashedZip: (id: string) => void;
  snapshots: OverlaySnapshotRecord[];
  onCreateSnapshot: (label: string) => void;
  onRestoreSnapshot: (id: string) => void;
  onDeleteSnapshot: (id: string) => void;
  sharedFiles: SharedFileEntry[];
  onAddSharedFile: (item: SharedFileEntry) => void;
  onQueueSharedAot: (id: string) => void;
  onRemoveSharedFile: (id: string) => void;
}

type ManagerTab = 'downloads' | 'flash' | 'modules' | 'snapshots' | 'shared' | 'props';
type PhoneScreen = 'setup' | 'launcher' | 'recovery';
type SetupSlotId = 'system' | 'vendor' | 'boot' | 'launcher';

interface SlotState {
  name: string;
  summary: string;
  sizeBytes: number;
}

async function detectBrowserRomFile(
  file: File,
  slot: SetupSlotId
): Promise<{ valid: boolean; summary: string; error?: string; launcherHint?: string }> {
  const lower = file.name.toLowerCase();
  if (lower.endsWith('.xz') || lower.endsWith('.img.xz')) {
    return {
      valid: false,
      summary: '',
      error: 'This file is compressed (.xz). Unzip it once first, then pick the .img file inside.',
    };
  }
  const sizeLabel =
    file.size >= 1024 * 1024
      ? `${(file.size / (1024 * 1024)).toFixed(1)} MB`
      : `${Math.max(1, Math.round(file.size / 1024))} KB`;

  if (slot === 'launcher') {
    if (!lower.endsWith('.apk')) {
      return { valid: false, summary: '', error: 'Please pick a launcher file ending in .apk.' };
    }
    const label = file.name.replace(/\.apk$/i, '').replace(/[_-]+/g, ' ');
    return { valid: true, summary: `${label} · ${sizeLabel}`, launcherHint: label };
  }

  const slice = await file.slice(0, 2048).arrayBuffer();
  const bytes = new Uint8Array(slice);

  if (
    bytes.length >= 1028 &&
    bytes[1024] === 0xe2 &&
    bytes[1025] === 0xe1 &&
    bytes[1026] === 0xf5 &&
    bytes[1027] === 0xe0
  ) {
    return { valid: true, summary: `EROFS ROM · ${sizeLabel}` };
  }
  if (bytes.length >= 4 && bytes[0] === 0x3a && bytes[1] === 0xff && bytes[2] === 0x26 && bytes[3] === 0xed) {
    return { valid: true, summary: `Android Sparse Image · ${sizeLabel}` };
  }
  if (
    bytes.length >= 8 &&
    bytes[0] === 0x41 &&
    bytes[1] === 0x4e &&
    bytes[2] === 0x44 &&
    bytes[3] === 0x52 &&
    bytes[4] === 0x4f &&
    bytes[5] === 0x49 &&
    bytes[6] === 0x44 &&
    bytes[7] === 0x21
  ) {
    return { valid: true, summary: `Boot Image · ${sizeLabel}` };
  }
  if (bytes.length >= 1082 && bytes[1080] === 0x53 && bytes[1081] === 0xef) {
    return { valid: true, summary: `Android System Image · ${sizeLabel}` };
  }
  if (lower.endsWith('.zip') || (bytes.length >= 2 && bytes[0] === 0x50 && bytes[1] === 0x4b)) {
    return { valid: true, summary: `ROM Bundle (.zip) · ${sizeLabel}` };
  }
  if (lower.endsWith('.img') || lower.endsWith('.erofs')) {
    return { valid: true, summary: `Image file · ${sizeLabel}` };
  }
  return {
    valid: false,
    summary: '',
    error: "That file isn't a recognized Android image. Choose a .img, .erofs, or .zip file.",
  };
}

export function RecoveryAndTwoyiView({
  apps,
  onAddApp,
  mountMode,
  onSetMountMode,
  deltas,
  onSetDeltas,
  buildProps,
  onSetBuildProps,
  flashedZips,
  onAddFlashedZip,
  onToggleFlashedZip,
  onRemoveFlashedZip,
  snapshots,
  onCreateSnapshot,
  onRestoreSnapshot,
  onDeleteSnapshot,
  sharedFiles,
  onAddSharedFile,
  onQueueSharedAot,
  onRemoveSharedFile,
}: RecoveryAndTwoyiViewProps) {
  const zipInputRef = useRef<HTMLInputElement | null>(null);
  const apkInputRef = useRef<HTMLInputElement | null>(null);
  const sharedInputRef = useRef<HTMLInputElement | null>(null);
  const slotInputRef = useRef<HTMLInputElement | null>(null);

  const [refreshHz, setRefreshHz] = useState<60 | 120>(120);
  const [phoneScreen, setPhoneScreen] = useState<PhoneScreen>('setup');
  const [setupMode, setSetupMode] = useState<'guided' | 'single'>('guided');
  const [pendingSlot, setPendingSlot] = useState<SetupSlotId>('system');
  const [slots, setSlots] = useState<Partial<Record<SetupSlotId, SlotState>>>({});
  const [slotError, setSlotError] = useState<string | null>(null);
  const [launcherName, setLauncherName] = useState('Home Launcher');
  const [quickMenuOpen, setQuickMenuOpen] = useState(false);
  const [showAdvancedInMenu, setShowAdvancedInMenu] = useState(false);
  const [hideNavBar, setHideNavBar] = useState(false);

  const [activeApp, setActiveApp] = useState<AndroidAppItem | null>(null);
  const [showRecents, setShowRecents] = useState(false);
  const [recentApps, setRecentApps] = useState<AndroidAppItem[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [managerTab, setManagerTab] = useState<ManagerTab>('downloads');
  const [snapshotLabel, setSnapshotLabel] = useState('');
  const [flashLogs, setFlashLogs] = useState<string[]>([
    'DroidPod Advanced Recovery',
    'Pick any GApps, KernelSU, Magisk module, or overlay .zip to inspect it.',
  ]);
  const [shellInput, setShellInput] = useState('');
  const [shellLogs, setShellLogs] = useState<string[]>([
    'DroidPod Root Shell',
    'Try: id, mount, getprop, pm list packages, ls /system',
  ]);
  const [newPropKey, setNewPropKey] = useState('');
  const [newPropVal, setNewPropVal] = useState('');

  const handlePickSlot = async (file: File | undefined) => {
    if (!file) return;
    setSlotError(null);
    const result = await detectBrowserRomFile(file, pendingSlot);
    if (!result.valid) {
      setSlotError(result.error ?? 'Could not read that file.');
      return;
    }
    setSlots((prev) => ({
      ...prev,
      [pendingSlot]: { name: file.name, summary: result.summary, sizeBytes: file.size },
    }));
    if (result.launcherHint) {
      setLauncherName(result.launcherHint);
    }
  };

  const openAndroidApp = (app: AndroidAppItem) => {
    if (app.windowType === 'recovery') {
      setPhoneScreen('recovery');
      setActiveApp(null);
      return;
    }
    setPhoneScreen('launcher');
    setActiveApp(app);
    setShowRecents(false);
    setRecentApps((prev) => [app, ...prev.filter((a) => a.id !== app.id)]);
  };

  const handleFlashZipFile = async (file: File | undefined) => {
    if (!file) return;
    const logs = [`Opening package: ${file.name}`];
    try {
      const zip = await JSZip.loadAsync(file);
      const entryNames = Object.keys(zip.files).filter((k) => !zip.files[k].dir);
      logs.push(`- Found ${entryNames.length} entries`);
      if (mountMode !== 'mounted_rw') onSetMountMode('mounted_rw');

      let kind: FlashedZipRecord['kind'] = 'System Overlay ZIP';
      let displayName = file.name.replace(/\.zip$/i, '');
      let moduleId = displayName.toLowerCase().replace(/[^a-z0-9_]/g, '_');
      let version = '1.0';
      let author = 'Community';

      if (zip.files['module.prop']) {
        const propText = await zip.files['module.prop'].async('string');
        const idMatch = propText.match(/^id=(.+)$/m);
        const nameMatch = propText.match(/^name=(.+)$/m);
        const verMatch = propText.match(/^version=(.+)$/m);
        const authMatch = propText.match(/^author=(.+)$/m);
        if (idMatch) moduleId = idMatch[1].trim();
        if (nameMatch) displayName = nameMatch[1].trim();
        if (verMatch) version = verMatch[1].trim();
        if (authMatch) author = authMatch[1].trim();
        const combined = (propText + file.name).toLowerCase();
        kind = combined.includes('kernelsu') || combined.includes('ksu') ? 'KernelSU Module' : 'Magisk Module';
      } else if (
        entryNames.some(
          (n) =>
            n.toLowerCase().includes('gapps') ||
            n.startsWith('Core/') ||
            n.startsWith('GApps/') ||
            n.startsWith('product/') ||
            n.startsWith('system_ext/')
        )
      ) {
        kind = 'GApps / System Addon';
      }

      const extracted: string[] = [];
      const newDeltas: OverlayDelta[] = [...deltas];
      const now = new Date().toLocaleTimeString();

      for (const name of entryNames) {
        if (name.startsWith('META-INF/') || name === 'module.prop' || name === 'customize.sh') continue;
        let targetPath: string | null = null;
        if (
          name.startsWith('system/') ||
          name.startsWith('product/') ||
          name.startsWith('system_ext/') ||
          name.startsWith('vendor/')
        ) {
          targetPath = `/${name}`;
        } else if (name.includes('/system/')) {
          targetPath = `/system/${name.split('/system/')[1]}`;
        }
        if (!targetPath) continue;
        extracted.push(targetPath);
        const rawBytes = await zip.files[name].async('uint8array');
        newDeltas.push({
          id: `${targetPath}-${Date.now()}-${Math.random()}`,
          path: targetPath,
          action: 'ADDED',
          sizeBytes: rawBytes.byteLength,
          updatedAt: now,
        });
      }

      onSetDeltas(newDeltas);
      onAddFlashedZip({
        id: `mod-${Date.now()}`,
        moduleId,
        name: displayName,
        version,
        author,
        kind,
        fileCount: extracted.length,
        extractedPaths: extracted,
        hasPostFsData: Boolean(zip.files['post-fs-data.sh']),
        hasServiceScript: Boolean(zip.files['service.sh']),
        enabled: true,
        flashedAt: now,
      });
      logs.push(`- Finished! ${extracted.length} files added.`);
      setManagerTab('modules');
    } catch (err) {
      logs.push(`! Error: ${err instanceof Error ? err.message : 'Invalid ZIP'}`);
    }
    setFlashLogs(logs);
  };

  const handleInstallApkFile = (file: File | undefined) => {
    if (!file) return;
    const baseName = file.name.replace(/\.apk$/i, '');
    const pkg = `app.user.${baseName.toLowerCase().replace(/[^a-z0-9]/g, '') || 'custom'}`;
    onAddApp({
      id: `${pkg}-${Date.now()}`,
      displayName: baseName,
      packageName: pkg,
      apkPath: `/data/app/${pkg}/base.apk`,
      accentColor: '#3B82F6',
      systemApp: false,
      windowType: 'generic',
    });
    onAddSharedFile({
      id: `shared-${Date.now()}`,
      name: file.name,
      kind: 'APK',
      sizeBytes: file.size,
      addedAt: new Date().toLocaleTimeString(),
    });
  };

  const handleSharedDrop = (file: File | undefined) => {
    if (!file) return;
    const ext = file.name.split('.').pop()?.toLowerCase() ?? '';
    const kind: SharedFileEntry['kind'] =
      ext === 'apk' ? 'APK' : ext === 'zip' ? 'Recovery ZIP' : ext === 'erofs' || ext === 'img' ? 'EROFS Image' : 'File';
    onAddSharedFile({
      id: `shared-${Date.now()}`,
      name: file.name,
      kind,
      sizeBytes: file.size,
      addedAt: new Date().toLocaleTimeString(),
    });
  };

  const filteredApps = apps.filter(
    (a) =>
      a.displayName.toLowerCase().includes(searchQuery.toLowerCase()) ||
      a.packageName.toLowerCase().includes(searchQuery.toLowerCase())
  );

  const runShell = (e: React.FormEvent) => {
    e.preventDefault();
    const cmd = shellInput.trim();
    if (!cmd) return;
    setShellInput('');
    const out = [`# ${cmd}`];
    if (cmd === 'id') out.push('uid=0(root) gid=0(root) context=u:r:su:s0');
    else if (cmd === 'mount') out.push(`system on /system (${mountMode})`);
    else if (cmd === 'getprop') buildProps.forEach((p) => out.push(`[${p.key}]: [${p.value}]`));
    else if (cmd === 'pm list packages') apps.forEach((a) => out.push(`package:${a.packageName}`));
    else if (cmd.startsWith('ls')) out.push('app/  bin/  build.prop  etc/  mnt/shared/  priv-app/');
    else out.push(`sh: ${cmd}: executed`);
    setShellLogs((prev) => [...prev, ...out]);
  };

  const renderSlotRow = (step: string, title: string, tag: string, hint: string, slotId: SetupSlotId) => {
    const selected = slots[slotId];
    return (
      <div
        className={`p-3 rounded-xl border ${
          selected
            ? 'bg-slate-800/70 border-emerald-500/40'
            : 'bg-[#141B29] border-white/10'
        }`}
      >
        <div className="flex items-center gap-2.5">
          <div
            className={`w-6 h-6 rounded-full flex items-center justify-center text-[11px] font-bold shrink-0 ${
              selected ? 'bg-emerald-600 text-white' : 'bg-white/10 text-slate-300'
            }`}
          >
            {selected ? <CheckCircle2 className="w-3.5 h-3.5" /> : step}
          </div>
          <div className="min-w-0 flex-1">
            <p className="text-xs font-semibold text-white">
              {title}{' '}
              <span className="text-[10px] font-normal text-slate-400">· {tag}</span>
            </p>
            <p className={`text-[10px] truncate ${selected ? 'text-emerald-300' : 'text-slate-400'}`}>
              {selected ? `${selected.name} · ${selected.summary}` : hint}
            </p>
          </div>
          <button
            type="button"
            onClick={() => {
              setPendingSlot(slotId);
              slotInputRef.current?.click();
            }}
            className={`px-2.5 py-1.5 text-[11px] font-medium rounded-lg shrink-0 ${
              selected
                ? 'bg-white/10 text-white hover:bg-white/20'
                : 'bg-blue-600/25 text-blue-300 hover:bg-blue-600/35'
            }`}
          >
            {selected ? 'Change' : 'Choose'}
          </button>
        </div>
      </div>
    );
  };

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      <input
        ref={slotInputRef}
        type="file"
        className="hidden"
        onChange={(e) => handlePickSlot(e.target.files?.[0])}
      />
      <input
        ref={zipInputRef}
        type="file"
        accept=".zip,application/zip"
        className="hidden"
        onChange={(e) => handleFlashZipFile(e.target.files?.[0])}
      />
      <input
        ref={apkInputRef}
        type="file"
        accept=".apk"
        className="hidden"
        onChange={(e) => handleInstallApkFile(e.target.files?.[0])}
      />
      <input
        ref={sharedInputRef}
        type="file"
        className="hidden"
        onChange={(e) => handleSharedDrop(e.target.files?.[0])}
      />

      {/* Left: iPhone 13 Pro Max Live Preview */}
      <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-5 flex flex-col items-center space-y-4">
        <div className="w-full flex items-center justify-between gap-2">
          <div>
            <h2 className="text-base font-semibold text-slate-100">iPhone 13 Pro Max Preview</h2>
            <p className="text-xs text-slate-400">
              {refreshHz} Hz · {phoneScreen === 'setup' ? 'First-Time Setup' : phoneScreen === 'recovery' ? 'Advanced Tools' : 'Home Screen'}
            </p>
          </div>
          <div className="flex items-center gap-1 p-1 bg-[#0B0F17] rounded-lg border border-slate-800">
            <button
              type="button"
              onClick={() => setPhoneScreen('setup')}
              className={`px-2 py-1 text-[11px] rounded ${
                phoneScreen === 'setup' ? 'bg-blue-600 text-white' : 'text-slate-400'
              }`}
            >
              Setup
            </button>
            <button
              type="button"
              onClick={() => setPhoneScreen('launcher')}
              className={`px-2 py-1 text-[11px] rounded ${
                phoneScreen === 'launcher' ? 'bg-blue-600 text-white' : 'text-slate-400'
              }`}
            >
              Android
            </button>
          </div>
        </div>

        <div className="w-full max-w-[340px] h-[610px] rounded-[34px] border-4 border-slate-700 bg-[#0B0F17] flex flex-col overflow-hidden relative">
          {/* Top Notch hint for iPhone 13 Pro Max */}
          <div className="h-5 flex items-center justify-center shrink-0">
            <div className="w-24 h-3.5 rounded-b-xl bg-black" />
          </div>

          <div className="flex-1 overflow-y-auto px-3.5 pb-3 pt-1">
            {phoneScreen === 'setup' ? (
              <div className="flex flex-col h-full justify-between space-y-3">
                <div className="space-y-3">
                  <div>
                    <h3 className="text-xl font-bold text-white tracking-tight">DroidPod</h3>
                    <p className="text-[11px] text-slate-400 mt-0.5 leading-snug">
                      Pick your Android ROM files and launcher app, then tap Launch Android.
                    </p>
                  </div>

                  <div className="grid grid-cols-2 gap-1 p-1 rounded-lg bg-white/5 border border-white/10">
                    <button
                      type="button"
                      onClick={() => setSetupMode('guided')}
                      className={`py-1.5 text-[11px] font-medium rounded-md ${
                        setupMode === 'guided' ? 'bg-blue-600 text-white' : 'text-slate-300'
                      }`}
                    >
                      Guided ROM Parts
                    </button>
                    <button
                      type="button"
                      onClick={() => setSetupMode('single')}
                      className={`py-1.5 text-[11px] font-medium rounded-md ${
                        setupMode === 'single' ? 'bg-blue-600 text-white' : 'text-slate-300'
                      }`}
                    >
                      Single File
                    </button>
                  </div>

                  {setupMode === 'guided' ? (
                    <div className="space-y-2">
                      {renderSlotRow('1', 'System Image', 'Required', 'system.img or system.erofs', 'system')}
                      {renderSlotRow('2', 'Vendor Image', 'Optional', 'vendor.img', 'vendor')}
                      {renderSlotRow('3', 'Boot Image', 'Optional', 'boot.img', 'boot')}
                      {renderSlotRow('4', 'Launcher App', 'Optional', 'Lawnchair or launcher .apk', 'launcher')}
                    </div>
                  ) : (
                    <div className="space-y-2">
                      {renderSlotRow('1', 'ROM Bundle File', 'Required', 'One .erofs or .zip ROM file', 'system')}
                      {renderSlotRow('2', 'Launcher App', 'Optional', 'Launcher .apk (or auto-detect)', 'launcher')}
                    </div>
                  )}

                  {slotError && (
                    <div className="p-2.5 rounded-lg bg-amber-500/15 border border-amber-500/35 flex items-start gap-2">
                      <AlertTriangle className="w-3.5 h-3.5 text-amber-300 shrink-0 mt-0.5" />
                      <p className="text-[11px] text-amber-100 leading-snug">{slotError}</p>
                    </div>
                  )}

                  <button
                    type="button"
                    onClick={() => setManagerTab('downloads')}
                    className="w-full py-2 px-3 rounded-xl bg-[#141B29] border border-white/10 text-[11px] text-blue-300 font-medium text-left flex items-center justify-between"
                  >
                    <span>Need a free ROM or Launcher APK?</span>
                    <ExternalLink className="w-3.5 h-3.5" />
                  </button>
                </div>

                <button
                  type="button"
                  onClick={() => setPhoneScreen('launcher')}
                  className={`w-full py-3 rounded-xl text-xs font-semibold flex items-center justify-center gap-1.5 transition-colors ${
                    slots.system
                      ? 'bg-blue-600 hover:bg-blue-500 text-white'
                      : 'bg-blue-600/80 hover:bg-blue-500 text-white'
                  }`}
                >
                  <Play className="w-3.5 h-3.5 fill-current" />
                  {slots.system ? 'Launch Android' : 'Preview Home Screen'}
                </button>
              </div>
            ) : phoneScreen === 'recovery' ? (
              <div className="space-y-3 pt-1">
                <div className="pb-2 border-b border-slate-800 flex items-center justify-between">
                  <div>
                    <p className="text-xs font-semibold text-amber-300">Advanced Recovery</p>
                    <p className="text-[10px] text-slate-400">{flashedZips.length} modules saved</p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setPhoneScreen('launcher')}
                    className="px-2.5 py-1 text-[10px] font-medium bg-blue-600 text-white rounded-md"
                  >
                    Back to Home
                  </button>
                </div>
                <pre className="p-2.5 rounded-lg bg-black/70 font-mono text-[10px] text-slate-300 max-h-60 overflow-y-auto whitespace-pre-wrap">
                  {flashLogs.join('\n')}
                </pre>
                <button
                  type="button"
                  onClick={() => zipInputRef.current?.click()}
                  className="w-full py-2 text-[11px] font-medium bg-amber-500/20 text-amber-300 rounded-lg border border-amber-500/30"
                >
                  Install ZIP Add-on
                </button>
              </div>
            ) : showRecents ? (
              <div className="space-y-2.5 pt-1">
                <p className="text-xs font-semibold text-white">Recent Apps</p>
                {recentApps.length === 0 ? (
                  <p className="text-xs text-slate-400 py-10 text-center">No apps opened yet</p>
                ) : (
                  recentApps.map((r) => (
                    <button
                      key={r.id}
                      type="button"
                      onClick={() => openAndroidApp(r)}
                      className="w-full p-2.5 rounded-xl bg-slate-800/80 border border-slate-700 flex items-center justify-between text-left"
                    >
                      <span className="text-xs font-medium text-white">{r.displayName}</span>
                      <span className="text-[11px] text-blue-400">Open</span>
                    </button>
                  ))
                )}
              </div>
            ) : activeApp ? (
              <div className="space-y-3 pt-1">
                <div className="pb-2 border-b border-slate-800 flex items-center justify-between">
                  <p className="text-xs font-semibold text-white">{activeApp.displayName}</p>
                  <button
                    type="button"
                    onClick={() => setActiveApp(null)}
                    className="text-[11px] text-blue-400"
                  >
                    Home
                  </button>
                </div>
                {activeApp.windowType === 'shell' ? (
                  <div className="space-y-2">
                    <div className="p-2 rounded bg-black/70 font-mono text-[10px] text-emerald-300 space-y-1 max-h-72 overflow-y-auto">
                      {shellLogs.map((l, idx) => (
                        <div key={idx}>{l}</div>
                      ))}
                    </div>
                    <form onSubmit={runShell} className="flex gap-1.5">
                      <input
                        value={shellInput}
                        onChange={(e) => setShellInput(e.target.value)}
                        placeholder="getprop"
                        className="flex-1 px-2 py-1 text-[11px] font-mono bg-slate-900 border border-slate-700 rounded text-white"
                      />
                      <button type="submit" className="px-2.5 py-1 text-[11px] bg-blue-600 text-white rounded">
                        Run
                      </button>
                    </form>
                  </div>
                ) : (
                  <p className="text-xs text-slate-400 leading-relaxed">
                    App window ready in the {refreshHz} Hz preview shell. Open the floating{' '}
                    <span className="text-white font-medium">···</span> button to install APKs, change
                    smoothness, or switch ROM files.
                  </p>
                )}
              </div>
            ) : (
              <div className="space-y-3 pt-1">
                <div className="flex items-center justify-between text-[11px] text-slate-400">
                  <span>{launcherName}</span>
                  <span className="tabular-nums">{apps.length} apps</span>
                </div>

                <div className="relative">
                  <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-1/2 -translate-y-1/2" />
                  <input
                    type="text"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    placeholder="Search apps..."
                    className="w-full pl-8 pr-2.5 py-1.5 text-xs bg-white/10 rounded-xl text-white placeholder:text-slate-400 focus:outline-none"
                  />
                </div>

                <div className="grid grid-cols-4 gap-3 pt-2">
                  {filteredApps.map((app) => (
                    <button
                      key={app.id}
                      type="button"
                      onClick={() => openAndroidApp(app)}
                      className="flex flex-col items-center gap-1 group"
                    >
                      <div
                        className="w-11 h-11 rounded-2xl flex items-center justify-center text-sm font-bold text-white group-hover:scale-105 transition-transform"
                        style={{ backgroundColor: app.accentColor }}
                      >
                        {app.displayName.charAt(0).toUpperCase()}
                      </div>
                      <span className="text-[10px] text-slate-200 truncate w-full text-center">
                        {app.displayName}
                      </span>
                    </button>
                  ))}
                </div>
              </div>
            )}
          </div>

          {/* Floating Simple Menu Drawer Overlay */}
          {quickMenuOpen && phoneScreen !== 'setup' && (
            <div className="absolute inset-0 bg-black/60 backdrop-blur-xs flex items-end z-20">
              <div className="w-full bg-[#141B29] border-t border-white/15 rounded-t-3xl p-4 space-y-2.5">
                <div className="w-10 h-1 rounded-full bg-white/20 mx-auto mb-1" />
                <div className="flex items-center justify-between">
                  <p className="text-xs font-semibold text-white">Quick Menu</p>
                  <button
                    type="button"
                    onClick={() => setQuickMenuOpen(false)}
                    className="text-[11px] text-blue-400 font-medium"
                  >
                    Done
                  </button>
                </div>

                <button
                  type="button"
                  onClick={() => {
                    setQuickMenuOpen(false);
                    apkInputRef.current?.click();
                  }}
                  className="w-full py-2 px-3 rounded-xl bg-white/5 hover:bg-white/10 text-xs text-white text-left"
                >
                  Install an App (.apk)
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setQuickMenuOpen(false);
                    setManagerTab('shared');
                  }}
                  className="w-full py-2 px-3 rounded-xl bg-white/5 hover:bg-white/10 text-xs text-white text-left"
                >
                  Shared iPhone Files
                </button>

                <div className="grid grid-cols-2 gap-1 p-1 rounded-xl bg-black/40">
                  <button
                    type="button"
                    onClick={() => setRefreshHz(60)}
                    className={`py-1.5 text-[11px] rounded-lg ${refreshHz === 60 ? 'bg-blue-600 text-white' : 'text-slate-300'}`}
                  >
                    60 Hz
                  </button>
                  <button
                    type="button"
                    onClick={() => setRefreshHz(120)}
                    className={`py-1.5 text-[11px] rounded-lg ${refreshHz === 120 ? 'bg-blue-600 text-white' : 'text-slate-300'}`}
                  >
                    120 Hz Smooth
                  </button>
                </div>

                <button
                  type="button"
                  onClick={() => {
                    setQuickMenuOpen(false);
                    setHideNavBar((v) => !v);
                  }}
                  className="w-full py-2 px-3 rounded-xl bg-white/5 hover:bg-white/10 text-xs text-white text-left"
                >
                  {hideNavBar ? 'Show Bottom Buttons' : 'Hide Bottom Buttons'}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setQuickMenuOpen(false);
                    setPhoneScreen('setup');
                  }}
                  className="w-full py-2 px-3 rounded-xl bg-white/5 hover:bg-white/10 text-xs text-white text-left"
                >
                  Change ROM Files
                </button>

                <button
                  type="button"
                  onClick={() => setShowAdvancedInMenu((v) => !v)}
                  className="w-full py-1.5 text-[11px] text-slate-400 text-left flex items-center justify-between px-1"
                >
                  <span>Advanced Tools</span>
                  <span>{showAdvancedInMenu ? 'Hide' : 'Show'}</span>
                </button>
                {showAdvancedInMenu && (
                  <button
                    type="button"
                    onClick={() => {
                      setQuickMenuOpen(false);
                      setPhoneScreen('recovery');
                    }}
                    className="w-full py-2 px-3 rounded-xl bg-amber-500/15 border border-amber-500/30 text-xs text-amber-200 text-left"
                  >
                    Recovery &amp; Root Modules
                  </button>
                )}
              </div>
            </div>
          )}

          {/* Single Floating Menu Button */}
          {phoneScreen !== 'setup' && (
            <button
              type="button"
              onClick={() => {
                setShowAdvancedInMenu(false);
                setQuickMenuOpen(true);
              }}
              aria-label="Open quick menu"
              className="absolute right-3 bottom-14 w-10 h-10 rounded-full bg-black/75 border border-white/25 flex items-center justify-center text-white hover:bg-slate-800 transition-colors z-10"
            >
              <MoreHorizontal className="w-5 h-5" />
            </button>
          )}

          {/* Bottom Android 3-Button Nav Bar */}
          {phoneScreen !== 'setup' && !hideNavBar && (
            <div className="h-11 bg-black/80 border-t border-slate-800 flex items-center justify-around shrink-0">
              <button
                type="button"
                onClick={() => {
                  if (phoneScreen === 'recovery') setPhoneScreen('launcher');
                  else if (showRecents) setShowRecents(false);
                  else setActiveApp(null);
                }}
                aria-label="Back"
                className="p-2 text-slate-300 hover:text-white"
              >
                <ChevronLeft className="w-4 h-4" />
              </button>
              <button
                type="button"
                onClick={() => {
                  setPhoneScreen('launcher');
                  setShowRecents(false);
                  setActiveApp(null);
                }}
                aria-label="Home"
                className="p-2 text-slate-300 hover:text-white"
              >
                <Circle className="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                onClick={() => {
                  setPhoneScreen('launcher');
                  setShowRecents((prev) => !prev);
                }}
                aria-label="Recent apps"
                className="p-2 text-slate-300 hover:text-white"
              >
                <Square className="w-3.5 h-3.5" />
              </button>
            </div>
          )}
        </div>
      </section>

      {/* Right: One-Click Downloads + Hidden Advanced Tools */}
      <div className="lg:col-span-7 space-y-5">
        <div className="flex items-center gap-1 p-1 bg-[#111827] border border-slate-800 rounded-xl overflow-x-auto">
          {(
            [
              ['downloads', 'Get Free ROMs'],
              ['shared', `Shared Files (${sharedFiles.length})`],
              ['flash', 'Advanced: Flash ZIP'],
              ['modules', `Modules (${flashedZips.length})`],
              ['snapshots', `Snapshots (${snapshots.length})`],
              ['props', 'build.prop'],
            ] as [ManagerTab, string][]
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              onClick={() => setManagerTab(id)}
              className={`px-3 py-1.5 text-xs font-medium rounded-lg whitespace-nowrap shrink-0 transition-colors ${
                managerTab === id
                  ? 'bg-blue-600 text-white'
                  : 'text-slate-400 hover:text-slate-100'
              }`}
            >
              {label}
            </button>
          ))}
        </div>

        {managerTab === 'downloads' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div>
              <h3 className="text-base font-semibold text-slate-100">
                Direct One-Click ROM &amp; Launcher Downloads
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                Download your System image and Lawnchair Launcher APK, unzip any{' '}
                <span className="font-mono text-slate-200">.img.xz</span> once, then drop them into the
                iPhone setup preview on the left or inside the iOS app.
              </p>
            </div>
            <div className="divide-y divide-slate-800 border border-slate-800 rounded-xl overflow-hidden">
              {VERIFIED_ROM_DOWNLOADS.map((item) => (
                <div
                  key={item.id}
                  className="px-4 py-3.5 flex flex-col sm:flex-row sm:items-center justify-between gap-3 bg-[#0B0F17]/40"
                >
                  <div className="min-w-0">
                    <p className="text-sm font-medium text-slate-100">{item.title}</p>
                    <p className="text-xs text-slate-400">
                      {item.subtitle} · <span className="font-mono text-slate-300">{item.sizeLabel}</span>
                    </p>
                  </div>
                  <a
                    href={item.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    className={`px-3.5 py-2 text-xs font-medium rounded-lg whitespace-nowrap shrink-0 inline-flex items-center justify-center gap-1.5 ${
                      item.kind === 'launcher'
                        ? 'bg-emerald-600 hover:bg-emerald-500 text-white'
                        : 'bg-blue-600 hover:bg-blue-500 text-white'
                    }`}
                  >
                    <ExternalLink className="w-3.5 h-3.5" />
                    {item.actionLabel}
                  </a>
                </div>
              ))}
            </div>
          </section>
        )}

        {managerTab === 'flash' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
                  <Zap className="w-4 h-4 text-amber-400" />
                  Advanced: Flashable ZIP Installer
                </h3>
                <p className="text-xs text-slate-400 mt-1">
                  Optional add-ons such as GApps, KernelSU, or Magisk module ZIP files.
                </p>
              </div>
              <div className="flex items-center gap-2 shrink-0">
                <button
                  type="button"
                  onClick={() => apkInputRef.current?.click()}
                  className="px-3 py-2 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg whitespace-nowrap flex items-center gap-1.5"
                >
                  <FolderOpen className="w-3.5 h-3.5" />
                  Add .APK
                </button>
                <button
                  type="button"
                  onClick={() => zipInputRef.current?.click()}
                  className="px-3.5 py-2 text-xs font-semibold text-slate-950 bg-amber-400 hover:bg-amber-300 rounded-lg whitespace-nowrap flex items-center gap-1.5"
                >
                  <ShieldAlert className="w-3.5 h-3.5" />
                  Flash .ZIP
                </button>
              </div>
            </div>
            <pre className="p-3.5 rounded-lg bg-[#0B0F17] border border-slate-800 text-xs font-mono text-slate-300 max-h-60 overflow-y-auto leading-relaxed">
              {flashLogs.join('\n')}
            </pre>
          </section>
        )}

        {managerTab === 'modules' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div className="flex items-center justify-between">
              <h3 className="text-base font-semibold text-slate-100">Installed Modules</h3>
              <button
                type="button"
                onClick={() => zipInputRef.current?.click()}
                className="px-3 py-1.5 text-xs font-medium text-amber-300 bg-amber-500/15 border border-amber-500/30 rounded-lg"
              >
                Add Module ZIP
              </button>
            </div>
            {flashedZips.length === 0 ? (
              <p className="text-xs text-slate-400 py-8 text-center">No modules installed yet.</p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {flashedZips.map((mod) => (
                  <div key={mod.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="text-xs font-semibold text-slate-100 truncate">{mod.name}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {mod.kind} · v{mod.version} · {mod.fileCount} files
                      </p>
                    </div>
                    <div className="flex items-center gap-2 shrink-0">
                      <button
                        type="button"
                        onClick={() => onToggleFlashedZip(mod.id)}
                        className={`px-2.5 py-1 text-[11px] font-medium rounded border ${
                          mod.enabled
                            ? 'bg-emerald-500/15 text-emerald-300 border-emerald-500/30'
                            : 'bg-slate-800 text-slate-400 border-slate-700'
                        }`}
                      >
                        {mod.enabled ? 'On' : 'Off'}
                      </button>
                      <button
                        type="button"
                        onClick={() => onRemoveFlashedZip(mod.id)}
                        className="p-1.5 text-red-400 hover:text-red-300"
                      >
                        <Trash2 className="w-4 h-4" />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>
        )}

        {managerTab === 'snapshots' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
              <Archive className="w-4 h-4 text-blue-400" />
              Saved Checkpoints
            </h3>
            <div className="flex gap-2">
              <input
                type="text"
                value={snapshotLabel}
                onChange={(e) => setSnapshotLabel(e.target.value)}
                placeholder="Backup name (e.g. Clean Setup)"
                className="flex-1 px-3 py-2 text-xs bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100"
              />
              <button
                type="button"
                onClick={() => {
                  onCreateSnapshot(snapshotLabel.trim() || `Backup ${snapshots.length + 1}`);
                  setSnapshotLabel('');
                }}
                className="px-3.5 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg whitespace-nowrap"
              >
                Save Backup
              </button>
            </div>
            {snapshots.length === 0 ? (
              <p className="text-xs text-slate-400 py-6 text-center">No backups saved yet.</p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {snapshots.map((snap) => (
                  <div key={snap.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div>
                      <p className="text-xs font-medium text-slate-100">{snap.label}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {snap.fileCount} files · {snap.createdAt}
                      </p>
                    </div>
                    <div className="flex items-center gap-2">
                      <button
                        type="button"
                        onClick={() => onRestoreSnapshot(snap.id)}
                        className="px-2.5 py-1 text-[11px] font-medium text-blue-300 bg-blue-500/15 border border-blue-500/30 rounded"
                      >
                        Restore
                      </button>
                      <button
                        type="button"
                        onClick={() => onDeleteSnapshot(snap.id)}
                        className="p-1.5 text-red-400 hover:text-red-300"
                      >
                        <Trash2 className="w-4 h-4" />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>
        )}

        {managerTab === 'shared' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div className="flex items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-semibold text-slate-100">Shared iPhone Files</h3>
                <p className="text-xs text-slate-400 mt-1">
                  Files in On My iPhone › DroidPod › Shared appear here automatically.
                </p>
              </div>
              <button
                type="button"
                onClick={() => sharedInputRef.current?.click()}
                className="px-3.5 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg whitespace-nowrap"
              >
                Add File
              </button>
            </div>
            {sharedFiles.length === 0 ? (
              <p className="text-xs text-slate-400 py-8 text-center">No shared files added yet.</p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {sharedFiles.map((item) => (
                  <div key={item.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="text-xs font-medium text-slate-100 truncate">{item.name}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {item.kind} · {Math.max(1, Math.round(item.sizeBytes / 1024))} KB
                      </p>
                    </div>
                    <div className="flex items-center gap-2 shrink-0">
                      {item.kind === 'APK' && !item.queuedForAot && (
                        <button
                          type="button"
                          onClick={() => onQueueSharedAot(item.id)}
                          className="px-2.5 py-1 text-[11px] font-medium text-emerald-300 bg-emerald-500/15 border border-emerald-500/30 rounded"
                        >
                          Queue for Build
                        </button>
                      )}
                      <button
                        type="button"
                        onClick={() => onRemoveSharedFile(item.id)}
                        className="p-1.5 text-red-400 hover:text-red-300"
                      >
                        <Trash2 className="w-4 h-4" />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </section>
        )}

        {managerTab === 'props' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div className="flex items-center justify-between">
              <h3 className="text-base font-semibold text-slate-100">System Properties (Advanced)</h3>
              <button
                type="button"
                onClick={() => {
                  onSetMountMode('mounted_rw');
                  const content = buildProps.map((p) => `${p.key}=${p.value}`).join('\n') + '\n';
                  onSetDeltas([
                    ...deltas.filter((d) => d.path !== '/system/build.prop'),
                    {
                      id: `prop-${Date.now()}`,
                      path: '/system/build.prop',
                      action: 'MODIFIED',
                      sizeBytes: new TextEncoder().encode(content).length,
                      content,
                      updatedAt: new Date().toLocaleTimeString(),
                    },
                  ]);
                }}
                className="px-3.5 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg whitespace-nowrap"
              >
                Save Changes
              </button>
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              {buildProps.map((prop, idx) => (
                <label key={prop.key} className="block space-y-1">
                  <span className="text-[11px] font-mono text-slate-400 block truncate">{prop.key}</span>
                  <input
                    type="text"
                    value={prop.value}
                    onChange={(e) => {
                      const next = [...buildProps];
                      next[idx] = { ...prop, value: e.target.value };
                      onSetBuildProps(next);
                    }}
                    className="w-full px-2.5 py-1.5 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
                  />
                </label>
              ))}
            </div>
            <div className="pt-3 border-t border-slate-800 flex flex-col sm:flex-row gap-2">
              <input
                type="text"
                value={newPropKey}
                onChange={(e) => setNewPropKey(e.target.value)}
                placeholder="New key"
                className="flex-1 px-3 py-1.5 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100"
              />
              <input
                type="text"
                value={newPropVal}
                onChange={(e) => setNewPropVal(e.target.value)}
                placeholder="Value"
                className="sm:w-36 px-3 py-1.5 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100"
              />
              <button
                type="button"
                onClick={() => {
                  if (!newPropKey.trim()) return;
                  onSetBuildProps([...buildProps, { key: newPropKey.trim(), value: newPropVal.trim() }]);
                  setNewPropKey('');
                  setNewPropVal('');
                }}
                className="px-3 py-1.5 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg flex items-center justify-center gap-1 whitespace-nowrap"
              >
                <Plus className="w-3.5 h-3.5" />
                Add
              </button>
            </div>
          </section>
        )}
      </div>
    </div>
  );
}
