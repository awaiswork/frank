/**
 * Money helpers. The backend stores integer cents; the client never does float
 * math. Formatting is currency-aware, and deliberately hand-rolled rather than
 * delegated to `Intl.NumberFormat`.
 *
 * **Why not `Intl`.** Two reasons, both learned the hard way elsewhere in this file.
 * Its output is ICU-version dependent — the separators Node and the browsers emit for
 * the same locale have changed across releases — so a test asserting on a formatted
 * string is asserting on the runtime, not on this code. And it would have silently
 * changed every existing EUR figure away from what `docs/design/design-system.md`
 * specifies: U+202F grouping, comma decimal, U+00A0 before the symbol. A table gives
 * deterministic output and keeps EUR byte-for-byte what it already was.
 *
 * **Why a symbol is not always used.** A symbol carries a convention, and several
 * currencies share one: `$` is seven of the currencies below, `kr` is four, `¥` is two.
 * So a symbol appears only where it names exactly one currency, and everything else
 * renders as its ISO code — the same rule, and the same reasoning, as `formatForeign`.
 * An unknown code is never given a guessed symbol.
 *
 * Special characters are built from code points so they survive editors/diffs:
 * U+202F narrow no-break space (grouping), U+00A0 no-break space (before a symbol),
 * U+2212 minus sign (not a hyphen).
 */

const THIN_SPACE = String.fromCharCode(0x202f);
const NBSP = String.fromCharCode(0x00a0);
const MINUS = String.fromCharCode(0x2212);

/** How one currency is written: what marks it, where, and how the digits group. */
export interface Convention {
  /** The symbol, or the ISO code when no symbol names this currency uniquely. */
  mark: string;
  /** Whether the mark leads the digits (`£12.30`) or trails them (`12,30 €`). */
  lead: boolean;
  decimal: string;
  group: string;
}

/** Continental: `1 247,30 €`. The app's own house style, and the EUR default. */
const CONTINENTAL = { decimal: ',', group: THIN_SPACE } as const;
/** Anglophone: `£1,247.30`. */
const ANGLO = { decimal: '.', group: ',' } as const;

/**
 * Conventions we are confident about. Everything else falls through to the ISO code,
 * which is correct-but-plain rather than wrong — so adding a row here is always safe
 * and never urgent.
 *
 * The grouping for INR is the anglophone one rather than the lakh/crore grouping a
 * reader in India would write. That understates the typography, not the amount; the
 * figure is right either way. Worth fixing, not worth blocking on.
 */
const CONVENTIONS: Readonly<Record<string, Convention>> = {
  EUR: { mark: '€', lead: false, ...CONTINENTAL },
  GBP: { mark: '£', lead: true, ...ANGLO },
  USD: { mark: '$', lead: true, ...ANGLO },
  CHF: { mark: 'CHF', lead: true, ...ANGLO },
  PLN: { mark: 'zł', lead: false, ...CONTINENTAL },
  CZK: { mark: 'Kč', lead: false, ...CONTINENTAL },
  HUF: { mark: 'Ft', lead: false, ...CONTINENTAL },
  INR: { mark: '₹', lead: true, ...ANGLO },
  TRY: { mark: '₺', lead: true, ...ANGLO },
  ILS: { mark: '₪', lead: true, ...ANGLO },
  BRL: { mark: 'R$', lead: true, ...CONTINENTAL },
  PHP: { mark: '₱', lead: true, ...ANGLO },
  THB: { mark: '฿', lead: true, ...ANGLO },
};

/**
 * The reporting currencies the API accepts, mirroring `app/core/currencies.py`.
 *
 * Hand-mirrored rather than fetched, the same way `api/types.ts` mirrors the response
 * schemas — one fewer request on a screen that is already several. Divergence is safe in
 * both directions and neither one lies: a code here the server rejects is a 422 the form
 * shows, and a code the server accepts that is missing here simply never appears in the
 * picker. Nothing renders wrongly either way.
 *
 * Sorted, with the currencies most likely to be wanted first — a 28-item alphabetical
 * list buries GBP and USD below Brazilian real.
 */
