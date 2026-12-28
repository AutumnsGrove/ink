/**
 * Naming a picked photo for the vault (D119): the media types sync stores (D101), the 64 MiB cap, and
 * the path convention `attachments/YYYY/MM/<name>.<ext>` with a unique name against the live attachments.
 * Pure: the caller passes the clock and the existing paths.
 */
import { foldPath } from './paths';

/** The same cap the server enforces for one blob (sync.MaxBlobBytes, D101). */
export const MAX_ATTACHMENT_BYTES = 64 << 20;

const EXT_BY_TYPE: Record<string, string> = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/gif': 'gif',
  'image/webp': 'webp',
};

const TYPE_BY_EXT: Record<string, string> = {
  png: 'image/png',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  gif: 'image/gif',
  webp: 'image/webp',
};

/** The media type for a picked image file: the browser's type when allowed, else the extension. */
export function imageMediaType(name: string, type: string): string | null {
  const t = type.toLowerCase();
  if (EXT_BY_TYPE[t]) return t;
  const ext = (name.split('.').pop() ?? '').toLowerCase();
  return TYPE_BY_EXT[ext] ?? null;
}

/** A safe vault filename stem from an uploaded name: letters, numbers, dash and underscore only. */
function safeStem(original: string): string {
  const withoutExt = original.replace(/\.[^.]*$/, '');
  const cleaned = withoutExt
    .normalize('NFC')
    .trim()
    .replace(/\s+/g, '-')
    .replace(/[^\p{L}\p{N}_-]/gu, '')
    .replace(/-+/g, '-')
    .replace(/^[-_.]+|[-_.]+$/g, '')
    .slice(0, 60);
  return cleaned === '' ? 'photo' : cleaned;
}

/**
 * Picks the attachment path and bare name for one image: `attachments/<YYYY>/<MM>/<stem>.<ext>`. The bare
 * name must be unique across every live attachment, not just this folder: the embed is a bare
 * `![[name.ext]]` and a duplicate would resolve to whichever attachment the ranker prefers. A `-2`, `-3`,
 * … suffix is added until neither the path nor the basename (both folded) is taken.
 */
export function attachmentPath(
  originalName: string,
  mediaType: string,
  existingPaths: readonly string[],
  now: Date,
): { path: string; name: string } {
  const ext = EXT_BY_TYPE[mediaType] ?? 'png';
  const stem = safeStem(originalName);
  const year = String(now.getFullYear()).padStart(4, '0');
  const month = String(now.getMonth() + 1).padStart(2, '0');
  const takenPaths = new Set(existingPaths.map((p) => foldPath(p)));
  const takenNames = new Set(existingPaths.map((p) => foldPath(p.slice(p.lastIndexOf('/') + 1))));
  let name = `${stem}.${ext}`;
  let path = `attachments/${year}/${month}/${name}`;
  for (let n = 2; takenPaths.has(foldPath(path)) || takenNames.has(foldPath(name)); n++) {
    name = `${stem}-${n}.${ext}`;
    path = `attachments/${year}/${month}/${name}`;
  }
  return { path, name };
}
