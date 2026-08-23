/**
 * Parsing a bank statement, in the browser.
 *
 * **Why here and not on the server.** A statement is the most sensitive file this app
 * will ever touch — every merchant, every amount, every date. Parsing it client-side
 * means the server never receives the rows the user decided not to import, there is no
 * upload endpoint to secure, no temporary file to clean up, and nothing sitting in a
 * request log. What crosses the wire is the structured rows they confirmed.
 *
 * **Why hand-rolled and not a library.** This is RFC 4180 minus the parts banks do not
 * emit, and it is sixty lines. A dependency here would be a supply-chain risk taken on
 * for the file format most worth not leaking.
 *
 * What it handles, because real exports do all of it: quoted fields, commas and newlines
 * inside quotes, doubled quotes as an escape, CRLF, a UTF-8 BOM, semicolon and tab
 * delimiters, and a trailing newline.
 */

/** Delimiters worth guessing between. Semicolons are the norm across most of Europe. */
const DELIMITERS = [',', ';', '\t'] as const;

/** U+FEFF, which Excel writes at the front of every CSV it saves as UTF-8. */
const BOM = String.fromCharCode(0xfeff);

/**
 * Guess the delimiter from the header line.
 *
 * By the count *outside quotes*, not the raw count: a single-column export whose header
 * is `"Date,Description,Amount"` would otherwise look comma-separated. Ties go to the
 * earlier entry, which puts the comma first.
 */
export function sniffDelimiter(text: string): string {
  const firstLine = text.slice(0, text.search(/\r?\n/) === -1 ? undefined : text.search(/\r?\n/));
  let best: string = DELIMITERS[0];
  let bestCount = -1;
  for (const delimiter of DELIMITERS) {
    let count = 0;
    let quoted = false;
    for (let i = 0; i < firstLine.length; i++) {
      const char = firstLine[i];
      if (char === '"') quoted = !quoted;
      else if (char === delimiter && !quoted) count++;
    }
    if (count > bestCount) {
      bestCount = count;
      best = delimiter;
    }
  }
  return best;
}

/**
 * Split into rows of raw string cells. No interpretation of what any column means —
 * that is `guessColumns` and the user's own mapping.
 *
 * Returns `[]` rather than throwing on empty input: an empty file is a thing a person
 * can pick by accident, and it is not an error worth a stack trace.
 */
export function parseCsv(text: string, delimiter = sniffDelimiter(text)): string[][] {
  // A BOM survives every round trip through a spreadsheet and turns the first header
  // into an invisible-prefixed "Date", which then matches nothing. Built from its code
  // point rather than pasted: the character is invisible in every editor, so a literal
  // one here is unreviewable and unsearchable.
  const input = text.startsWith(BOM) ? text.slice(BOM.length) : text;
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  let touched = false;

  const endField = () => {
    row.push(field);
    field = '';
    touched = true;
  };
  const endRow = () => {
    endField();
    // A row of nothing but empty cells is a blank line, not a record. Real exports end
    // with one, and some put them between sections.
    if (row.some((cell) => cell.trim() !== '')) rows.push(row);
    row = [];
    touched = false;
  };

  for (let i = 0; i < input.length; i++) {
    const char = input[i];
    if (quoted) {
      if (char === '"') {
        // A doubled quote is an escaped quote; a lone one ends the field.
        if (input[i + 1] === '"') {
          field += '"';
          i++;
        } else quoted = false;
      } else field += char;
      continue;
    }
    if (char === '"') quoted = true;
    else if (char === delimiter) endField();
    else if (char === '\r')
      continue; // CRLF: the \n does the work
    else if (char === '\n') endRow();
    else field += char;
  }
  if (touched || field !== '' || row.length) endRow();
  return rows;
}

/** What a statement column means, once somebody has said so. */
export type ColumnRole = 'date' | 'description' | 'amount' | 'debit' | 'credit' | 'ignore';

/**
 * A first guess at what each column is, from its header.
 *
 * Only ever a starting point — the user confirms the mapping before anything is read.
 * Matched on substrings because banks title the same column a dozen ways, and the cost
 * of a wrong guess is one dropdown, not a wrong number.
 */
