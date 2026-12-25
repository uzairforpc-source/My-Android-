import { useState } from 'react';
import { Check, Copy, Download, ExternalLink, FolderInput, Layers, Smartphone, Terminal } from 'lucide-react';
import type { BuildConfig } from '../types';
import { VERIFIED_ROM_DOWNLOADS } from '../data/romDownloads';

interface PipelineViewProps {
  config: BuildConfig;
  onChangeConfig: (next: BuildConfig) => void;
  onDownloadRepo: () => void;
  isExporting: boolean;
  onOpenMountLab: () => void;
}

const APP_ICON_PATH = '/src/assets/images/droidpod_app_icon_1798142165982.jpg';

export function PipelineView({
  config,
  onChangeConfig,
  onDownloadRepo,
  isExporting,
  onOpenMountLab,
}: PipelineViewProps) {
  const [imgError, setImgError] = useState(false);
  const [copiedCmd, setCopiedCmd] = useState(false);

  const gitPushCommand = `git init && git add . && git commit -m "Initial DroidPod IPA build" && git branch -M main`;

  const handleCopyCommand = async () => {
    try {
      await navigator.clipboard.writeText(gitPushCommand);
      setCopiedCmd(true);
      setTimeout(() => setCopiedCmd(false), 1800);
    } catch {
      // Clipboard blocked in restricted frames
    }
  };

  return (
    <div className="space-y-6">
      <div className="bg-[#111827] border border-slate-800 rounded-xl p-6 flex flex-col lg:flex-row lg:items-center justify-between gap-6">
        <div className="flex items-start gap-5">
          {imgError ? (
            <div className="w-16 h-16 rounded-2xl bg-slate-800 border border-slate-700 flex items-center justify-center shrink-0">
              <Smartphone className="w-7 h-7 text-emerald-400" />
            </div>
          ) : (
            <img
              src={APP_ICON_PATH}
              alt="DroidPod iOS App Icon"
              referrerPolicy="no-referrer"
              onError={() => setImgError(true)}
              className="w-16 h-16 rounded-2xl object-cover border border-slate-700 shrink-0"
            />
          )}

          <div className="space-y-1.5">
            <div className="flex flex-wrap items-center gap-2 text-xs text-slate-400">
              <span>X-Loader Unsigned IPA</span>
              <span aria-hidden="true">·</span>
              <span>MoltenVK 60/120 Hz</span>
              <span aria-hidden="true">·</span>
              <span>ARM64 AOT (No JIT)</span>
            </div>
            <h2 className="text-xl font-semibold text-slate-100 tracking-tight">
              {config.appName} — Clean-Room ARM64 AOT &amp; MoltenVK Pipeline
            </h2>
            <p className="text-sm text-slate-300 max-w-2xl leading-relaxed">
              Builds an unsigned ARM64 IPA linking Khronos <span className="font-mono text-slate-100">MoltenVK.xcframework</span>{' '}
              for 60/120 Hz Vulkan-to-Metal rendering, boots directly into your custom{' '}
              <span className="font-mono text-slate-100">system.erofs</span> Launcher, and includes a
              TWRP + KernelSU/Magisk Recovery Manager plus a Shared iOS Files bridge.
            </p>
          </div>
        </div>

        <div className="flex flex-wrap items-center gap-3 shrink-0">
          <button
            type="button"
            onClick={onOpenMountLab}
            className="px-4 py-2.5 text-sm font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg transition-colors whitespace-nowrap shrink-0 flex items-center gap-2"
          >
            <Layers className="w-4 h-4 text-slate-300" />
            Open Player &amp; Recovery
          </button>
          <button
            type="button"
            onClick={onDownloadRepo}
            disabled={isExporting}
            className="px-4 py-2.5 text-sm font-medium text-white bg-blue-600 hover:bg-blue-500 disabled:opacity-60 rounded-lg transition-colors whitespace-nowrap shrink-0 flex items-center gap-2"
          >
            <Download className="w-4 h-4" />
            {isExporting ? 'Packaging ZIP...' : 'Download GitHub Repo (.zip)'}
          </button>
        </div>
      </div>

      {/* Verified One-Click ROM & Launcher Downloads */}
      <section className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
          <div>
            <h3 className="text-base font-semibold text-slate-100">
              One-Click ROM &amp; Launcher Downloads (iPhone 13 Pro Max Ready)
            </h3>
            <p className="text-xs text-slate-400 mt-1">
              You only need one System image (<span className="font-mono text-slate-200">system.img</span> or{' '}
              <span className="font-mono text-slate-200">system.erofs</span>). Vendor, Boot, and Launcher APK
              are optional. If a download ends in <span className="font-mono text-slate-200">.img.xz</span>,
              unzip it once in Files first.
            </p>
          </div>
        </div>

        <div className="divide-y divide-slate-800/80 border border-slate-800 rounded-xl overflow-hidden">
          {VERIFIED_ROM_DOWNLOADS.map((item) => (
            <div
              key={item.id}
              className="px-4 py-3.5 flex flex-col sm:flex-row sm:items-center justify-between gap-3 bg-[#0B0F17]/40 hover:bg-slate-800/30 transition-colors"
            >
              <div className="min-w-0 space-y-0.5">
                <p className="text-sm font-medium text-slate-100">{item.title}</p>
                <p className="text-xs text-slate-400">
                  {item.subtitle}
                  <span aria-hidden="true"> · </span>
                  <span className="font-mono tabular-nums text-slate-300">{item.sizeLabel}</span>
                </p>
              </div>
              <a
                href={item.url}
                target="_blank"
                rel="noopener noreferrer"
                className={`px-3.5 py-2 text-xs font-medium rounded-lg whitespace-nowrap shrink-0 inline-flex items-center justify-center gap-1.5 transition-colors ${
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

        <p className="text-[11px] text-slate-400 leading-relaxed">
          Honest note: on a non-jailbroken iPhone 13 Pro Max without JIT, stock iOS blocks newly dropped
          APKs from compiling into native code directly on the device. DroidPod inspects your real ROM/APK
          files, stages them cleanly with no manual mounting, and renders its smooth 120 Hz ProMotion shell.
        </p>
      </section>

      <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-stretch">
        <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-5">
          <div>
            <h3 className="text-base font-semibold text-slate-100">IPA Build Target Settings</h3>
            <p className="text-xs text-slate-400 mt-1">
              Applied automatically to XcodeGen project.yml, Info.plist, and build-ipa.yml on export.
            </p>
          </div>

          <div className="space-y-4">
            <label className="block space-y-1.5">
              <span className="text-xs font-medium text-slate-300">iOS App Display Name</span>
              <input
                type="text"
                value={config.appName}
                onChange={(e) => onChangeConfig({ ...config, appName: e.target.value })}
                className="w-full px-3 py-2 text-sm bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
                placeholder="DroidPod"
              />
            </label>

            <label className="block space-y-1.5">
              <span className="text-xs font-medium text-slate-300">Bundle Identifier</span>
              <input
                type="text"
                value={config.bundleId}
                onChange={(e) => onChangeConfig({ ...config, bundleId: e.target.value })}
                className="w-full px-3 py-2 text-sm font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
                placeholder="dev.droidpod.container"
              />
            </label>

            <div className="grid grid-cols-2 gap-4">
              <label className="block space-y-1.5">
                <span className="text-xs font-medium text-slate-300">Deep-Link URL Scheme</span>
                <input
                  type="text"
                  value={config.urlScheme}
                  onChange={(e) =>
                    onChangeConfig({
                      ...config,
                      urlScheme: e.target.value.toLowerCase().replace(/[^a-z0-9]/g, ''),
                    })
                  }
                  className="w-full px-3 py-2 text-sm font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
                  placeholder="droidpod"
                />
              </label>

              <label className="block space-y-1.5">
                <span className="text-xs font-medium text-slate-300">Deployment Target</span>
                <select
                  value={config.minIOSVersion}
                  onChange={(e) =>
                    onChangeConfig({
                      ...config,
                      minIOSVersion: e.target.value as BuildConfig['minIOSVersion'],
                    })
                  }
                  className="w-full px-3 py-2 text-sm font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
                >
                  <option value="15.0">iOS 15.0</option>
                  <option value="16.0">iOS 16.0</option>
                  <option value="17.0">iOS 17.0</option>
                  <option value="18.0">iOS 18.0</option>
                </select>
              </label>
            </div>
          </div>

          <div className="pt-3 border-t border-slate-800 space-y-2 text-xs text-slate-400">
            <div className="flex items-center justify-between">
              <span>Graphics Bridge</span>
              <span className="font-mono text-slate-200">MoltenVK (VK_EXT_metal_surface)</span>
            </div>
            <div className="flex items-center justify-between">
              <span>AOT Manifest Input</span>
              <span className="font-mono text-slate-200">aot-input/ (arm64-v8a)</span>
            </div>
            <div className="flex items-center justify-between">
              <span>Shared iOS Files Path</span>
              <span className="font-mono text-slate-200">Documents/Shared → /mnt/shared</span>
            </div>
          </div>
        </section>

        <section className="lg:col-span-7 bg-[#111827] border border-slate-800 rounded-xl p-6 flex flex-col justify-between space-y-5">
          <div className="space-y-4">
            <div>
              <h3 className="text-base font-semibold text-slate-100">
                GitHub Actions CI AOT &amp; X-Loader Workflow
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                No Apple Developer certificate, jailbreak, or JIT required. Builds clean-room on{' '}
                <span className="font-mono text-slate-200">macos-15-intel</span>.
              </p>
            </div>

            <div className="divide-y divide-slate-800">
              <div className="py-3 flex items-start gap-4">
                <span className="font-mono tabular-nums text-xs font-semibold text-blue-400 pt-0.5">
                  01.
                </span>
                <div className="space-y-0.5">
                  <p className="text-sm font-medium text-slate-100">
                    Scan ARM64 APKs &amp; ELF64 libs at build time
                  </p>
                  <p className="text-xs text-slate-400">
                    <span className="font-mono text-slate-200">scripts/aot_pack.py</span> verifies{' '}
                    <span className="font-mono text-slate-200">arm64-v8a</span> binaries and generates{' '}
                    <span className="font-mono text-slate-200">aot_manifest.json</span>.
                  </p>
                </div>
              </div>

              <div className="py-3 flex items-start gap-4">
                <span className="font-mono tabular-nums text-xs font-semibold text-blue-400 pt-0.5">
                  02.
                </span>
                <div className="space-y-0.5">
                  <p className="text-sm font-medium text-slate-100">
                    Fetch &amp; link Khronos MoltenVK.xcframework
                  </p>
                  <p className="text-xs text-slate-400">
                    Auto-downloads the static iOS slice with automatic direct Apple Metal 60/120 Hz
                    fallback if offline.
                  </p>
                </div>
              </div>

              <div className="py-3 flex items-start gap-4">
                <span className="font-mono tabular-nums text-xs font-semibold text-blue-400 pt-0.5">
                  03.
                </span>
                <div className="space-y-0.5">
                  <p className="text-sm font-medium text-slate-100">
                    Sideload DroidPod-unsigned.ipa via X-Loader
                  </p>
                  <p className="text-xs text-slate-400">
                    Install the unsigned artifact straight from GitHub Actions—no manual extraction.
                  </p>
                </div>
              </div>

              <div className="py-3 flex items-start gap-4">
                <span className="font-mono tabular-nums text-xs font-semibold text-emerald-400 pt-0.5">
                  04.
                </span>
                <div className="space-y-0.5">
                  <p className="text-sm font-medium text-slate-100 flex items-center gap-2">
                    <FolderInput className="w-4 h-4 text-emerald-400" />
                    First launch: select system.erofs from iOS Files
                  </p>
                  <p className="text-xs text-slate-400">
                    Opens straight into the 60/120 Hz Launcher with a floating edge handle for TWRP /
                    KernelSU / Magisk Recovery and the Shared Files bridge.
                  </p>
                </div>
              </div>
            </div>
          </div>

          <div className="bg-[#0B0F17] border border-slate-800 rounded-lg p-3.5 flex items-center justify-between gap-3">
            <div className="flex items-center gap-2.5 min-w-0">
              <Terminal className="w-4 h-4 text-slate-400 shrink-0" />
              <code className="text-xs font-mono text-slate-300 truncate">{gitPushCommand}</code>
            </div>
            <button
              type="button"
              onClick={handleCopyCommand}
              className="px-2.5 py-1.5 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 rounded-md transition-colors whitespace-nowrap shrink-0 flex items-center gap-1.5"
            >
              {copiedCmd ? (
                <>
                  <Check className="w-3.5 h-3.5 text-emerald-400" />
                  Copied
                </>
              ) : (
                <>
                  <Copy className="w-3.5 h-3.5" />
                  Copy
                </>
              )}
            </button>
          </div>
        </section>
      </div>
    </div>
  );
}
