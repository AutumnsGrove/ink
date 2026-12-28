/**
 * The capture sheet's plain-textarea editing helpers (S11b, D119): the same formatting commands the
 * editor's FormatBar runs on CodeMirror (web/src/lib/editor/commands.ts), expressed on a textarea's
 * value plus selection. Also the `[[`/`![[`/`#` trigger lookup inside the textarea's text, reusing the
 * editor's own trigger parser (app/wiki.ts) so both boxes behave identically. No DOM, no Svelte.
 */
import { addFootnote } from '../markdown/footnotes';
import { insertionFor, triggerAtCol, type LinkTrigger } from './wiki';

/** A textarea's whole value and its selection (or caret when start === end). */
export interface TextSelection {
  value: string;
  start: number;
  end: number;
}

export type TextCommand =
  'bold' | 'italic' | 'highlight' | 'code' | 'link' | 'tag' | 'task' | 'callout' | 'margin';

/** Wraps the selection (or inserts an empty pair at the caret) with before/after markers. */
export function wrapText(sel: TextSelection, before: string, after = before): TextSelection {
  const { value, start, end } = sel;
  const selected = value.slice(start, end);
  const valueNext = `${value.slice(0, start)}${before}${selected}${after}${value.slice(end)}`;
  if (selected.length > 0) {
    return {
      value: valueNext,
      start: start + before.length,
      end: start + before.length + selected.length,
    };
  }
  return { value: valueNext, start: start + before.length, end: start + before.length };
}

function currentLine(value: string, at: number): { from: number; to: number; text: string } {
  const from = value.lastIndexOf('\n', Math.max(0, at - 1)) + 1;
  const nl = value.indexOf('\n', at);
  const to = nl < 0 ? value.length : nl;
  return { from, to, text: value.slice(from, to) };
}

/** Replaces the current line, keeping the caret at the same column where it still fits. */
function replaceLine(sel: TextSelection, lineText: string): TextSelection {
  const line = currentLine(sel.value, sel.start);
  const caretCol = Math.min(sel.start - line.from, lineText.length);
  const value = `${sel.value.slice(0, line.from)}${lineText}${sel.value.slice(line.to)}`;
  const caret = line.from + caretCol;
  return { value, start: caret, end: caret };
}

/** A `#tag` from the selection (spaces to dashes, lowercased), leaving the caret after it. */
export function insertTagText(sel: TextSelection): TextSelection {
  const tag = `#${sel.value.slice(sel.start, sel.end).replace(/\s+/g, '-').toLowerCase()}`;
  const value = `${sel.value.slice(0, sel.start)}${tag}${sel.value.slice(sel.end)}`;
  const caret = sel.start + tag.length;
  return { value, start: caret, end: caret };
}

/** Makes the current line a task line, or untoggles it when it already is one. */
export function toggleTaskText(sel: TextSelection): TextSelection {
  const line = currentLine(sel.value, sel.start);
  const m = /^(\s*)(?:[-*]\s+)?(?:\[([ xX])\]\s+)?(.*)$/.exec(line.text);
  const indent = m?.[1] ?? '';
  const rest = m?.[3] ?? line.text.trimStart();
  const isTask = /^\s*[-*]\s+\[[ xX]\]\s+/.test(line.text);
  return replaceLine(sel, isTask ? `${indent}${rest}` : `${indent}- [ ] ${rest}`);
}

/** Turns the current line into a note callout. */
export function setCalloutText(sel: TextSelection): TextSelection {
  const line = currentLine(sel.value, sel.start);
  const text = line.text.replace(/^\s*>\s*/, '');
  return replaceLine(sel, `> [!note] ${text}`);
}

/** Adds a margin note: the `[^n]` reference at the caret and its definition at the end of the text. */
export function marginNoteText(sel: TextSelection): TextSelection {
  const selected = sel.value.slice(sel.start, sel.end);
  const { text, refAt } = addFootnote(sel.value, sel.end, selected);
  return { value: text, start: refAt, end: refAt };
}

/** Runs one FormatBar command against a textarea selection, matching the editor's behaviour. */
export function formatText(sel: TextSelection, command: TextCommand): TextSelection {
  switch (command) {
    case 'bold':
      return wrapText(sel, '**');
    case 'italic':
      return wrapText(sel, '*');
    case 'highlight':
      return wrapText(sel, '==');
    case 'code':
      return wrapText(sel, '`');
    case 'link':
      return wrapText(sel, '[[', ']]');
    case 'tag':
      return insertTagText(sel);
    case 'task':
      return toggleTaskText(sel);
    case 'callout':
      return setCalloutText(sel);
    case 'margin':
      return marginNoteText(sel);
  }
}

/**
 * Reads the `[[` / `![[` / `#` trigger under the caret of a textarea's whole value, widened from line
 * offsets to value offsets so the picker replaces exactly what was typed. Undefined when the caret is
 * not in a trigger.
 */
export function triggerInText(value: string, caret: number): LinkTrigger | undefined {
  if (caret < 0 || caret > value.length) return undefined;
  const before = value.slice(0, caret);
  const lineStart = before.lastIndexOf('\n') + 1;
  const nl = value.indexOf('\n', caret);
  const lineEnd = nl < 0 ? value.length : nl;
  const line = value.slice(lineStart, lineEnd);
  const col = caret - lineStart;
  const trigger = triggerAtCol(line, col);
  if (!trigger) return undefined;
  return { ...trigger, start: lineStart + trigger.start, end: lineStart + trigger.end };
}

/** Replaces a trigger with the picked insertion (the editor's own insertionFor) and returns the new caret. */
export function applyTrigger(
  value: string,
  trigger: LinkTrigger,
  insert: string,
): { value: string; caret: number } {
  const change = insertionFor({ doc: value, trigger, insert });
  const next = `${value.slice(0, change.from)}${change.insert}${value.slice(change.to)}`;
  return { value: next, caret: change.from + change.insert.length };
}