const HEADER_HINTS: [ColumnRole, readonly string[]][] = [
  ['date', ['date', 'datum', 'fecha', 'posted', 'transaction date', 'value date']],
  ['debit', ['debit', 'paid out', 'money out', 'withdrawal', 'soll']],
  ['credit', ['credit', 'paid in', 'money in', 'deposit', 'haben']],
  ['amount', ['amount', 'betrag', 'importe', 'value', 'montant']],
  [
    'description',
    ['description', 'details', 'narrative', 'reference', 'payee', 'merchant', 'memo'],
  ],
];

export function guessColumns(header: readonly string[]): ColumnRole[] {
  const used = new Set<ColumnRole>();
  return header.map((raw) => {
    const name = raw.trim().toLowerCase();
    for (const [role, hints] of HEADER_HINTS) {
      // Each role is claimed once. A file with "Date" and "Value date" should not end up
      // with two date columns and no description.
      if (used.has(role)) continue;
      if (hints.some((hint) => name.includes(hint))) {
        used.add(role);
        return role;
      }
    }
    return 'ignore';
  });
}

/**
 * A statement amount to integer cents, keeping the sign.
 *
 * Deliberately separate from `parseAmountToCents` in `lib/money`: that one is for what a
 * person types into a field and refuses anything but a positive amount, because an
 * expense's direction lives in its kind. A statement is the opposite — the sign *is* the
 * direction, and losing it turns income into spending.
 *
 * Handles what exports actually contain: a leading or trailing minus, parentheses for
 * negatives, a currency symbol, thousands separators in either convention, and spaces.
 */
export function parseStatementAmount(input: string): number | null {
  let text = input.trim();
  if (!text) return null;

  let negative = false;
  if (/^\(.*\)$/.test(text)) {
    negative = true;
    text = text.slice(1, -1);
  }
  // Strip anything that is not a digit, separator or sign — currency symbols and codes.
  text = text.replace(/[^\d.,+-]/g, '');
  if (text.startsWith('-') || text.endsWith('-')) negative = true;
  text = text.replace(/[+-]/g, '');
  if (!text) return null;

  // Same ambiguity as `parseAmountToCents`, same resolution: with both separators the
  // later one is the decimal; with one, three trailing digits means grouping.
  const lastDot = text.lastIndexOf('.');
  const lastComma = text.lastIndexOf(',');
  let decimalAt = -1;
  if (lastDot >= 0 && lastComma >= 0) decimalAt = Math.max(lastDot, lastComma);
  else if (lastDot >= 0 || lastComma >= 0) {
    const at = Math.max(lastDot, lastComma);
    const occurrences = text.split(text[at]).length - 1;
    if (occurrences === 1 && text.length - at - 1 !== 3) decimalAt = at;
  }

  const whole = (decimalAt >= 0 ? text.slice(0, decimalAt) : text).replace(/[.,]/g, '');
  const frac = decimalAt >= 0 ? text.slice(decimalAt + 1) : '';
  if (!/^\d*$/.test(whole) || !/^\d*$/.test(frac)) return null;
  if (whole === '' && frac === '') return null;

  const value = Number(`${whole || '0'}.${frac || '0'}`);
  if (!Number.isFinite(value)) return null;
  const cents = Math.round(value * 100);
  return negative ? -cents : cents;
}

/**
 * A statement date to `YYYY-MM-DD`, or null if it cannot be read confidently.
 *
 * `dayFirst` is the caller's, not a guess: `03/04/2026` is the third of April in most of
 * the world and the fourth of March in the United States, and there is no way to tell
 * from the string. Guessing would misdate rows by up to eleven months while looking
 * completely normal, so the import screen asks and this obeys.
 *
 * ISO input ignores the flag — `2026-04-03` is unambiguous and means what it says.
 */
