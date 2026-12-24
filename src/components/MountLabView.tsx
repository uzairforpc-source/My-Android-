import { useRef, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  FilePlus2,
  FolderOpen,
  HardDrive,
  Lock,
  RotateCcw,
  Trash2,
  Unlock,
} from 'lucide-react';
import type { ErofsSuperblock, MountMode, OverlayDelta } from '../types';
import { createSampleErofsProfile, parseErofsFile } from '../utils/erofsReader';

interface MountLabViewProps {
  superblock: ErofsSuperblock | null;
  onSetSuperblock: (sb: ErofsSuperblock | null) => void;
  mountMode: MountMode;
  onSetMountMode: (mode: MountMode) => void;
  deltas: OverlayDelta[];
  onSetDeltas: (deltas: OverlayDelta[]) => void;
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  const units = ['KB', 'MB', 'GB'];
  let val = bytes / 1024;
  let idx = 0;
  while (val >= 1024 && idx < units.length - 1) {
    val /= 1024;
    idx += 1;
  }
  return `${val.toFixed(2)} ${units[idx]}`;
}

export function MountLabView({
  superblock,
  onSetSuperblock,
  mountMode,
  onSetMountMode,
  deltas,
  onSetDeltas,
}: MountLabViewProps) {
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const [parseError, setParseError] = useState<string | null>(null);
  const [targetPath, setTargetPath] = useState('/system/etc/hosts');
  const [fileContent, setFileContent] = useState(
    '127.0.0.1 localhost\n::1 ip6-localhost\n0.0.0.0 telemetry.example\n'
  );
  const [feedback, setFeedback] = useState<string | null>(null);

  const handleFileSelected = async (file: File | undefined) => {
    if (!file) return;
    setParseError(null);
    setFeedback(null);
    try {
      const parsed = await parseErofsFile(file);
      onSetSuperblock(parsed);
      onSetMountMode('mounted_ro');
      setFeedback(`Verified 0xE0F5E1E2 superblock for ${file.name} and mounted R/O.`);
    } catch (err) {
      setParseError(err instanceof Error ? err.message : 'Unable to parse EROFS header.');
    }
  };

  const handleLoadSample = () => {
    setParseError(null);
    onSetSuperblock(createSampleErofsProfile());
    onSetMountMode('mounted_ro');
    setFeedback('Loaded sample Twoyi Android 14 system.erofs profile and mounted R/O.');
  };

  const handleWriteOverlay = () => {
    if (!superblock) {
      setFeedback('Select a system.erofs image first.');
      return;
    }
    if (mountMode !== 'mounted_rw') {
      setFeedback('System is read-only or unmounted. Click "Remount R/W" first.');
      return;
    }
    const normalized = targetPath.startsWith('/') ? targetPath : `/${targetPath}`;
    const existingIdx = deltas.findIndex((d) => d.path === normalized);
    const nextEntry: OverlayDelta = {
      id: `${normalized}-${Date.now()}`,
      path: normalized,
      action: existingIdx >= 0 ? 'MODIFIED' : 'ADDED',
      sizeBytes: new TextEncoder().encode(fileContent).length,
      content: fileContent,
      updatedAt: new Date().toLocaleTimeString(),
    };
    const next = [...deltas.filter((d) => d.path !== normalized), nextEntry];
    onSetDeltas(next);
    setFeedback(`Wrote ${normalized} to OverlayFS upper layer (base system.erofs untouched).`);
  };

  const handleWhiteoutDelete = () => {
    if (!superblock) {
      setFeedback('Select a system.erofs image first.');
      return;
    }
    if (mountMode !== 'mounted_rw') {
      setFeedback('System is read-only or unmounted. Click "Remount R/W" first.');
      return;
    }
    const normalized = targetPath.startsWith('/') ? targetPath : `/${targetPath}`;
    const nextEntry: OverlayDelta = {
      id: `${normalized}-${Date.now()}`,
      path: normalized,
      action: 'WHITEOUT',
      sizeBytes: 0,
      updatedAt: new Date().toLocaleTimeString(),
    };
    onSetDeltas([...deltas.filter((d) => d.path !== normalized), nextEntry]);
    setFeedback(`Created OverlayFS whiteout (.wh) hiding ${normalized}.`);
  };

  const mountStatusMeta = {
    unmounted: {
      label: 'Unmounted',
      color: 'text-red-400',
      icon: AlertTriangle,
    },
    mounted_ro: {
      label: 'Mounted Read-Only (EROFS Lower)',
      color: 'text-emerald-400',
      icon: Lock,
    },
    mounted_rw: {
      label: 'Mounted R/W (OverlayFS Upper Active)',
      color: 'text-amber-400',
      icon: Unlock,
    },
  }[mountMode];

  const MountIcon = mountStatusMeta.icon;

  return (
    <div className="space-y-6">
      <div className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-5">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-4">
          <div>
            <h2 className="text-lg font-semibold text-slate-100">
              First-Launch system.erofs Picker & EROFS Validator
            </h2>
            <p className="text-sm text-slate-400 mt-1">
              Drop your real <span className="font-mono text-slate-200">system.erofs</span> file
              here to verify its <span className="font-mono text-slate-200">0xE0F5E1E2</span>{' '}
              superblock locally in your browser (nothing is uploaded).
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-3 shrink-0">
            <input
              ref={fileInputRef}
              type="file"
              accept=".erofs,.img,application/octet-stream"
              className="hidden"
              onChange={(e) => handleFileSelected(e.target.files?.[0])}
            />
            <button
              type="button"
              onClick={handleLoadSample}
              className="px-3.5 py-2 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 border border-slate-700 rounded-lg transition-colors whitespace-nowrap shrink-0"
            >
              Load Sample EROFS
            </button>
            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              className="px-4 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg transition-colors whitespace-nowrap shrink-0 flex items-center gap-2"
            >
              <FolderOpen className="w-4 h-4" />
              Select system.erofs
            </button>
          </div>
        </div>

        {parseError && (
          <div className="p-4 rounded-lg bg-red-950/40 border border-red-900/70 text-sm text-red-300 flex items-start gap-3">
            <AlertTriangle className="w-4 h-4 text-red-400 shrink-0 mt-0.5" />
            <span>{parseError}</span>
          </div>
        )}

        {superblock ? (
          <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-6 gap-4 pt-2 border-t border-slate-800">
            <div>
              <p className="text-xs text-slate-400">Image File</p>
              <p className="text-sm font-mono text-slate-100 truncate mt-1" title={superblock.fileName}>
                {superblock.fileName}
              </p>
            </div>
            <div>
              <p className="text-xs text-slate-400">Superblock Magic</p>
              <p className="text-sm font-mono tabular-nums text-emerald-400 mt-1">
                {superblock.magicHex}
              </p>
            </div>
            <div>
              <p className="text-xs text-slate-400">Volume Name</p>
              <p className="text-sm font-mono text-slate-100 mt-1">{superblock.volumeName}</p>
            </div>
            <div>
              <p className="text-xs text-slate-400">Block Size</p>
              <p className="text-sm font-mono tabular-nums text-slate-100 mt-1">
                {superblock.blockSize.toLocaleString()} B
              </p>
            </div>
            <div>
              <p className="text-xs text-slate-400">Total Blocks / Inodes</p>
              <p className="text-sm font-mono tabular-nums text-slate-100 mt-1">
                {superblock.totalBlocks.toLocaleString()} / {superblock.totalInodes.toLocaleString()}
              </p>
            </div>
            <div>
              <p className="text-xs text-slate-400">File Size</p>
              <p className="text-sm font-mono tabular-nums text-slate-100 mt-1">
                {formatBytes(superblock.fileSizeBytes)}
              </p>
            </div>
          </div>
        ) : (
          <div className="py-8 text-center border border-dashed border-slate-700 rounded-lg">
            <HardDrive className="w-7 h-7 text-slate-500 mx-auto mb-2" />
            <p className="text-sm text-slate-300">
              No <span className="font-mono">system.erofs</span> image selected yet
            </p>
            <p className="text-xs text-slate-400 mt-1">
              Select your Twoyi <span className="font-mono">system.erofs</span> file or load the
              sample profile to test OverlayFS unmount and remount controls.
            </p>
          </div>
        )}
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
        <section className="lg:col-span-5 bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-5">
          <div className="space-y-1">
            <div className="flex items-center gap-2">
              <MountIcon className={`w-4 h-4 ${mountStatusMeta.color}`} />
              <span className={`text-sm font-medium ${mountStatusMeta.color}`}>
                {mountStatusMeta.label}
              </span>
            </div>
            <h3 className="text-base font-semibold text-slate-100 pt-1">
              System Partition Mount Controls
            </h3>
            <p className="text-xs text-slate-400">
              Matches the native Swift <span className="font-mono">OverlayFSManager</span> state
              machine inside DroidPod.
            </p>
          </div>

          <div className="grid grid-cols-3 gap-2.5">
            <button
              type="button"
              disabled={!superblock}
              onClick={() => {
                onSetMountMode('unmounted');
                setFeedback('Unmounted /system cleanly.');
              }}
              className={`px-3 py-2 text-xs font-medium rounded-lg border transition-colors whitespace-nowrap ${
                mountMode === 'unmounted'
                  ? 'bg-red-950/60 border-red-700 text-red-200'
                  : 'bg-slate-800 border-slate-700 text-slate-200 hover:bg-slate-700 disabled:opacity-40'
              }`}
            >
              Unmount
            </button>
            <button
              type="button"
              disabled={!superblock}
              onClick={() => {
                onSetMountMode('mounted_rw');
                setFeedback('Remounted /system R/W via OverlayFS upperdir.');
              }}
              className={`px-3 py-2 text-xs font-medium rounded-lg border transition-colors whitespace-nowrap ${
                mountMode === 'mounted_rw'
                  ? 'bg-amber-950/60 border-amber-700 text-amber-200'
                  : 'bg-blue-600 border-blue-500 text-white hover:bg-blue-500 disabled:opacity-40'
              }`}
            >
              Remount R/W
            </button>
            <button
              type="button"
              disabled={!superblock}
              onClick={() => {
                onSetMountMode('mounted_ro');
                setFeedback('Remounted /system R/O (upper layer locked).');
              }}
              className={`px-3 py-2 text-xs font-medium rounded-lg border transition-colors whitespace-nowrap ${
                mountMode === 'mounted_ro'
                  ? 'bg-emerald-950/60 border-emerald-700 text-emerald-200'
                  : 'bg-slate-800 border-slate-700 text-slate-200 hover:bg-slate-700 disabled:opacity-40'
              }`}
            >
              Remount R/O
            </button>
          </div>

          <div className="space-y-3 pt-2 border-t border-slate-800">
            <label className="block space-y-1.5">
              <span className="text-xs font-medium text-slate-300">Target Path Inside /system</span>
              <input
                type="text"
                value={targetPath}
                onChange={(e) => setTargetPath(e.target.value)}
                className="w-full px-3 py-2 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
              />
            </label>

            <label className="block space-y-1.5">
              <span className="text-xs font-medium text-slate-300">File Content (Upper Layer)</span>
              <textarea
                rows={4}
                value={fileContent}
                onChange={(e) => setFileContent(e.target.value)}
                className="w-full px-3 py-2 text-xs font-mono bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
              />
            </label>

            <div className="flex items-center gap-2.5">
              <button
                type="button"
                onClick={handleWriteOverlay}
                className="flex-1 px-3 py-2 text-xs font-medium text-white bg-blue-600 hover:bg-blue-500 rounded-lg transition-colors flex items-center justify-center gap-1.5 whitespace-nowrap"
              >
                <FilePlus2 className="w-3.5 h-3.5" />
                Write to Upper Layer
              </button>
              <button
                type="button"
                onClick={handleWhiteoutDelete}
                className="px-3 py-2 text-xs font-medium text-red-200 bg-red-950/60 hover:bg-red-900/70 border border-red-800 rounded-lg transition-colors flex items-center gap-1.5 whitespace-nowrap"
              >
                <Trash2 className="w-3.5 h-3.5" />
                Whiteout Delete
              </button>
            </div>
          </div>

          {feedback && (
            <div className="p-3 rounded-lg bg-[#0B0F17] border border-slate-800 text-xs text-slate-300 flex items-center gap-2">
              <CheckCircle2 className="w-4 h-4 text-blue-400 shrink-0" />
              <span>{feedback}</span>
            </div>
          )}
        </section>

        <section className="lg:col-span-7 bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-4">
          <div className="flex items-center justify-between gap-4">
            <div>
              <h3 className="text-base font-semibold text-slate-100">
                OverlayFS Upper Layer Deltas ({deltas.length})
              </h3>
              <p className="text-xs text-slate-400 mt-0.5">
                All system modifications live in <span className="font-mono">OverlayFS/upper</span>{' '}
                and can be reverted instantaneously.
              </p>
            </div>

            <button
              type="button"
              onClick={() => {
                onSetDeltas([]);
                setFeedback('Reset OverlayFS upper layer to clean system.erofs state.');
              }}
              disabled={deltas.length === 0}
              className="px-3 py-1.5 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 disabled:opacity-40 border border-slate-700 rounded-lg transition-colors flex items-center gap-1.5 whitespace-nowrap shrink-0"
            >
              <RotateCcw className="w-3.5 h-3.5" />
              Reset Overlay
            </button>
          </div>

          {deltas.length === 0 ? (
            <div className="py-12 text-center border border-slate-800 rounded-lg bg-[#0B0F17]">
              <p className="text-sm text-slate-300">OverlayFS upper layer is clean</p>
              <p className="text-xs text-slate-400 mt-1">
                Remount <span className="font-mono">/system</span> as R/W and write or whiteout a
                file to preview live OverlayFS deltas.
              </p>
            </div>
          ) : (
            <div className="overflow-x-auto border border-slate-800 rounded-lg">
              <table className="w-full text-left border-collapse">
                <thead>
                  <tr className="border-b border-slate-800 bg-[#0B0F17] text-xs text-slate-400">
                    <th className="py-2.5 px-3 font-medium">Operation</th>
                    <th className="py-2.5 px-3 font-medium">System Path</th>
                    <th className="py-2.5 px-3 font-medium text-right">Size</th>
                    <th className="py-2.5 px-3 font-medium text-right">Time</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slate-800 text-xs">
                  {deltas.map((delta) => (
                    <tr key={delta.id} className="hover:bg-slate-800/40">
                      <td className="py-2.5 px-3 font-mono font-semibold whitespace-nowrap">
                        <span
                          className={
                            delta.action === 'WHITEOUT'
                              ? 'text-red-400'
                              : delta.action === 'ADDED'
                                ? 'text-emerald-400'
                                : 'text-amber-400'
                          }
                        >
                          {delta.action}
                        </span>
                      </td>
                      <td className="py-2.5 px-3 font-mono text-slate-200">{delta.path}</td>
                      <td className="py-2.5 px-3 font-mono tabular-nums text-slate-300 text-right whitespace-nowrap">
                        {delta.sizeBytes} B
                      </td>
                      <td className="py-2.5 px-3 font-mono tabular-nums text-slate-400 text-right whitespace-nowrap">
                        {delta.updatedAt}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </section>
      </div>
    </div>
  );
}
