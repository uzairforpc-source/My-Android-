import { useState } from 'react';
import { Code2, Download, HardDrive, Layers, Rocket, Smartphone } from 'lucide-react';
import type {
  AndroidAppItem,
  BuildConfig,
  ErofsSuperblock,
  MountMode,
  OverlayDelta,
  StudioTab,
} from './types';
import { PipelineView } from './components/PipelineView';
import { MountLabView } from './components/MountLabView';
import { ShortcutsView } from './components/ShortcutsView';
import { SourceBrowserView } from './components/SourceBrowserView';

const INITIAL_APPS: AndroidAppItem[] = [
  {
    id: 'com.android.settings',
    displayName: 'Android Settings',
    packageName: 'com.android.settings',
    apkPath: '/system/priv-app/Settings/Settings.apk',
    accentColor: '#2563EB',
    systemApp: true,
  },
  {
    id: 'com.android.documentsui',
    displayName: 'Files',
    packageName: 'com.android.documentsui',
    apkPath: '/system/priv-app/DocumentsUI/DocumentsUI.apk',
    accentColor: '#0284C7',
    systemApp: true,
  },
  {
    id: 'com.android.terminal',
    displayName: 'Root Shell',
    packageName: 'com.android.terminal',
    apkPath: '/system/app/Terminal/Terminal.apk',
    accentColor: '#16A34A',
    systemApp: true,
  },
  {
    id: 'org.lsposed.manager',
    displayName: 'LSPosed',
    packageName: 'org.lsposed.manager',
    apkPath: '/system/priv-app/LSPosed/LSPosed.apk',
    accentColor: '#7C3AED',
    systemApp: true,
  },
  {
    id: 'com.android.webview.shell',
    displayName: 'Browser',
    packageName: 'com.android.webview.shell',
    apkPath: '/system/app/Browser2/Browser2.apk',
    accentColor: '#D97706',
    systemApp: true,
  },
];

const NAV_ITEMS: { id: StudioTab; label: string; breadcrumb: string; icon: typeof Rocket }[] = [
  {
    id: 'pipeline',
    label: 'IPA Pipeline',
    breadcrumb: 'GitHub Actions & X-Loader',
    icon: Rocket,
  },
  {
    id: 'mount',
    label: 'EROFS & OverlayFS',
    breadcrumb: 'System Mount Lab',
    icon: Layers,
  },
  {
    id: 'shortcuts',
    label: 'Home Shortcuts',
    breadcrumb: 'WebClip .mobileconfig',
    icon: Smartphone,
  },
  {
    id: 'source',
    label: 'iOS Source Tree',
    breadcrumb: 'XcodeGen & Swift/C',
    icon: Code2,
  },
];

