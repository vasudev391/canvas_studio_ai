/**
 * Timestamps are stored to the millisecond, so two rows written in the same millisecond
 * (a prompt and its instant answer) would tie and could list in either order. Every time
 * the app stamps goes through here and is at least 1 ms after the previous one.
 */
let last = 0;

export function stamp(at: Date = new Date()): Date {
  last = Math.max(at.getTime(), last + 1);
  return new Date(last);
}
