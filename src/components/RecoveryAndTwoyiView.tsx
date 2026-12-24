import { useRef, useState } from 'react';
import JSZip from 'jszip';
import {
  ChevronLeft,
  Circle,
  FolderOpen,
  HardDrive,
  Plus,
  Search,
  ShieldAlert,
  Sliders,
  Square,
  Terminal,
  Trash2,
  Zap,
} from 'lucide-react';
import type {
  AndroidAppItem,
  BuildPropItem,
  FlashedZipRecord,
  MountMode,
  OverlayDelta,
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
  onRemoveFlashedZip: (id: string) => void;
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
  onRemoveFlashedZip,
}: RecoveryAndTwoyiViewProps) {
  const zipInputRef = useRef<HTMLInputElement | null>(null);
  const apkInputRef = useRef<HTMLInputElement | null>(null);

  const [activeApp, setActiveApp] = useState<AndroidAppItem | null>(null);
  const [showRecents, setShowRecents] = useState(false);
  const [recentApps, setRecentApps] = useState<AndroidAppItem[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [flashLogs, setFlashLogs] = useState<string[]>([
    'DroidPod Recovery v1.1 (OverlayFS Engine)',
    'Select any GApps, Magisk module, or system overlay .zip to test flashing.',
  ]);
  const [shellInput, setShellInput] = useState('');
  const [shellLogs, setShellLogs] = useState<string[]>([
    'DroidPod Root Shell (OverlayFS VFS)',
    'Try: id, mount, getprop, pm list packages, ls /system',
  ]);
  const [newPropKey, setNewPropKey] = useState('');
  const [newPropVal, setNewPropVal] = useState('');

  const openAndroidApp = (app: AndroidAppItem) => {
    setActiveApp(app);
    setShowRecents(false);
    setRecentApps((prev) => [app, ...prev.filter((a) => a.id !== app.id)]);
  };

  const handleFlashZipFile = async (file: File | undefined) => {
    if (!file) return;
    const logs = [
      `DroidPod Recovery v1.1 (OverlayFS Engine)`,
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

      if (zip.files['module.prop']) {
        kind = 'Magisk Module';
        const propText = await zip.files['module.prop'].async('string');
        const match = propText.match(/^name=(.+)$/m);
        if (match) displayName = match[1].trim();
        logs.push(`- Detected Magisk Module: ${displayName}`);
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

      if (zip.files['META-INF/com/google/android/updater-script']) {
        logs.push('- Parsed META-INF/com/google/android/updater-script');
      }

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

      if (extracted.length > 15) {
        logs.push(`  ... and ${extracted.length - 15} more files extracted`);
      }

      onSetDeltas(newDeltas);
      onAddFlashedZip({
        id: `mod-${Date.now()}`,
        name: displayName,
        kind,
        fileCount: extracted.length,
        extractedPaths: extracted,
        flashedAt: now,
      });
      logs.push(`- Flash complete! ${extracted.length} files staged in OverlayFS.`);
    } catch (err) {
      logs.push(`! Flash error: ${err instanceof Error ? err.message : 'Invalid ZIP'}`);
    }
    setFlashLogs(logs);
  };

  const handleInstallApkFile = async (file: File | undefined) => {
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
    setFlashLogs((prev) => [...prev, `+ Installed APK ${baseName} (${pkg}) into /data/app`]);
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
    else if (cmd === 'getprop') {
      buildProps.forEach((p) => out.push(`[${p.key}]: [${p.value}]`));
    } else if (cmd === 'pm list packages') {
      apps.forEach((a) => out.push(`package:${a.packageName}`));
    } else if (cmd.startsWith('ls')) {
      out.push('app/  bin/  build.prop  etc/  framework/  priv-app/  product/');
    } else {
      out.push(`sh: ${cmd}: executed`);
    }
    setShellLogs((prev) => [...prev, ...out]);
  };

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      {/* Left: Interactive Edge-to-Edge iPhone Twoyi Preview */}
      <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-5 flex flex-col items-center space-y-4">
        <div className="w-full flex items-center justify-between">
          <div>
            <h2 className="text-base font-semibold text-slate-100">Twoyi Edge-to-Edge Preview</h2>
            <p className="text-xs text-slate-400">
              Interactive launcher, apps, and Back / Home / Recents nav bar.
            </p>
          </div>
        </div>

        <div className="w-full max-w-[340px] h-[590px] rounded-[28px] border-4 border-slate-700 bg-[#0A0F19] flex flex-col overflow-hidden shadow-lg">
          {/* Top Container Toolbar */}
          <div className="px-3 py-2 bg-[#0F172A] border-b border-slate-800 flex items-center justify-between gap-2 text-[11px]">
            <div className="flex items-center gap-1.5 truncate">
              <span
                className={`w-2 h-2 rounded-full shrink-0 ${
                  mountMode === 'mounted_rw'
                    ? 'bg-amber-400'
                    : mountMode === 'mounted_ro'
                      ? 'bg-emerald-400'
                      : 'bg-red-400'
                }`}
              />
              <span className="font-semibold text-slate-100 truncate">Twoyi Launcher</span>
              <span className="font-mono text-slate-400">
                {mountMode === 'mounted_rw' ? 'R/W' : mountMode === 'mounted_ro' ? 'R/O' : 'OFF'}
              </span>
            </div>
            <div className="flex items-center gap-1.5 shrink-0">
              <button
                type="button"
                onClick={() => zipInputRef.current?.click()}
                className="px-2 py-1 rounded bg-amber-500/20 text-amber-300 font-medium"
              >
                Flash ZIP
              </button>
              <button
                type="button"
                onClick={() => apkInputRef.current?.click()}
                className="px-2 py-1 rounded bg-blue-500/20 text-blue-300 font-medium"
              >
                APK
              </button>
            </div>
          </div>

          {/* Main Android Viewport */}
          <div className="flex-1 overflow-y-auto bg-gradient-to-b from-[#0F172A] to-[#080C14] p-3">
            {showRecents ? (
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
                  <span className="text-[10px] font-mono text-slate-400">GUI Active</span>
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
                    <p className="font-mono text-[11px] text-slate-400">APK: {activeApp.apkPath}</p>
                    <p>
                      Interactive Android window running inside DroidPod ({mountMode}). Use the
                      bottom Back / Home / Recents buttons to switch apps.
                    </p>
                  </div>
                )}
              </div>
            ) : (
              <div className="space-y-3">
                <div className="flex items-center justify-between text-[11px] text-slate-400">
                  <span>Android 14 · EROFS</span>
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
                        className="w-11 h-11 rounded-xl flex items-center justify-center text-sm font-bold text-white shadow-sm group-hover:scale-105 transition-transform"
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

          {/* Bottom Android 3-Button Nav Bar */}
          <div className="h-10 bg-[#0A0E17] border-t border-slate-800 flex items-center justify-around">
            <button
              type="button"
              onClick={() => {
                if (showRecents) setShowRecents(false);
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
              onClick={() => setShowRecents((prev) => !prev)}
              aria-label="Recents"
              className="p-2 text-slate-300 hover:text-white"
            >
              <Square className="w-3.5 h-3.5" />
            </button>
          </div>
        </div>
      </section>

      {/* Right: Recovery ZIP Flasher + APK Installer + build.prop Editor */}
      <div className="lg:col-span-7 space-y-6">
        <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
            <div>
              <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
                <Zap className="w-4 h-4 text-amber-400" />
                Recovery Flashable ZIP Engine (GApps & Magisk)
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                Drop any real GApps, Magisk module, or <span className="font-mono">updater-script</span>{' '}
                ZIP to test flashing into OverlayFS.
              </p>
            </div>

            <div className="flex items-center gap-2 shrink-0">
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
                className="px-3.5 py-2 text-xs font-medium text-slate-950 bg-amber-400 hover:bg-amber-300 rounded-lg whitespace-nowrap flex items-center gap-1.5 font-semibold"
              >
                <ShieldAlert className="w-3.5 h-3.5" />
                Flash .ZIP
              </button>
            </div>
          </div>

          <pre className="p-3.5 rounded-lg bg-[#0B0F17] border border-slate-800 text-xs font-mono text-slate-300 max-h-44 overflow-y-auto leading-relaxed">
            {flashLogs.join('\n')}
          </pre>

          {flashedZips.length > 0 && (
            <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg">
              {flashedZips.map((mod) => (
                <div key={mod.id} className="px-3.5 py-2.5 flex items-center justify-between gap-3">
                  <div className="min-w-0">
                    <p className="text-xs font-medium text-slate-100 truncate">{mod.name}</p>
                    <p className="text-[11px] font-mono text-slate-400">
                      {mod.kind} · {mod.fileCount} files · {mod.flashedAt}
                    </p>
                  </div>
                  <button
                    type="button"
                    onClick={() => onRemoveFlashedZip(mod.id)}
                    className="p-1.5 text-red-400 hover:text-red-300"
                    title="Uninstall flashed module"
                  >
                    <Trash2 className="w-4 h-4" />
                  </button>
                </div>
              ))}
            </div>
          )}
        </section>

        <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
          <div className="flex items-center justify-between">
            <div>
              <h3 className="text-base font-semibold text-slate-100 flex items-center gap-2">
                <Sliders className="w-4 h-4 text-blue-400" />
                build.prop Visual Prop Editor
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                Modify Android system properties saved into <span className="font-mono">/system/build.prop</span>{' '}
                inside OverlayFS.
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
      </div>
    </div>
  );
}
