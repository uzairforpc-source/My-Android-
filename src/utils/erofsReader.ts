import type { ErofsSuperblock } from '../types';

const EROFS_SUPER_OFFSET = 1024;
const EROFS_SUPER_MAGIC_V1 = 0xe0f5e1e2;

export async function parseErofsFile(file: File): Promise<ErofsSuperblock> {
  const headerSlice = file.slice(0, EROFS_SUPER_OFFSET + 128);
  const buffer = await headerSlice.arrayBuffer();

  if (buffer.byteLength < EROFS_SUPER_OFFSET + 96) {
    throw new Error('File is smaller than 1,120 bytes and cannot contain an EROFS superblock.');
  }

  const view = new DataView(buffer, EROFS_SUPER_OFFSET, 128);
  const bytes = new Uint8Array(buffer, EROFS_SUPER_OFFSET, 128);

  const magic = view.getUint32(0, true);
  const magicHex = `0x${magic.toString(16).toUpperCase().padStart(8, '0')}`;

  if (magic !== EROFS_SUPER_MAGIC_V1) {
    throw new Error(
      `Invalid EROFS magic ${magicHex} at offset 1024 (expected 0xE0F5E1E2). Select an uncompressed or standard EROFS system image.`
    );
  }

  const featureCompat = view.getUint32(8, true);
  const blkszbits = bytes[12];
  const blockSize = blkszbits >= 9 && blkszbits <= 20 ? 1 << blkszbits : 4096;
  const inodesLow = view.getUint32(16, true);
  const inodesHigh = view.getUint32(20, true);
  const totalInodes = inodesHigh * 0x100000000 + inodesLow;
  const totalBlocks = view.getUint32(36, true);
  const featureIncompat = view.getUint32(80, true);

  const uuidBytes = Array.from(bytes.slice(48, 64)).map((b) =>
    b.toString(16).padStart(2, '0')
  );
  const uuid = [
    uuidBytes.slice(0, 4).join(''),
    uuidBytes.slice(4, 6).join(''),
    uuidBytes.slice(6, 8).join(''),
    uuidBytes.slice(8, 10).join(''),
    uuidBytes.slice(10, 16).join(''),
  ].join('-');

  const volumeBytes = bytes.slice(64, 80);
  const zeroIdx = volumeBytes.indexOf(0);
  const decodedVolume = new TextDecoder()
    .decode(zeroIdx >= 0 ? volumeBytes.slice(0, zeroIdx) : volumeBytes)
    .trim();

  return {
    valid: true,
    fileName: file.name,
    fileSizeBytes: file.size,
    magicHex,
    blockSize,
    totalBlocks,
    totalInodes,
    volumeName: decodedVolume || 'system',
    uuid,
    featureCompatHex: `0x${featureCompat.toString(16).toUpperCase().padStart(8, '0')}`,
    featureIncompatHex: `0x${featureIncompat.toString(16).toUpperCase().padStart(8, '0')}`,
    isSample: false,
  };
}

export function createSampleErofsProfile(): ErofsSuperblock {
  return {
    valid: true,
    fileName: 'system.erofs (Twoyi Android 14 Profile)',
    fileSizeBytes: 1_184_890_880,
    magicHex: '0xE0F5E1E2',
    blockSize: 4096,
    totalBlocks: 289280,
    totalInodes: 14820,
    volumeName: 'twoyi_system',
    uuid: '7f42a9c1-8b3d-4e1a-9f50-22b4e8d9103c',
    featureCompatHex: '0x00000003',
    featureIncompatHex: '0x0000000F',
    isSample: true,
  };
}