export function parseStatementDate(input: string, dayFirst = true): string | null {
  const text = input.trim();
  if (!text) return null;

  const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(text);
  if (iso) return ymd(+iso[1], +iso[2], +iso[3]);

  const parts = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})/.exec(text);
  if (parts) {
    const [a, b] = [+parts[1], +parts[2]];
    let year = +parts[3];
    if (year < 100) year += year < 70 ? 2000 : 1900;
    // One of them being over 12 settles it regardless of the flag, which rescues a file
    // whose convention the user got wrong.
    const dayIsFirst = a > 12 ? true : b > 12 ? false : dayFirst;
    return dayIsFirst ? ymd(year, b, a) : ymd(year, a, b);
  }
  return null;
}

function ymd(year: number, month: number, day: number): string | null {
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  // Round-tripped through Date so 31 February is rejected rather than stored.
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null;
  return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

/** One statement line, read through the user's column mapping. */
export interface StatementRow {
  occurred_on: string;
  /** Always positive. The direction is in `kind`, as it is everywhere else here. */
  amount_cents: number;
  description: string;
  kind: 'expense' | 'income';
}

export interface BuildOptions {
  roles: readonly ColumnRole[];
  dayFirst?: boolean;
  /**
   * Whether a positive amount means money leaving. Some exports sign debits negative,
   * some positive, and a few label the column "Amount" either way — so the screen shows
   * the reading and lets it be flipped rather than inferring it from a sample and being
   * confidently backwards for the whole file.
   */
  positiveIsSpend?: boolean;
}

/** A line that could not be read, kept so it can be shown rather than dropped. */
export interface RejectedRow {
  line: number;
  cells: readonly string[];
  reason: string;
}

/**
 * Turn parsed cells into rows worth importing, and say what could not be read.
 *
 * Rejections are returned rather than skipped. A statement importer that quietly drops
 * the lines it did not understand is the worst version of this feature: the total looks
 * plausible, the ledger is short, and nothing anywhere says so.
 *
 * Debit/credit pairs and a single signed amount are both handled, because banks split
 * about evenly between them.
 */
export function buildRows(
  rows: readonly (readonly string[])[],
  { roles, dayFirst = true, positiveIsSpend = false }: BuildOptions,
): { rows: StatementRow[]; rejected: RejectedRow[] } {
  const at = (role: ColumnRole) => roles.indexOf(role);
  const dateAt = at('date');
  const descriptionAt = at('description');
  const amountAt = at('amount');
  const debitAt = at('debit');
  const creditAt = at('credit');

  const out: StatementRow[] = [];
  const rejected: RejectedRow[] = [];

  rows.forEach((cells, index) => {
    const line = index + 1;
    const reject = (reason: string) => rejected.push({ line, cells, reason });

    const occurred_on = dateAt >= 0 ? parseStatementDate(cells[dateAt] ?? '', dayFirst) : null;
    if (!occurred_on) return reject('No date');

    let signed: number | null = null;
    if (debitAt >= 0 || creditAt >= 0) {
      // A debit/credit pair: whichever cell has a value decides the direction, and the
      // sign written inside it is ignored — the column already said which way it goes.
      const debit = debitAt >= 0 ? parseStatementAmount(cells[debitAt] ?? '') : null;
      const credit = creditAt >= 0 ? parseStatementAmount(cells[creditAt] ?? '') : null;
      if (debit) signed = -Math.abs(debit);
      else if (credit) signed = Math.abs(credit);
      else signed = null;
    } else if (amountAt >= 0) {
      const amount = parseStatementAmount(cells[amountAt] ?? '');
      signed = amount === null ? null : positiveIsSpend ? -amount : amount;
    }
    if (signed === null) return reject('No amount');
    if (signed === 0) return reject('Zero amount');

    const description = (descriptionAt >= 0 ? (cells[descriptionAt] ?? '') : '').trim();
    out.push({
      occurred_on,
      amount_cents: Math.abs(signed),
      // Truncated rather than rejected: a bank narrative can run past the column limit,
      // and losing the tail of a label is not a reason to lose the transaction.
      description: description.slice(0, 500) || 'Imported',
      kind: signed < 0 ? 'expense' : 'income',
    });
  });

  return { rows: out, rejected };
}
