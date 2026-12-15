// Back off after three unchanged cache scans. A page turn or focus return wakes the reader.
export function cachePollDelay(unchanged: number): number {
  return Math.min(30000, 2000 * 2 ** Math.min(4, Math.max(0, unchanged - 2)));
}

// A brief pause sends the first edit. Enforce a deadline even if pages keep turning.
export function progressDelay(now: number, first: number, last?: number): number {
  const due = Math.min(first + 20_000, Math.max(now + 2000, (last ?? now - 12_000) + 12_000));
  return Math.max(0, due - now);
}
