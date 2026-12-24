export function renderWebClipIconBase64(appName: string, accentColor: string): string {
  const canvas = document.createElement('canvas');
  canvas.width = 180;
  canvas.height = 180;
  const ctx = canvas.getContext('2d');
  if (!ctx) return '';

  ctx.fillStyle = accentColor;
  ctx.fillRect(0, 0, 180, 180);

  const grad = ctx.createLinearGradient(0, 0, 180, 180);
  grad.addColorStop(0, 'rgba(255,255,255,0.18)');
  grad.addColorStop(1, 'rgba(0,0,0,0.22)');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, 180, 180);

  const glyph = (appName.trim().charAt(0) || 'D').toUpperCase();
  ctx.fillStyle = '#FFFFFF';
  ctx.font = '700 84px "Plus Jakarta Sans", system-ui, sans-serif';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  ctx.fillText(glyph, 90, 94);

  const dataUrl = canvas.toDataURL('image/png');
  return dataUrl.split(',')[1] || '';
}

export function buildWebClipXmlPreview(params: {
  appName: string;
  packageName: string;
  urlScheme: string;
  hasIcon: boolean;
}): string {
  const launchUrl = `${params.urlScheme}://launch?pkg=${params.packageName}`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>PayloadContent</key>
    <array>
        <dict>
            <key>FullScreen</key>
            <true/>${params.hasIcon ? '\n            <key>Icon</key>\n            <data><!-- 180x180 Base64 PNG Icon Attached --></data>' : ''}
            <key>IgnoreManifestScope</key>
            <true/>
            <key>IsRemovable</key>
            <true/>
            <key>Label</key>
            <string>${params.appName}</string>
            <key>PayloadIdentifier</key>
            <string>dev.droidpod.webclip.${params.packageName}</string>
            <key>PayloadType</key>
            <string>com.apple.webClip.managed</string>
            <key>PayloadVersion</key>
            <integer>1</integer>
            <key>Precomposed</key>
            <true/>
            <key>URL</key>
            <string>${launchUrl}</string>
        </dict>
    </array>
    <key>PayloadDisplayName</key>
    <string>DroidPod · ${params.appName}</string>
    <key>PayloadType</key>
    <string>Configuration</string>
    <key>PayloadVersion</key>
    <integer>1</integer>
</dict>
</plist>`;
}
