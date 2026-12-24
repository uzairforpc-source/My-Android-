import { useEffect, useMemo, useState } from 'react';
import { Check, Copy, FileCode2, Search } from 'lucide-react';
import type { RepoFileEntry } from '../types';

export function SourceBrowserView() {
  const [files, setFiles] = useState<RepoFileEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [selectedPath, setSelectedPath] = useState<string>('');
  const [query, setQuery] = useState('');
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    let active = true;
    setLoading(true);
    fetch('/api/repo-files')
      .then((r) => {
        if (!r.ok) throw new Error('Failed to load repository files');
        return r.json();
      })
      .then((data: { files: RepoFileEntry[] }) => {
        if (!active) return;
        setFiles(data.files);
        if (data.files.length > 0) {
          const preferred =
            data.files.find((f) => f.path.endsWith('build-ipa.yml')) || data.files[0];
          setSelectedPath(preferred.path);
        }
      })
      .catch((err) => {
        if (!active) return;
        setError(err instanceof Error ? err.message : 'Unable to fetch files');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, []);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return files;
    return files.filter((f) => f.path.toLowerCase().includes(q));
  }, [files, query]);

  const activeFile = files.find((f) => f.path === selectedPath) || filtered[0];

  const handleCopy = async () => {
    if (!activeFile) return;
    try {
      await navigator.clipboard.writeText(activeFile.content);
      setCopied(true);
      setTimeout(() => setCopied(false), 1800);
    } catch {
      // Clipboard blocked
    }
  };

  if (loading) {
    return (
      <div className="bg-[#111827] border border-slate-800 rounded-xl p-6 space-y-3">
        <div className="h-5 w-48 bg-slate-800 rounded" />
        <div className="h-64 w-full bg-slate-800/60 rounded" />
      </div>
    );
  }

  if (error) {
    return (
      <div className="bg-[#111827] border border-red-900/60 rounded-xl p-6 text-sm text-red-300">
        {error}
      </div>
    );
  }

  return (
    <div className="grid grid-cols-1 lg:grid-cols-12 gap-6 items-start">
      <aside className="lg:col-span-4 bg-[#111827] border border-slate-800 rounded-xl p-4 space-y-3">
        <div className="relative">
          <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Filter repository files..."
            className="w-full pl-8 pr-3 py-2 text-xs bg-[#0B0F17] border border-slate-700 rounded-lg text-slate-100 focus:outline-none focus:border-blue-500"
          />
        </div>

        <div className="divide-y divide-slate-800/80 max-h-[540px] overflow-y-auto">
          {filtered.map((file) => {
            const isSelected = activeFile?.path === file.path;
            return (
              <button
                key={file.path}
                type="button"
                onClick={() => setSelectedPath(file.path)}
                className={`w-full px-3 py-2.5 text-left flex items-center justify-between gap-2 transition-colors rounded-md ${
                  isSelected
                    ? 'bg-blue-600/15 text-blue-200'
                    : 'text-slate-300 hover:bg-slate-800/50'
                }`}
              >
                <span className="text-xs font-mono truncate">{file.path}</span>
                <span className="text-[11px] font-mono tabular-nums text-slate-500 shrink-0">
                  {file.sizeBytes} B
                </span>
              </button>
            );
          })}
        </div>
      </aside>

      <section className="lg:col-span-8 bg-[#111827] border border-slate-800 rounded-xl p-5 space-y-4">
        {activeFile ? (
          <>
            <div className="flex items-center justify-between gap-4 pb-3 border-b border-slate-800">
              <div className="flex items-center gap-2.5 min-w-0">
                <FileCode2 className="w-4 h-4 text-blue-400 shrink-0" />
                <span className="text-sm font-mono text-slate-100 truncate">{activeFile.path}</span>
              </div>
              <button
                type="button"
                onClick={handleCopy}
                className="px-3 py-1.5 text-xs font-medium text-slate-200 bg-slate-800 hover:bg-slate-700 rounded-lg transition-colors flex items-center gap-1.5 whitespace-nowrap shrink-0"
              >
                {copied ? (
                  <>
                    <Check className="w-3.5 h-3.5 text-emerald-400" />
                    Copied
                  </>
                ) : (
                  <>
                    <Copy className="w-3.5 h-3.5" />
                    Copy File
                  </>
                )}
              </button>
            </div>

            <pre className="p-4 rounded-lg bg-[#0B0F17] border border-slate-800 text-xs font-mono text-slate-300 overflow-x-auto max-h-[540px] leading-relaxed">
              {activeFile.content}
            </pre>
          </>
        ) : (
          <p className="text-sm text-slate-400">No files matched your filter.</p>
        )}
      </section>
    </div>
  );
}