export const SUPPORTED_CURRENCIES: readonly string[] = [
  'EUR',
  'GBP',
  'USD',
  'CHF',
  'SEK',
  'NOK',
  'DKK',
  'PLN',
  'CZK',
  'HUF',
  'RON',
  'BGN',
  'TRY',
  'CAD',
  'AUD',
  'NZD',
  'SGD',
  'HKD',
  'CNY',
  'INR',
  'IDR',
  'MYR',
  'PHP',
  'THB',
  'ILS',
  'ZAR',
  'BRL',
  'MXN',
];

/**
 * The house convention, used for a currency we have no row for. Continental because
 * that is this app's default look, and the mark is the code so nothing is claimed
 * about a currency we do not know how to write.
 */
export function conventionFor(currency: string): Convention {
  const code = currency.toUpperCase();
  return CONVENTIONS[code] ?? { mark: code, lead: false, ...CONTINENTAL };
}

/** Just the mark — for an input prefix or suffix that sits beside a bare number. */
export function currencyMark(currency: string): string {
  return conventionFor(currency).mark;
}

/** Whether that mark belongs before the digits. */
export function markLeads(currency: string): boolean {
  return conventionFor(currency).lead;
}

/**
 * `currency` is required rather than defaulted. A default would be EUR, which is the
 * bug this parameter exists to remove — every call site that forgot it would keep
 * printing euros over somebody's pounds, silently and forever. Required means the
 * compiler enumerates the call sites, the same job `Record<TransactionKind, number>`
 * does for balance signs in `lib/net.ts`.
 *
 * `symbol: false` drops the mark, for the left-hand half of a pair like
 * "300,00 / 400,00 €" where repeating it reads as two separate amounts.
 *
 * It is an option rather than something callers strip afterwards because they were
 * stripping it *wrong*: three places in Budgets called `.replace(' €', '')` with an
 * ordinary space, and the € here is preceded by U+00A0. Every one of those was a
 * silent no-op — the symbol rendered anyway and nobody noticed, because the output
 * looks identical either way in an editor.
 */
export function formatMoney(
  cents: number,
  {
    currency,
    signed = false,
    symbol = true,
  }: { currency: string; signed?: boolean; symbol?: boolean },
): string {
  const { mark, lead, decimal, group } = conventionFor(currency);
  const negative = cents < 0;
  const abs = Math.abs(Math.round(cents));
  const whole = Math.floor(abs / 100).toString();
  const frac = (abs % 100).toString().padStart(2, '0');
  const grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, group);
  const sign = negative ? MINUS : signed ? '+' : '';
  if (!symbol) return `${sign}${grouped}${decimal}${frac}`;
  const digits = `${grouped}${decimal}${frac}`;
  if (!lead) return `${sign}${digits}${NBSP}${mark}`;
  // The sign goes outside a leading mark — `−£0.95`, never `£−0.95`, which reads as a
  // symbol with a stray dash after it. And a mark made of letters needs air: `CHF1,247`
  // runs together into something that is neither a word nor a number, where `£1,247`
  // does not. The space is no-break, so the pair can never split across a line.
  const gap = /^[A-Za-z]/.test(mark) ? NBSP : '';
  return `${sign}${mark}${gap}${digits}`;
}

/**
 * Split into whole units (grouped) and the fractional part, for the big hero figure
 * that renders the two at different sizes.
 *
 * Named `whole`/`fraction` rather than `euros`/`cents`: the old names were the same
 * assumption as the hardcoded symbol, one layer down, and renaming them is what makes
 * the compiler point at every place that spelled a currency into a variable name.
 */
export function moneyParts(
  cents: number,
  currency: string,
): { negative: boolean; whole: string; fraction: string } {
  const { group } = conventionFor(currency);
  const negative = cents < 0;
  const abs = Math.abs(Math.round(cents));
  return {
    negative,
    whole: Math.floor(abs / 100)
      .toString()
      .replace(/\B(?=(\d{3})+(?!\d))/g, group),
    fraction: (abs % 100).toString().padStart(2, '0'),
  };
}

export const MINUS_SIGN = MINUS;

/**
 * Parse a user-typed amount ("12,50", "12.50", "1 200") into integer cents.
 * Returns null for anything that isn't a positive amount. (JS `\s` already
 * matches the thin/no-break spaces, so stripping whitespace is enough.)
 *
 * Both separators are accepted regardless of the active currency, on purpose: someone
 * reporting in GBP who types "12,50" out of habit means twelve fifty, and refusing it
 * would be pedantry about a figure whose intent is unambiguous. The active mark is
 * stripped too, so pasting a formatted amount straight back in works.
 */
