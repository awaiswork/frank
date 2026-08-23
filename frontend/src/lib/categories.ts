import type { Category, Kind, LabelSuggestion, Transaction } from '../api/types';

/**
 * Rank the user's categories by how often they actually use them, so the chips a
 * person taps most sit first in the quick-add sheet.
 *
 * Ties keep the server's order — chips must not reshuffle between renders, or
 * muscle memory stops working. Categories they've never used still appear, just
 * after the ones they have.
 */
export function rankCategories(
  categories: Category[],
  transactions: Transaction[],
  kind: Kind,
): Category[] {
  const uses = new Map<string, number>();
  for (const t of transactions) {
    if (t.kind !== kind || !t.category_id) continue;
    uses.set(t.category_id, (uses.get(t.category_id) ?? 0) + 1);
  }
  return categories
    .filter((c) => c.kind === kind)
    .map((c, i) => ({ c, n: uses.get(c.id) ?? 0, i }))
    .sort((a, b) => b.n - a.n || a.i - b.i)
    .map(({ c }) => c);
}

/**
 * The category this label was filed under last time, if there is a clear answer.
 *
 * `suggestions` is the map read back out of the ledger (`GET /transactions/labels`), so
 * this is the user's own past filing rather than a rule anyone wrote or a model's guess.
 *
 * Matching is deliberately narrow:
 *
 * * **Exact first**, on the same normalisation the server used to build the key.
 * * **Then a unique prefix**, but only against labels seen more than once and only when
 *   exactly one matches. "co" should not silently become Coffee while Costa and Council
 *   tax are also on file — an ambiguous guess that lands on the wrong one is worse than
 *   no guess, because the wrong category is a real figure on a real chart.
 * * **Never below three characters.** Two letters match too much to mean anything.
 *
 * The result is only ever a *default*. The caller must let it be overridden and must
 * stop applying it the moment the user picks for themselves.
 */
export function suggestCategory(
  label: string,
  suggestions: readonly LabelSuggestion[],
  available: readonly Category[],
): string | null {
  const key = label.trim().toLowerCase();
  if (key.length < 3) return null;

  const usable = suggestions.filter((s) => available.some((c) => c.id === s.category_id));
  const exact = usable.find((s) => s.label === key);
  if (exact) return exact.category_id;

  const prefixed = usable.filter((s) => s.uses > 1 && s.label.startsWith(key));
  if (prefixed.length !== 1) return null;
  // One label, but it may still be one label pointing at a category the caller cannot
  // offer — filtered above, so reaching here means it is genuinely selectable.
  return prefixed[0].category_id;
}
