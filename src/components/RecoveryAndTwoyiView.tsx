import { useRef, useState } from 'react';
import JSZip from 'jszip';
import {
  Archive,
  ChevronLeft,
  Circle,
  FolderOpen,
  Plus,
  Search,
  ShieldAlert,
  Sliders,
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

type ManagerTab = 'flash' | 'modules' | 'snapshots' | 'shared' | 'props';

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

  const [refreshHz, setRefreshHz] = useState<60 | 120>(120);
  const [previewMode, setPreviewMode] = useState<'launcher' | 'recovery'>('launcher');
  const [activeApp, setActiveApp] = useState<AndroidAppItem | null>(null);
  const [showRecents, setShowRecents] = useState(false);
  const [recentApps, setRecentApps] = useState<AndroidAppItem[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [managerTab, setManagerTab] = useState<ManagerTab>('flash');
  const [snapshotLabel, setSnapshotLabel] = useState('');
  const [flashLogs, setFlashLogs] = useState<string[]>([
    'DroidPod TWRP Recovery v1.2 (OverlayFS + KernelSU/Magisk Engine)',
    'Select any GApps, KernelSU, Magisk module, or system overlay .zip to test flashing.',
  ]);
  const [shellInput, setShellInput] = useState('');
  const [shellLogs, setShellLogs] = useState<string[]>([
    'DroidPod Root Shell (OverlayFS VFS)',
    'Try: id, mount, getprop, pm list packages, ls /system',
  ]);
  const [newPropKey, setNewPropKey] = useState('');
  const [newPropVal, setNewPropVal] = useState('');

  const openAndroidApp = (app: AndroidAppItem) => {
    if (app.windowType === 'recovery') {
      setPreviewMode('recovery');
      setActiveApp(null);
      return;
    }
    setPreviewMode('launcher');
    setActiveApp(app);
    setShowRecents(false);
    setRecentApps((prev) => [app, ...prev.filter((a) => a.id !== app.id)]);
  };

  const handleFlashZipFile = async (file: File | undefined) => {
    if (!file) return;
    const logs = [
      'DroidPod TWRP Recovery v1.2 (OverlayFS + KernelSU/Magisk Engine)',
      `Opening package: ${file.name}`,
    ];
    try {
      const zip = await JSZip.loadAsync(file);
      const entryNames = Object.keys(zip.files).filter((k) => !zip.files[k].dir);
      logs.push(`- Found ${entryNames.length} archive entries`);

      if (mountMode !== 'mounted_rw') {
        onSetMountMode('mounted_rw');
        logs.push('- Auto-remounted /system R/W via OverlayFS');
      }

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
        logs.push(`- Detected ${kind}: ${displayName} (${version})`);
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
        logs.push('- Detected GApps / System Addon layout');
      }

      const hasPostFsData = Boolean(zip.files['post-fs-data.sh']);
      const hasServiceScript = Boolean(zip.files['service.sh']);
      if (hasPostFsData) logs.push('- Indexed post-fs-data.sh');
      if (hasServiceScript) logs.push('- Indexed service.sh');

      const extracted: string[] = [];
      const newDeltas: OverlayDelta[] = [...deltas];
      const now = new Date().toLocaleTimeString();

      for (const name of entryNames) {
        if (name.startsWith('META-INF/') || name === 'module.prop' || name === 'customize.sh') {
          continue;
        }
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
        if (extracted.length <= 15 || targetPath.endsWith('.apk')) {
          logs.push(`  + ${targetPath}`);
        }
        const rawBytes = await zip.files[name].async('uint8array');
        newDeltas.push({
          id: `${targetPath}-${Date.now()}-${Math.random()}`,
          path: targetPath,
          action: 'ADDED',
          sizeBytes: rawBytes.byteLength,
          updatedAt: now,
        });

        if (targetPath.endsWith('.apk')) {
          const apkName = targetPath.split('/').pop()?.replace(/\.apk$/i, '') || 'Flashed App';
          const pkg = `com.flashed.${apkName.toLowerCase().replace(/[^a-z0-9]/g, '')}`;
          if (!apps.some((a) => a.packageName === pkg)) {
            onAddApp({
              id: `${pkg}-${Date.now()}`,
              displayName: apkName === 'Phonesky' ? 'Play Store' : apkName,
              packageName: pkg,
              apkPath: targetPath,
              accentColor: '#D97706',
              systemApp: true,
              windowType: 'generic',
            });
          }
        }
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
        hasPostFsData,
        hasServiceScript,
        enabled: true,
        flashedAt: now,
      });
      logs.push(`- Flash complete! ${extracted.length} files staged in OverlayFS.`);
      setManagerTab('modules');
    } catch (err) {
      logs.push(`! Flash error: ${err instanceof Error ? err.message : 'Invalid ZIP'}`);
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
      accentColor: '#7C3AED',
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
    setFlashLogs((prev) => [...prev, `+ Staged ${file.name} (${pkg}) into /data/app & Shared bridge`]);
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
    else if (cmd === 'mount') out.push(`system.erofs on /system type erofs+overlay (${mountMode})`);
    else if (cmd === 'getprop') buildProps.forEach((p) => out.push(`[${p.key}]: [${p.value}]`));
    else if (cmd === 'pm list packages') apps.forEach((a) => out.push(`package:${a.packageName}`));
    else if (cmd.startsWith('ls')) out.push('app/  bin/  build.prop  etc/  mnt/shared/  priv-app/');
    else out.push(`sh: ${cmd}: executed`);
    setShellLogs((prev) => [...prev, ...out]);
  };

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      {/* Left: Twoyi-Style Edge-to-Edge MoltenVK Live Player Preview */}
      <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-5 flex flex-col items-center space-y-4">
        <div className="w-full flex items-center justify-between gap-2">
          <div>
            <h2 className="text-base font-semibold text-slate-100">Live Player Preview</h2>
            <p className="text-xs text-slate-400">
              MoltenVK surface · {refreshHz} Hz · {previewMode === 'recovery' ? 'Recovery Mode' : 'Launcher'}
            </p>
          </div>
          <div className="flex items-center gap-1 p-1 bg-[#0B0F17] rounded-lg border border-slate-800">
            <button
              type="button"
              onClick={() => setRefreshHz(60)}
              className={`px-2 py-1 text-[11px] font-mono rounded ${
                refreshHz === 60 ? 'bg-blue-600 text-white' : 'text-slate-400'
              }`}
            >
              60Hz
            </button>
            <button
              type="button"
              onClick={() => setRefreshHz(120)}
              className={`px-2 py-1 text-[11px] font-mono rounded ${
                refreshHz === 120 ? 'bg-blue-600 text-white' : 'text-slate-400'
              }`}
            >
              120Hz
            </button>
          </div>
        </div>

        <div className="w-full max-w-[340px] h-[585px] rounded-[28px] border-4 border-slate-700 bg-[#0A0F19] flex flex-col overflow-hidden relative">
          {/* Main Android Viewport */}
          <div className="flex-1 overflow-y-auto bg-gradient-to-b from-[#0F172A] to-[#080C14] p-3">
            {previewMode === 'recovery' ? (
              <div className="space-y-3">
                <div className="pb-2 border-b border-slate-800 flex items-center justify-between">
                  <div>
                    <p className="text-xs font-semibold text-amber-300">TWRP &amp; Module Recovery</p>
                    <p className="text-[10px] font-mono text-slate-400">
                      {flashedZips.length} modules · {mountMode}
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => setPreviewMode('launcher')}
                    className="px-2 py-1 text-[10px] font-medium bg-blue-600 text-white rounded"
                  >
                    Boot Android
                  </button>
                </div>
                <pre className="p-2.5 rounded bg-black/70 font-mono text-[10px] text-slate-300 max-h-60 overflow-y-auto whitespace-pre-wrap">
                  {flashLogs.join('\n')}
                </pre>
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => zipInputRef.current?.click()}
                    className="py-2 text-[11px] font-medium bg-amber-500/20 text-amber-300 rounded-lg border border-amber-500/30"
                  >
                    Flash ZIP
                  </button>
                  <button
                    type="button"
                    onClick={() => onSetMountMode(mountMode === 'mounted_rw' ? 'mounted_ro' : 'mounted_rw')}
                    className="py-2 text-[11px] font-medium bg-slate-800 text-slate-200 rounded-lg border border-slate-700"
                  >
                    Mount: {mountMode === 'mounted_rw' ? 'R/W' : 'R/O'}
                  </button>
                </div>
              </div>
            ) : showRecents ? (
              <div className="space-y-2.5">
                <p className="text-xs font-semibold text-slate-200">Recent Apps</p>
                {recentApps.length === 0 ? (
                  <p className="text-xs text-slate-400 py-10 text-center">No recent apps</p>
                ) : (
                  recentApps.map((r) => (
                    <button
                      key={r.id}
                      type="button"
                      onClick={() => openAndroidApp(r)}
                      className="w-full p-2.5 rounded-lg bg-slate-800/80 border border-slate-700 flex items-center justify-between text-left"
                    >
                      <div>
                        <p className="text-xs font-medium text-white">{r.displayName}</p>
                        <p className="text-[10px] font-mono text-slate-400">{r.packageName}</p>
                      </div>
                      <span className="text-[11px] text-blue-400">Open</span>
                    </button>
                  ))
                )}
              </div>
            ) : activeApp ? (
              <div className="space-y-3">
                <div className="pb-2 border-b border-slate-800 flex items-center justify-between">
                  <div>
                    <p className="text-xs font-semibold text-white">{activeApp.displayName}</p>
                    <p className="text-[10px] font-mono text-slate-400">{activeApp.packageName}</p>
                  </div>
                  <span className="text-[10px] font-mono text-slate-400">MoltenVK</span>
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
                      <button
                        type="submit"
                        className="px-2.5 py-1 text-[11px] bg-blue-600 text-white rounded"
                      >
                        Run
                      </button>
                    </form>
                  </div>
                ) : (
                  <div className="space-y-2 text-xs text-slate-300">
                    <p className="font-mono text-[11px] text-slate-400">Path: {activeApp.apkPath}</p>
                    <p className="text-slate-400 leading-relaxed">
                      Surface bound to MoltenVK ({refreshHz} Hz). Native ARM64 AOT code executes
                      without JIT when pre-packed via GitHub Actions.
                    </p>
                  </div>
                )}
              </div>
            ) : (
              <div className="space-y-3">
                <div className="flex items-center justify-between text-[11px] text-slate-400">
                  <span>TrebleDroid ARM64 · {refreshHz} Hz</span>
                  <span className="font-mono tabular-nums">{apps.length} apps</span>
                </div>

                <div className="relative">
                  <Search className="w-3.5 h-3.5 text-slate-400 absolute left-2.5 top-1/2 -translate-y-1/2" />
                  <input
                    type="text"
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    placeholder="Search launcher apps..."
                    className="w-full pl-8 pr-2.5 py-1.5 text-xs bg-white/10 rounded-lg text-white placeholder:text-slate-400 focus:outline-none"
                  />
                </div>

                <div className="grid grid-cols-4 gap-3 pt-1">
                  {filteredApps.map((app) => (
                    <button
                      key={app.id}
                      type="button"
                      onClick={() => openAndroidApp(app)}
                      className="flex flex-col items-center gap-1 group"
                    >
                      <div
                        className="w-11 h-11 rounded-xl flex items-center justify-center text-sm font-bold text-white group-hover:scale-105 transition-transform"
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

          {/* Floating Twoyi Edge Handle */}
          <button
            type="button"
            onClick={() => setPreviewMode((m) => (m === 'launcher' ? 'recovery' : 'launcher'))}
            title="Switch Live Android / Recovery Manager"
            className="absolute right-3 bottom-14 w-9 h-9 rounded-full bg-black/75 border border-white/20 flex items-center justify-center text-white hover:bg-slate-800 transition-colors"
          >
            <Sliders className="w-4 h-4" />
          </button>

          {/* Bottom Android 3-Button Nav Bar */}
          <div className="h-10 bg-black/80 border-t border-slate-800 flex items-center justify-around">
            <button
              type="button"
              onClick={() => {
                if (previewMode === 'recovery') setPreviewMode('launcher');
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
                setPreviewMode('launcher');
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
                setPreviewMode('launcher');
                setShowRecents((prev) => !prev);
              }}
              aria-label="Recents"
              className="p-2 text-slate-300 hover:text-white"
            >
              <Square className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>
      </section>

      {/* Right: TWRP + KernelSU/Magisk Recovery Manager & Shared iOS Files Bridge */}
      <div className="lg:col-span-7 space-y-5">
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

        <div className="flex items-center gap-1 p-1 bg-[#111827] border border-slate-800 rounded-xl overflow-x-auto">
          {(
            [
              ['flash', 'Flash ZIP'],
              ['modules', `Modules (${flashedZips.length})`],
              ['snapshots', `Snapshots (${snapshots.length})`],
              ['shared', `Shared Files (${sharedFiles.length})`],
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

        {managerTab === 'flash' && (
          <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
                  <Zap className="w-4 h-4 text-amber-400" />
                  TWRP Flashable ZIP Engine
                </h3>
                <p className="text-xs text-slate-400 mt-1">
                  Supports GApps, KernelSU modules, Magisk modules, and{' '}
                  <span className="font-mono">updater-script</span> packages.
                </p>
              </div>
              <div className="flex items-center gap-2 shrink-0">
                <button
                  type="button"
                  onClick={() => apkInputRef.current?.click()}
                  className="px-3 py-2 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg whitespace-nowrap flex items-center gap-1.5"
                >
                  <FolderOpen className="w-3.5 h-3.5" />
                  Install .APK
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
              <div>
                <h3 className="text-base font-semibold text-slate-100">
                  KernelSU &amp; Magisk Module Manager
                </h3>
                <p className="text-xs text-slate-400 mt-1">
                  Toggle modules safely via OverlayFS <span className="font-mono">disable</span> flags.
                </p>
              </div>
              <button
                type="button"
                onClick={() => zipInputRef.current?.click()}
                className="px-3 py-1.5 text-xs font-medium text-amber-300 bg-amber-500/15 border border-amber-500/30 rounded-lg whitespace-nowrap"
              >
                Flash Module
              </button>
            </div>
            {flashedZips.length === 0 ? (
              <p className="text-xs text-slate-400 py-8 text-center">
                No modules flashed yet. Drop a KernelSU, Magisk, or GApps ZIP to inspect and toggle it.
              </p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {flashedZips.map((mod) => (
                  <div key={mod.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="text-xs font-semibold text-slate-100 truncate">{mod.name}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {mod.kind} · v{mod.version} · {mod.fileCount} files ·{' '}
                        {mod.enabled ? 'Enabled' : 'Disabled'}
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
                        {mod.enabled ? 'Active' : 'Off'}
                      </button>
                      <button
                        type="button"
                        onClick={() => onRemoveFlashedZip(mod.id)}
                        className="p-1.5 text-red-400 hover:text-red-300"
                        title="Uninstall module"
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
            <div>
              <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
                <Archive className="w-4 h-4 text-blue-400" />
                OverlayFS Snapshots &amp; Rollback
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                Save a checkpoint before flashing risky GApps or KernelSU modules.
              </p>
            </div>
            <div className="flex gap-2">
              <input
                type="text"
                value={snapshotLabel}
                onChange={(e) => setSnapshotLabel(e.target.value)}
                placeholder="Checkpoint label (e.g. Clean TrebleDroid)"
                className="flex-1 px-3 py-2 text-xs bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100"
              />
              <button
                type="button"
                onClick={() => {
                  onCreateSnapshot(snapshotLabel.trim() || `Checkpoint ${snapshots.length + 1}`);
                  setSnapshotLabel('');
                }}
                className="px-3.5 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg whitespace-nowrap"
              >
                Create Backup
              </button>
            </div>
            {snapshots.length === 0 ? (
              <p className="text-xs text-slate-400 py-6 text-center">No checkpoints created yet.</p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {snapshots.map((snap) => (
                  <div key={snap.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div>
                      <p className="text-xs font-medium text-slate-100">{snap.label}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {snap.fileCount} overlay files · {snap.createdAt}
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
                <h3 className="text-base font-semibold text-slate-100">
                  Shared iOS Files Folder Bridge
                </h3>
                <p className="text-xs text-slate-400 mt-1 font-mono">
                  Documents/Shared ↔ /sdcard/iOS-Shared · /mnt/shared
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
              <p className="text-xs text-slate-400 py-8 text-center">
                No files in the Shared bridge yet. Drop APKs, ZIPs, or ROM files here.
              </p>
            ) : (
              <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
                {sharedFiles.map((item) => (
                  <div key={item.id} className="px-4 py-3 flex items-center justify-between gap-3">
                    <div className="min-w-0">
                      <p className="text-xs font-medium text-slate-100 truncate">{item.name}</p>
                      <p className="text-[11px] font-mono text-slate-400">
                        {item.kind} · {Math.max(1, Math.round(item.sizeBytes / 1024))} KB · {item.addedAt}
                        {item.queuedForAot ? ' · Queued for CI AOT' : ''}
                      </p>
                    </div>
                    <div className="flex items-center gap-2 shrink-0">
                      {item.kind === 'APK' && !item.queuedForAot && (
                        <button
                          type="button"
                          onClick={() => onQueueSharedAot(item.id)}
                          className="px-2.5 py-1 text-[11px] font-medium text-emerald-300 bg-emerald-500/15 border border-emerald-500/30 rounded"
                        >
                          Queue AOT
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
              <div>
                <h3 className="text-base font-semibold text-slate-100">build.prop Visual Editor</h3>
                <p className="text-xs text-slate-400 mt-1">
                  Persists changes to <span className="font-mono">/system/build.prop</span> inside
                  OverlayFS.
                </p>
              </div>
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
                Save to OverlayFS
              </button>
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              {buildProps.map((prop, idx) => (
                <label key={prop.key} className="block space-y-1">
                  <span className="text-[11px] font-mono text-slate-400 block truncate">
                    {prop.key}
                  </span>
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
                placeholder="New key (e.g. ro.sf.lcd_density)"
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
                  onSetBuildProps([
                    ...buildProps,
                    { key: newPropKey.trim(), value: newPropVal.trim() },
                  ]);
                  setNewPropKey('');
                  setNewPropVal('');
                }}
                className="px-3 py-1.5 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg flex items-center justify-center gap-1 whitespace-nowrap"
              >
                <Plus className="w-3.5 h-3.5" />
                Add Prop
              </button>
            </div>
          </section>
        )}
      </div>
    </div>
  );
}
