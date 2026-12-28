import { describe, expect, it } from 'vitest';

import { applyTrigger, formatText, triggerInText, wrapText, type TextSelection } from './textedit';

function sel(value: string, start: number, end = start): TextSelection {
  return { value, start, end };
}

describe('textedit formatting', () => {
  it('wraps a selection and keeps it selected, and inserts an empty pair at a caret', () => {
    expect(wrapText(sel('calm day', 0, 4), '**')).toEqual({
      value: '**calm** day',
      start: 2,
      end: 6,
    });
    expect(wrapText(sel('calm', 4), '`')).toEqual({ value: 'calm``', start: 5, end: 5 });
  });

  it('runs every FormatBar command the way the editor does', () => {
    expect(formatText(sel('calm day', 0, 4), 'bold').value).toBe('**calm** day');
    expect(formatText(sel('calm day', 0, 4), 'italic').value).toBe('*calm* day');
    expect(formatText(sel('calm day', 0, 4), 'highlight').value).toBe('==calm== day');
    expect(formatText(sel('calm day', 0, 4), 'code').value).toBe('`calm` day');
    expect(formatText(sel('see note', 4, 8), 'link').value).toBe('see [[note]]');
    expect(formatText(sel('slow morning', 0, 12), 'tag').value).toBe('#slow-morning');
    expect(formatText(sel('slow morning', 5, 12), 'tag')).toEqual({
      value: 'slow #morning',
      start: 13,
      end: 13,
    });
  });

  it('toggles a task on the caret line, keeps the indent, and untoggles it', () => {
    const on = formatText(sel('  buy tea', 4), 'task');
    expect(on.value).toBe('  - [ ] buy tea');
    const off = formatText(sel(on.value, on.start), 'task');
    expect(off.value).toBe('  buy tea');
  });

  it('turns the caret line into a callout without doubling the quote', () => {
    const out = formatText(sel('a line\nquiet note\nmore', 10), 'callout');
    expect(out.value).toBe('a line\n> [!note] quiet note\nmore');
    const again = formatText(sel('> quiet note', 3), 'callout');
    expect(again.value).toBe('> [!note] quiet note');
  });

  it('adds a margin note reference at the caret and the definition at the end', () => {
    const out = formatText(sel('a calm day', 2), 'margin');
    expect(out.value).toBe('a [^1]calm day\n\n[^1]: \n');
    expect(out.start).toBe(2 + '[^1]'.length);
  });
});

describe('textedit triggers', () => {
  it('finds a [[ trigger on any line and widens it to value offsets', () => {
    const value = 'first line\nsecond [[Sat';
    const trigger = triggerInText(value, value.length);
    expect(trigger).toMatchObject({ kind: 'link', embed: false, query: 'Sat' });
    expect(value.slice(trigger!.start, trigger!.end)).toBe('[[Sat');
  });

  it('finds an embed trigger and a tag trigger', () => {
    const embed = 'look ![[can';
    expect(triggerInText(embed, embed.length)).toMatchObject({
      kind: 'link',
      embed: true,
      query: 'can',
    });
    const tag = 'a note #garden';
    expect(triggerInText(tag, tag.length)).toMatchObject({ kind: 'tag', query: 'garden' });
  });

  it('returns undefined away from a trigger and inside a closed link', () => {
    expect(triggerInText('plain words', 5)).toBeUndefined();
    expect(triggerInText('[[done]] more', 12)).toBeUndefined();
  });

  it('replaces the trigger exactly as the editor does', () => {
    const value = 'see [[Sat now';
    const trigger = triggerInText(value, 9)!;
    const out = applyTrigger(value, trigger, 'Saturday, 23 December');
    expect(out.value).toBe('see [[Saturday, 23 December]] now');
    expect(out.caret).toBe('see [[Saturday, 23 December]]'.length);
    // A tag closes without brackets.
    const tagValue = 'in #gar';
    const tagTrigger = triggerInText(tagValue, tagValue.length)!;
    expect(applyTrigger(tagValue, tagTrigger, 'garden')).toEqual({
      value: 'in #garden',
      caret: 'in #garden'.length,
    });
  });
});
