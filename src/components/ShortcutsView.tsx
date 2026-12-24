import { useMemo, useState } from 'react';
import { Check, Copy, Download, Plus, Smartphone } from 'lucide-react';
import type { AndroidAppItem, BuildConfig } from '../types';
import { buildWebClipXmlPreview, renderWebClipIconBase64 } from '../utils/webclip';

interface ShortcutsViewProps {
  config: BuildConfig;
  apps: AndroidAppItem[];
  onAddApp: (app: AndroidAppItem) => void;
}

export function ShortcutsView({ config, apps, onAddApp }: ShortcutsViewProps) {
  const [selectedId, setSelectedId] = useState<string>(apps[0]?.id || '');
  const [customName, setCustomName] = useState('');
  const [customPkg, setCustomPkg] = useState('');
  const [customColor, setCustomColor] = useState('#2563EB');
  const [copiedXml, setCopiedXml] = useState(false);
  const [downloading, setDownloading] = useState(false);

  const selectedApp = apps.find((a) => a.id === selectedId) || apps[0];

  const xmlPreview = useMemo(() => {
    if (!selectedApp) return '';
    return buildWebClipXmlPreview({
      appName: selectedApp.displayName,
      packageName: selectedApp.packageName,
      urlScheme: config.urlScheme,
      hasIcon: true,
    });
  }, [selectedApp, config.urlScheme]);

  const handleAddCustom = (e: React.FormEvent) => {
    e.preventDefault();
    const name = customName.trim();
    const pkg = customPkg.trim().replace(/[^a-zA-Z0-9._-]/g, '');
    if (!name || !pkg) return;

    const item: AndroidAppItem = {
      id: `${pkg}-${Date.now()}`,
      displayName: name,
      packageName: pkg,
      apkPath: `/data/app/${pkg}/base.apk`,
      accentColor: customColor,
      systemApp: false,
    };
    onAddApp(item);
    setSelectedId(item.id);
    setCustomName('');
    setCustomPkg('');
  };

  const handleDownloadMobileConfig = async () => {
    if (!selectedApp) return;
    setDownloading(true);
    try {
      const iconBase64 = renderWebClipIconBase64(selectedApp.displayName, selectedApp.accentColor);
      const res = await fetch('/api/webclip', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          appName: selectedApp.displayName,
          packageName: selectedApp.packageName,
          urlScheme: config.urlScheme,
          iconBase64,
        }),
      });
      if (!res.ok) throw new Error('Failed to generate profile');
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `${selectedApp.packageName}.mobileconfig`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
    } finally {
      setDownloading(false);
    }
  };

  const handleCopyXml = async () => {
    try {
      await navigator.clipboard.writeText(xmlPreview);
      setCopiedXml(true);
      setTimeout(() => setCopiedXml(false), 1800);
    } catch {
      // Clipboard blocked
    }
  };

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-5">
        <div>
          <h2 className="text-lg font-semibold text-slate-100">Installed Android Apps</h2>
          <p className="text-xs text-slate-400 mt-1">
            Select an app to build an Apple <span className="font-mono">com.apple.webClip.managed</span>{' '}
            profile pointing to <span className="font-mono">{config.urlScheme}://launch</span>.
          </p>
        </div>

        <div className="divide-y divide-slate-800 border border-slate-800 rounded-lg overflow-hidden">
          {apps.map((app) => {
            const active = app.id === selectedApp?.id;
            return (
              <button
                key={app.id}
                type="button"
                onClick={() => setSelectedId(app.id)}
                className={`w-full px-3.5 py-3 flex items-center justify-between gap-3 text-left transition-colors ${
                  active ? 'bg-blue-600/15' : 'bg-[#0B0F17] hover:bg-slate-800/50'
                }`}
              >
                <div className="flex items-center gap-3 min-w-0">
                  <div
                    className="w-9 h-9 rounded-lg flex items-center justify-center text-sm font-bold text-white shrink-0"
                    style={{ backgroundColor: app.accentColor }}
                  >
                    {app.displayName.charAt(0).toUpperCase()}
                  </div>
                  <div className="min-w-0">
                    <p className="text-sm font-medium text-slate-100 truncate">{app.displayName}</p>
                    <p className="text-xs font-mono text-slate-400 truncate">{app.packageName}</p>
                  </div>
                </div>
                <span className="text-xs text-slate-400 shrink-0">
                  {app.systemApp ? 'System' : 'User'}
                </span>
              </button>
            );
          })}
        </div>

        <form onSubmit={handleAddCustom} className="pt-4 border-t border-slate-800 space-y-3">
          <p className="text-xs font-medium text-slate-300">Add Installed APK Package</p>
          <div className="grid grid-cols-2 gap-2.5">
            <input
              type="text"
              value={customName}
              onChange={(e) => setCustomName(e.target.value)}
              placeholder="App Label (e.g. Magisk)"
              className="px-3 py-2 text-xs bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
            />
            <input
              type="text"
              value={customPkg}
              onChange={(e) => setCustomPkg(e.target.value)}
              placeholder="com.topjohnwu.magisk"
              className="px-3 py-2 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
            />
          </div>
          <div className="flex items-center justify-between gap-3">
            <label className="flex items-center gap-2 text-xs text-slate-400">
              <span>Icon Accent</span>
              <input
                type="color"
                value={customColor}
                onChange={(e) => setCustomColor(e.target.value)}
                className="w-7 h-7 bg-transparent border-0 cursor-pointer"
              />
            </label>
            <button
              type="submit"
              className="px-3.5 py-2 text-xs font-medium text-slate-100 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg transition-colors flex items-center gap-1.5 whitespace-nowrap"
            >
              <Plus className="w-3.5 h-3.5" />
              Add App
            </button>
          </div>
        </form>
      </section>

      <section className="lg:col-span-7 bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-5">
        {selectedApp && (
          <>
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
              <div className="flex items-center gap-4">
                <div
                  className="w-14 h-14 rounded-2xl flex items-center justify-center text-2xl font-bold text-white shadow-sm shrink-0"
                  style={{ backgroundColor: selectedApp.accentColor }}
                >
                  {selectedApp.displayName.charAt(0).toUpperCase()}
                </div>
                <div>
                  <h3 className="text-base font-semibold text-slate-100">
                    {selectedApp.displayName} Home Screen Shortcut
                  </h3>
                  <p className="text-xs font-mono text-slate-400 mt-0.5">
                    {config.urlScheme}://launch?pkg={selectedApp.packageName}
                  </p>
                </div>
              </div>

              <button
                type="button"
                onClick={handleDownloadMobileConfig}
                disabled={downloading}
                className="px-4 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 disabled:opacity-60 rounded-lg transition-colors flex items-center gap-2 whitespace-nowrap shrink-0"
              >
                <Download className="w-4 h-4" />
                {downloading ? 'Generating...' : 'Download .mobileconfig'}
              </button>
            </div>

            <div className="p-4 rounded-lg bg-[#0B0F17] border border-slate-800 flex items-start gap-3 text-xs text-slate-300">
              <Smartphone className="w-4 h-4 text-blue-400 shrink-0 mt-0.5" />
              <span>
                Inside the DroidPod iOS app, tapping <strong className="text-slate-100">Home Icon</strong>{' '}
                serves this exact profile from <span className="font-mono">127.0.0.1:49201</span>{' '}
                so iOS Settings installs the Home Screen icon in two taps.
              </span>
            </div>

            <div className="space-y-2">
              <div className="flex items-center justify-between">
                <span className="text-xs font-medium text-slate-300">
                  Generated Apple WebClip Configuration Profile
                </span>
                <button
                  type="button"
                  onClick={handleCopyXml}
                  className="px-2.5 py-1 text-xs text-slate-300 hover:text-white bg-slate-800 rounded-md flex items-center gap-1.5"
                >
                  {copiedXml ? (
                    <>
                      <Check className="w-3.5 h-3.5 text-emerald-400" />
                      Copied
                    </>
                  ) : (
                    <>
                      <Copy className="w-3.5 h-3.5" />
                      Copy XML
                    </>
                  )}
                </button>
              </div>
              <pre className="p-4 rounded-lg bg-[#0B0F17] border border-slate-800 text-xs font-mono text-slate-300 overflow-x-auto max-h-96 leading-relaxed">
                {xmlPreview}
              </pre>
            </div>
          </>
        )}
      </section>
    </div>
  );
}
