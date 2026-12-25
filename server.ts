import express from 'express';
import fs from 'fs';
import path from 'path';
import crypto from 'crypto';
import JSZip from 'jszip';

const app = express();
const PORT = Number(process.env.PORT) || 3000;
const ROOT_DIR = process.cwd();

app.use(express.json({ limit: '4mb' }));

interface RepoFileEntry {
  path: string;
  language: string;
  sizeBytes: number;
  content: string;
}

const TEXT_EXTENSIONS = new Set([
  '.swift',
  '.c',
  '.h',
  '.m',
  '.mm',
  '.yml',
  '.yaml',
  '.plist',
  '.json',
  '.md',
  '.py',
]);

function detectLanguage(filePath: string): string {
  const ext = path.extname(filePath).toLowerCase();
  if (ext === '.swift') return 'swift';
  if (ext === '.c' || ext === '.h' || ext === '.m' || ext === '.mm') return 'c';
  if (ext === '.py') return 'python';
  if (ext === '.yml' || ext === '.yaml') return 'yaml';
  if (ext === '.plist') return 'xml';
  if (ext === '.json') return 'json';
  if (ext === '.md') return 'markdown';
  return 'text';
}

async function collectRepoFiles(relDir: string, out: RepoFileEntry[]): Promise<void> {
  const absDir = path.join(ROOT_DIR, relDir);
  if (!fs.existsSync(absDir)) return;

  const entries = await fs.promises.readdir(absDir, { withFileTypes: true });
  for (const entry of entries) {
    if (entry.name === 'DerivedData' || entry.name === '.DS_Store') continue;
    const childRel = relDir ? path.posix.join(relDir, entry.name) : entry.name;
    const childAbs = path.join(ROOT_DIR, childRel);

    if (entry.isDirectory()) {
      await collectRepoFiles(childRel, out);
    } else if (entry.isFile() && TEXT_EXTENSIONS.has(path.extname(entry.name).toLowerCase())) {
      const content = await fs.promises.readFile(childAbs, 'utf8');
      out.push({
        path: childRel,
        language: detectLanguage(childRel),
        sizeBytes: Buffer.byteLength(content, 'utf8'),
        content,
      });
    }
  }
}

function sanitizeIdentifier(value: unknown, fallback: string): string {
  if (typeof value !== 'string') return fallback;
  const cleaned = value.trim().replace(/[^a-zA-Z0-9.-]/g, '');
  return cleaned.length >= 3 ? cleaned : fallback;
}

function sanitizeScheme(value: unknown, fallback: string): string {
  if (typeof value !== 'string') return fallback;
  const cleaned = value.trim().toLowerCase().replace(/[^a-z0-9]/g, '');
  return cleaned.length >= 2 ? cleaned : fallback;
}

function sanitizeAppName(value: unknown, fallback: string): string {
  if (typeof value !== 'string') return fallback;
  const cleaned = value.trim().replace(/[^a-zA-Z0-9 _-]/g, '');
  return cleaned.length >= 2 ? cleaned : fallback;
}