export default function App() {
  const [activeTab, setActiveTab] = useState<StudioTab>('pipeline');
  const [config, setConfig] = useState<BuildConfig>({
    appName: 'DroidPod',
    bundleId: 'dev.droidpod.container',
    urlScheme: 'droidpod',
    minIOSVersion: '16.0',
  });
  const [superblock, setSuperblock] = useState<ErofsSuperblock | null>(null);
  const [mountMode, setMountMode] = useState<MountMode>('unmounted');
  const [deltas, setDeltas] = useState<OverlayDelta[]>([]);
  const [apps, setApps] = useState<AndroidAppItem[]>(INITIAL_APPS);
  const [isExporting, setIsExporting] = useState(false);
  const [exportError, setExportError] = useState<string | null>(null);

  const activeNav = NAV_ITEMS.find((item) => item.id === activeTab) || NAV_ITEMS[0];

  const handleDownloadRepo = async () => {
    setIsExporting(true);
    setExportError(null);
    try {
      const res = await fetch('/api/export-repo', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(config),
      });
      if (!res.ok) {
        throw new Error('Failed to build repository ZIP archive');
      }
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `${config.appName}-GitHub-Repo.zip`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    } catch (err) {
      setExportError(err instanceof Error ? err.message : 'Download failed');
    } finally {
      setIsExporting(false);
    }
  };

  return (
    <div className="min-h-screen bg-[#0B0F17] text-slate-100 flex">
      <aside className="hidden md:flex md:w-64 md:flex-col border-r border-slate-800 bg-[#0D121B] shrink-0">
        <div className="h-16 px-6 flex items-center border-b border-slate-800">
          <span className="text-lg font-bold tracking-tight text-slate-100 whitespace-nowrap">
            {config.appName}
          </span>
        </div>

        <nav className="flex-1 p-4 space-y-1">
          {NAV_ITEMS.map((item) => {
            const Icon = item.icon;
            const active = activeTab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setActiveTab(item.id)}
                className={`w-full px-3 py-2.5 rounded-lg text-sm font-medium flex items-center gap-3 transition-colors whitespace-nowrap ${
                  active
                    ? 'bg-blue-600/15 text-blue-300 border border-blue-500/30'
                    : 'text-slate-300 hover:bg-slate-800/60 hover:text-white border border-transparent'
                }`}
              >
                <Icon className="w-4 h-4 shrink-0" />
                <span>{item.label}</span>
              </button>
            );
          })}
        </nav>

        <div className="p-4 border-t border-slate-800 space-y-2 text-xs text-slate-400">
          <div className="flex items-center gap-2 text-slate-300 font-medium">
            <HardDrive className="w-3.5 h-3.5 text-slate-400" />
            <span>Runtime Target</span>
          </div>
          <p className="font-mono text-[11px] text-slate-400 truncate">{config.bundleId}</p>
          <p className="text-[11px] text-slate-500">
            iOS {config.minIOSVersion}+ · EROFS + OverlayFS
          </p>
        </div>
      </aside>

      <div className="flex-1 flex flex-col min-w-0">
        <header className="h-16 px-4 sm:px-6 border-b border-slate-800 bg-[#0D121B] flex items-center justify-between gap-4">
          <div className="flex items-center gap-2 text-sm min-w-0">
            <span className="font-semibold text-slate-100 md:hidden whitespace-nowrap">
              {config.appName}
            </span>
            <span className="text-slate-600 md:hidden">/</span>
            <span className="text-slate-400 hidden md:inline whitespace-nowrap">Workspace</span>
            <span className="text-slate-600 hidden md:inline">/</span>
            <span className="font-medium text-slate-100 truncate">{activeNav.breadcrumb}</span>
          </div>

          <button
            type="button"
            onClick={handleDownloadRepo}
            disabled={isExporting}
            className="px-4 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 disabled:opacity-60 rounded-lg transition-colors whitespace-nowrap shrink-0 flex items-center gap-2"
          >
            <Download className="w-3.5 h-3.5" />
            {isExporting ? 'Packaging...' : 'Download Repo ZIP'}
          </button>
        </header>

        <div className="md:hidden px-4 py-2 border-b border-slate-800 bg-[#0D121B] flex items-center gap-2 overflow-x-auto">
          {NAV_ITEMS.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => setActiveTab(item.id)}
              className={`px-3 py-1.5 text-xs font-medium rounded-md whitespace-nowrap shrink-0 ${
                activeTab === item.id
                  ? 'bg-blue-600 text-white'
                  : 'bg-slate-800 text-slate-300'
              }`}
            >
              {item.label}
            </button>
          ))}
        </div>

        <main className="flex-1 p-4 sm:p-6 lg:p-8 max-w-7xl w-full mx-auto space-y-6">
          {exportError && (
            <div className="p-3.5 rounded-lg bg-red-950/50 border border-red-900 text-xs text-red-200">
              {exportError}
            </div>
          )}

          {activeTab === 'pipeline' && (
            <PipelineView
              config={config}
              onChangeConfig={setConfig}
              onDownloadRepo={handleDownloadRepo}
              isExporting={isExporting}
              onOpenMountLab={() => setActiveTab('mount')}
            />
          )}

          {activeTab === 'mount' && (
            <MountLabView
              superblock={superblock}
              onSetSuperblock={setSuperblock}
              mountMode={mountMode}
              onSetMountMode={setMountMode}
              deltas={deltas}
              onSetDeltas={setDeltas}
            />
          )}

          {activeTab === 'shortcuts' && (
            <ShortcutsView
              config={config}
              apps={apps}
              onAddApp={(app) => setApps((prev) => [...prev, app])}
            />
          )}

          {activeTab === 'source' && <SourceBrowserView />}
        </main>
      </div>
    </div>
  );
}
