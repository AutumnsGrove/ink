import { describe, expect, it } from 'vitest';

import { attachmentPath, imageMediaType } from './attachmentName';

describe('imageMediaType', () => {
  it('accepts the four image types sync stores, by type or by extension', () => {
    expect(imageMediaType('canal.jpg', 'IMAGE/JPEG')).toBe('image/jpeg');
    expect(imageMediaType('canal.png', '')).toBe('image/png');
    expect(imageMediaType('anim.GIF', 'application/octet-stream')).toBe('image/gif');
    expect(imageMediaType('shot.webp', 'image/webp')).toBe('image/webp');
  });

  it('refuses what sync would refuse', () => {
    expect(imageMediaType('voice.m4a', 'audio/mp4')).toBeNull();
    expect(imageMediaType('doc.pdf', 'application/pdf')).toBeNull();
    expect(imageMediaType('noext', '')).toBeNull();
  });
});

describe('attachmentPath', () => {
  it('names a picked image under attachments/YYYY/MM/<stem>.<ext>', () => {
    const now = new Date(2026, 11, 28);
    expect(attachmentPath('Canal foto.png', 'image/png', [], now)).toEqual({
      path: 'attachments/2026/12/Canal-foto.png',
      name: 'Canal-foto.png',
    });
    expect(attachmentPath('IMG_0042.JPG', 'image/jpeg', [], now)).toEqual({
      path: 'attachments/2026/12/IMG_0042.jpg',
      name: 'IMG_0042.jpg',
    });
  });

  it('sanitises unsafe characters and falls back to photo', () => {
    const now = new Date(2026, 0, 4);
    expect(attachmentPath('../weird * name?.png', 'image/png', [], now).name).toBe(
      'weird-name.png',
    );
    expect(attachmentPath('????.png', 'image/png', [], now).name).toBe('photo.png');
    expect(attachmentPath('....png', 'image/png', [], now)).toEqual({
      path: 'attachments/2026/01/photo.png',
      name: 'photo.png',
    });
  });

  it('never collides with an existing attachment path, case-insensitively', () => {
    const now = new Date(2026, 11, 28);
    const existing = ['attachments/2026/12/canal.png', 'attachments/2026/12/Canal-2.png'];
    expect(attachmentPath('canal.png', 'image/png', existing, now).name).toBe('canal-3.png');
  });

  it('never reuses a basename that exists in another folder, because embeds are bare names', () => {
    const now = new Date(2026, 11, 28);
    const existing = ['attachments/canal.png', 'attachments/2026/11/Canal-2.png'];
    const out = attachmentPath('canal.png', 'image/png', existing, now);
    expect(out.name).toBe('canal-3.png');
    expect(out.path).toBe('attachments/2026/12/canal-3.png');
  });
});