export function parseAmountToCents(input: string, currency?: string): number | null {
  const mark = currency ? conventionFor(currency).mark : '';
  let cleaned = input.trim();
  if (mark) cleaned = cleaned.split(mark).join('');
  // The euro is stripped unconditionally as well: it is the default currency, it is on
  // the keyboard, and a stray one should never turn a valid amount into a null. `\s`
  // already covers the thin and no-break spaces this app groups with.
  cleaned = cleaned.replace(/[\s€]/g, '');
  if (cleaned === '') return null;

  // Which of `.` and `,` is the decimal point cannot be assumed, because both are the
  // decimal in some of the currencies here and the *grouping* separator in others —
  // `1,234.56` and `1.234,56` are the same money. Guessing wrong is not a rounding
  // error, it is a factor of a thousand.
  //
  // With both present the later one is the decimal, always: no convention groups after
  // the decimal point. With only one, three trailing digits means grouping ("1,200" is
  // twelve hundred, not one and a fifth) and anything else means a decimal ("12,50").
  // More than one occurrence is grouping by construction.
  const lastDot = cleaned.lastIndexOf('.');
  const lastComma = cleaned.lastIndexOf(',');
  let decimalAt = -1;
  if (lastDot >= 0 && lastComma >= 0) {
    decimalAt = Math.max(lastDot, lastComma);
  } else if (lastDot >= 0 || lastComma >= 0) {
    const at = Math.max(lastDot, lastComma);
    const sep = cleaned[at];
    const occurrences = cleaned.split(sep).length - 1;
    const trailing = cleaned.length - at - 1;
    if (occurrences === 1 && trailing !== 3) decimalAt = at;
  }

  const whole = (decimalAt >= 0 ? cleaned.slice(0, decimalAt) : cleaned).replace(/[.,]/g, '');
  const frac = decimalAt >= 0 ? cleaned.slice(decimalAt + 1) : '';
  if (!/^\d*$/.test(whole) || !/^\d*$/.test(frac)) return null;
  if (whole === '' && frac === '') return null;

  const value = Number(`${whole || '0'}.${frac || '0'}`);
  if (!Number.isFinite(value) || value <= 0) return null;
  return Math.round(value * 100);
}

/**
 * A balance someone typed, which may be negative or zero — an overdraft, a card, an
 * account paid down to nothing. `parseAmountToCents` refuses both on purpose (an
 * expense's direction lives in its kind), so a balance field must not borrow it by
 * stripping the sign and hoping the caller puts it back: one caller didn't, and every
 * overdraft opened as money in the bank.
 *
 * Takes the hyphen or U+2212 — the minus `formatMoney` itself writes — so a formatted
 * balance pasted back in keeps its sign. Null for anything unreadable, never zero: an
 * unreadable balance is a typo to report, not an empty account to create.
 */
export function parseSignedAmountToCents(input: string, currency?: string): number | null {
  const trimmed = input.trim();
  const negative = trimmed.startsWith('-') || trimmed.startsWith(MINUS);
  const body = negative ? trimmed.slice(1) : trimmed;
  if (/^\s*0+(?:[.,]0+)?\s*$/.test(body)) return 0;
  const cents = parseAmountToCents(body, currency);
  if (cents == null) return null;
  return negative ? -cents : cents;
}

/**
 * An amount in a currency that is not yours — `45,00 USD`.
 *
 * An ISO code rather than a symbol, deliberately. Symbols carry conventions the app
 * would then have to know per currency: `$` leads, `€` trails, some use a full stop
 * where this app uses a comma. A code sidesteps all of it, is unambiguous between the
 * several dollars, and reads at a glance as *not your money* — which is the actual job
 * here, since the figure beside it is what you were really charged.
 *
 * The digits follow the *reader's* convention, not the foreign currency's: this figure
 * sits in a list beside their own amounts, and two grouping styles in one column reads
 * as a rendering fault rather than as information.
 */
export function formatForeign(cents: number, currency: string, base: string): string {
  return `${formatMoney(cents, { currency: base, symbol: false })}${NBSP}${currency.toUpperCase()}`;
}