function xmlEscape(input: string): string {
  return input
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

function applyBuildCustomization(
  filePath: string,
  content: string,
  config: { appName: string; bundleId: string; urlScheme: string; minIOSVersion: string }
): string {
  let updated = content;
  if (
    filePath === 'ios/project.yml' ||
    filePath === '.github/workflows/build-ipa.yml' ||
    filePath === 'ios/DroidPod/Info.plist' ||
    filePath === 'ios/DroidPod/Core/Runtime/AndroidVMHost.swift' ||
    filePath === 'ios/DroidPod/Core/WebClip/WebClipServer.swift'
  ) {
    updated = updated
      .replace(/dev\.droidpod\.container/g, config.bundleId)
      .replace(/dev\.droidpod/g, config.bundleId.split('.').slice(0, 2).join('.') || 'dev.droidpod')
      .replace(/droidpod:\/\//g, `${config.urlScheme}://`)
      .replace(/<string>droidpod<\/string>/g, `<string>${xmlEscape(config.urlScheme)}</string>`)
      .replace(/case "droidpod"/g, `case "${config.urlScheme}"`)
      .replace(/url\.scheme == "droidpod"/g, `url.scheme == "${config.urlScheme}"`)
      .replace(/<string>DroidPod<\/string>/g, `<string>${xmlEscape(config.appName)}</string>`)
      .replace(/iOS: "16\.0"/g, `iOS: "${config.minIOSVersion}"`)
      .replace(/deploymentTarget: "16\.0"/g, `deploymentTarget: "${config.minIOSVersion}"`);
  }
  return updated;
}

app.get('/api/repo-files', async (_req, res) => {
  try {
    const files: RepoFileEntry[] = [];
    await collectRepoFiles('.github', files);
    await collectRepoFiles('scripts', files);
    await collectRepoFiles('ios', files);
    const readmePath = path.join(ROOT_DIR, 'README.md');
    if (fs.existsSync(readmePath)) {
      const content = await fs.promises.readFile(readmePath, 'utf8');
      files.push({
        path: 'README.md',
        language: 'markdown',
        sizeBytes: Buffer.byteLength(content, 'utf8'),
        content,
      });
    }
    files.sort((a, b) => a.path.localeCompare(b.path));
    res.json({ files });
  } catch (err) {
    console.error('Failed to read repo files:', err);
    res.status(500).json({ error: 'Unable to enumerate repository files' });
  }
});

app.post('/api/export-repo', async (req, res) => {
  try {
    const appName = sanitizeAppName(req.body?.appName, 'DroidPod');
    const bundleId = sanitizeIdentifier(req.body?.bundleId, 'dev.droidpod.container');
    const urlScheme = sanitizeScheme(req.body?.urlScheme, 'droidpod');
    const allowedIOS = ['15.0', '16.0', '17.0', '18.0'];
    const minIOSVersion = allowedIOS.includes(req.body?.minIOSVersion)
      ? req.body.minIOSVersion
      : '16.0';

    const files: RepoFileEntry[] = [];
    await collectRepoFiles('.github', files);
    await collectRepoFiles('scripts', files);
    await collectRepoFiles('ios', files);

    const readmePath = path.join(ROOT_DIR, 'README.md');
    if (fs.existsSync(readmePath)) {
      const content = await fs.promises.readFile(readmePath, 'utf8');
      files.push({
        path: 'README.md',
        language: 'markdown',
        sizeBytes: Buffer.byteLength(content, 'utf8'),
        content,
      });
    }

    const zip = new JSZip();
    for (const file of files) {
      const customized = applyBuildCustomization(file.path, file.content, {
        appName,
        bundleId,
        urlScheme,
        minIOSVersion,
      });
      zip.file(file.path, customized);
    }

    const iconRel = 'src/assets/images/droidpod_app_icon_1798142165982.jpg';
    const iconAbs = path.join(ROOT_DIR, iconRel);
    if (fs.existsSync(iconAbs)) {
      const iconBuf = await fs.promises.readFile(iconAbs);
      zip.file(iconRel, iconBuf);
    }

    const archive = await zip.generateAsync({
      type: 'nodebuffer',
      compression: 'DEFLATE',
      compressionOptions: { level: 6 },
    });

    res.setHeader('Content-Type', 'application/zip');
    res.setHeader('Content-Disposition', `attachment; filename="${appName}-GitHub-Repo.zip"`);
    res.send(archive);
  } catch (err) {
    console.error('Failed to export repo zip:', err);
    res.status(500).json({ error: 'Failed to package GitHub repository archive' });
  }
});

app.post('/api/webclip', (req, res) => {
  const label = sanitizeAppName(req.body?.appName, 'Android App');
  const pkg = sanitizeIdentifier(req.body?.packageName, 'com.android.settings');
  const scheme = sanitizeScheme(req.body?.urlScheme, 'droidpod');
  const iconBase64 = typeof req.body?.iconBase64 === 'string' ? req.body.iconBase64.replace(/[^A-Za-z0-9+/=]/g, '') : '';

  const clipUUID = crypto.randomUUID().toUpperCase();
  const rootUUID = crypto.randomUUID().toUpperCase();
  const launchURL = `${scheme}://launch?pkg=${pkg}`;

  const iconBlock = iconBase64
    ? `\n            <key>Icon</key>\n            <data>${iconBase64}</data>`
    : '';

  const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>PayloadContent</key>
    <array>
        <dict>
            <key>FullScreen</key>
            <true/>${iconBlock}
            <key>IgnoreManifestScope</key>
            <true/>
            <key>IsRemovable</key>
            <true/>
            <key>Label</key>
            <string>${xmlEscape(label)}</string>
            <key>PayloadDescription</key>
            <string>Launches ${xmlEscape(label)} inside DroidPod</string>
            <key>PayloadDisplayName</key>
            <string>${xmlEscape(label)} Shortcut</string>
            <key>PayloadIdentifier</key>
            <string>dev.droidpod.webclip.${xmlEscape(pkg)}</string>
            <key>PayloadType</key>
            <string>com.apple.webClip.managed</string>
            <key>PayloadUUID</key>
            <string>${clipUUID}</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
            <key>Precomposed</key>
            <true/>
            <key>URL</key>
            <string>${xmlEscape(launchURL)}</string>
        </dict>
    </array>
    <key>PayloadDescription</key>
    <string>Adds an iOS Home Screen shortcut for ${xmlEscape(label)} (${xmlEscape(pkg)})</string>
    <key>PayloadDisplayName</key>
    <string>DroidPod · ${xmlEscape(label)}</string>
    <key>PayloadIdentifier</key>
    <string>dev.droidpod.profile.${xmlEscape(pkg)}</string>
    <key>PayloadOrganization</key>
    <string>DroidPod</string>
    <key>PayloadType</key>
    <string>Configuration</string>
    <key>PayloadUUID</key>
    <string>${rootUUID}</string>
    <key>PayloadVersion</key>
    <integer>1</integer>
</dict>
</plist>
`;

  res.setHeader('Content-Type', 'application/x-apple-aspen-config');
  res.setHeader('Content-Disposition', `attachment; filename="${pkg}.mobileconfig"`);
  res.send(plist);
});

async function startServer() {
  if (process.env.NODE_ENV === 'production') {
    const distDir = path.join(ROOT_DIR, 'dist');
    app.use(express.static(distDir));
    app.get('*', (_req, res) => {
      res.sendFile(path.join(distDir, 'index.html'));
    });
  } else {
    const { createServer: createViteServer } = await import('vite');
    const vite = await createViteServer({
      server: {
        middlewareMode: true,
        hmr: false,
        ws: false,
        watch: null,
      },
      appType: 'spa',
    });

    app.get('/@vite/client', async (_req, res, next) => {
      try {
        const result = await vite.transformRequest('/@vite/client');
        if (!result) return next();
        const patched = result.code.replace(
          'transport.connect(createHMRHandler(handleMessage));',
          '/* HMR WebSocket disabled in single-port middleware mode */'
        );
        res.setHeader('Content-Type', 'application/javascript; charset=utf-8');
        res.setHeader('Cache-Control', 'no-cache');
        res.send(patched);
      } catch (err) {
        next(err);
      }
    });

    app.use(vite.middlewares);
  }

  app.listen(PORT, '0.0.0.0', () => {
    console.log(`DroidPod Studio server listening on http://0.0.0.0:${PORT}`);
  });
}

startServer();
