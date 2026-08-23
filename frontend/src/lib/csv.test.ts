import { describe, expect, it } from 'vitest';
import {
  buildRows,
  guessColumns,
  parseCsv,
  parseStatementAmount,
  parseStatementDate,
  sniffDelimiter,
  type ColumnRole,
} from './csv';

describe('parseCsv', () => {
  it('reads a plain file', () => {
    expect(parseCsv('Date,Description,Amount\n2026-06-01,Tesco,-42.10')).toEqual([
      ['Date', 'Description', 'Amount'],
      ['2026-06-01', 'Tesco', '-42.10'],
    ]);
  });

  it('keeps a delimiter that is inside quotes', () => {
    // "Smith, John" is one field. Splitting on every comma is the classic way an import
    // shifts every column right and reads amounts out of the description.
    expect(parseCsv('a,b\n"Smith, John",5')).toEqual([
      ['a', 'b'],
      ['Smith, John', '5'],
    ]);
  });

  it('keeps a newline that is inside quotes', () => {
    expect(parseCsv('a,b\n"line one\nline two",5')).toEqual([
      ['a', 'b'],
      ['line one\nline two', '5'],
    ]);
  });

  it('reads a doubled quote as one quote', () => {
    expect(parseCsv('a\n"He said ""hi"""')).toEqual([['a'], ['He said "hi"']]);
  });

  it('survives CRLF, a trailing newline and blank lines', () => {
    expect(parseCsv('a,b\r\n1,2\r\n\r\n3,4\r\n')).toEqual([
      ['a', 'b'],
      ['1', '2'],
      ['3', '4'],
    ]);
  });

  it('strips a byte-order mark, which otherwise breaks the first header', () => {
    // A BOM survives every round trip through a spreadsheet and makes "Date" into a
    // header that matches nothing, so the date column silently comes back unmapped.
    const bom = String.fromCharCode(0xfeff);
    const [header] = parseCsv(`${bom}Date,Amount\n2026-06-01,5`);
    expect(header[0]).toBe('Date');
  });

  it('is empty for an empty file rather than throwing', () => {
    expect(parseCsv('')).toEqual([]);
    expect(parseCsv('\n\n')).toEqual([]);
  });

  it('keeps empty cells inside a row', () => {
    expect(parseCsv('a,b,c\n1,,3')).toEqual([
      ['a', 'b', 'c'],
      ['1', '', '3'],
    ]);
  });
});

describe('sniffDelimiter', () => {
  it('finds the delimiter actually in use', () => {
    expect(sniffDelimiter('a,b,c\n1,2,3')).toBe(',');
    expect(sniffDelimiter('a;b;c\n1;2;3')).toBe(';');
    expect(sniffDelimiter('a\tb\tc\n1\t2\t3')).toBe('\t');
  });

  it('does not let commas inside a quoted header outvote the real delimiter', () => {
    // A header like `"Date,Posted";Amount` contains more commas than semicolons, and
    // counting raw characters picks the comma — which then splits every row inside its
    // own first field and shifts every column right.
    expect(sniffDelimiter('"Date,Posted";"Details,Ref";Amount\n1;2;3')).toBe(';');
  });

  it('defaults to a comma when the header gives no signal', () => {
    // A single-column file has no delimiter to find, and any answer parses it the same
    // way — so this pins the default rather than pretending to detect something.
    expect(sniffDelimiter('"Date,Description,Amount"\n"x"')).toBe(',');
  });

  it('reads a semicolon file whose descriptions contain commas', () => {
    const rows = parseCsv('Date;Description;Amount\n01/06/2026;"Tesco, Cambridge";-42,10');
    expect(rows[1]).toEqual(['01/06/2026', 'Tesco, Cambridge', '-42,10']);
  });
});

describe('guessColumns', () => {
  it('recognises the usual header names', () => {
    expect(guessColumns(['Date', 'Description', 'Amount'])).toEqual([
      'date',
      'description',
      'amount',
    ]);
  });

  it('handles a separate paid-in and paid-out pair', () => {
    expect(guessColumns(['Date', 'Details', 'Paid out', 'Paid in'])).toEqual([
      'date',
      'description',
      'debit',
      'credit',
    ]);
  });

  it('claims each role once, so a second date column is not another date', () => {
    // A file with "Date" and "Value date" must not end up with two dates and no
    // description — the second one falls through to the next matching role or ignore.
    const roles = guessColumns(['Date', 'Value date', 'Narrative', 'Amount']);
    expect(roles.filter((r) => r === 'date')).toHaveLength(1);
    expect(roles).toContain('description');
    expect(roles).toContain('amount');
  });

  it('leaves anything it does not recognise alone', () => {
    expect(guessColumns(['Sort code', 'Balance carried forward'])).toEqual(['ignore', 'ignore']);
  });
});

describe('parseStatementAmount', () => {
  it('keeps the sign, because on a statement the sign is the direction', () => {
    // Deliberately unlike `parseAmountToCents`, which refuses anything but a positive
    // amount: there the direction lives in the kind, here it lives in the sign, and
    // dropping it turns income into spending.
    expect(parseStatementAmount('-42.10')).toBe(-4210);
    expect(parseStatementAmount('42.10')).toBe(4210);
    expect(parseStatementAmount('42.10-')).toBe(-4210);
    expect(parseStatementAmount('(42.10)')).toBe(-4210);
  });

  it('reads both decimal conventions', () => {
    expect(parseStatementAmount('1,234.56')).toBe(123456);
    expect(parseStatementAmount('1.234,56')).toBe(123456);
    expect(parseStatementAmount('1 234,56')).toBe(123456);
  });

  it('does not mistake grouping for a decimal point', () => {
    // "1,200" is twelve hundred, not one and a fifth — wrong by a factor of a thousand.
    expect(parseStatementAmount('1,200')).toBe(120000);
    expect(parseStatementAmount('1.200')).toBe(120000);
    expect(parseStatementAmount('12,50')).toBe(1250);
  });

  it('ignores currency symbols and codes', () => {
    expect(parseStatementAmount('£42.10')).toBe(4210);
    expect(parseStatementAmount('42,10 €')).toBe(4210);
    expect(parseStatementAmount('EUR 42.10')).toBe(4210);
  });

  it('is null for anything it cannot read', () => {
    expect(parseStatementAmount('')).toBeNull();
    expect(parseStatementAmount('   ')).toBeNull();
    expect(parseStatementAmount('n/a')).toBeNull();
  });

  it('allows a zero-value line rather than silently dropping it', () => {
    // Zero is refused later, by the row builder — but it has to be *read* first, or a
    // line the bank really did post would vanish with no explanation.
    expect(parseStatementAmount('0.00')).toBe(0);
  });
});

describe('parseStatementDate', () => {
  it('reads ISO regardless of the day-first setting', () => {
    expect(parseStatementDate('2026-06-01', true)).toBe('2026-06-01');
    expect(parseStatementDate('2026-06-01', false)).toBe('2026-06-01');
  });

  it('obeys the caller about ambiguous dates rather than guessing', () => {
    // 03/04/2026 is the third of April in most of the world and the fourth of March in
    // the United States. Guessing misdates rows by up to eleven months while looking
    // entirely normal, so the screen asks and this obeys.
    expect(parseStatementDate('03/04/2026', true)).toBe('2026-04-03');
    expect(parseStatementDate('03/04/2026', false)).toBe('2026-03-04');
  });

  it('lets an impossible month settle it whichever way the flag points', () => {
    // Rescues a file whose convention the user got wrong: 25 cannot be a month.
    expect(parseStatementDate('25/12/2026', false)).toBe('2026-12-25');
    expect(parseStatementDate('12/25/2026', true)).toBe('2026-12-25');
  });

  it('accepts the separators exports actually use', () => {
    expect(parseStatementDate('01.06.2026')).toBe('2026-06-01');
    expect(parseStatementDate('01-06-2026')).toBe('2026-06-01');
    expect(parseStatementDate('1/6/2026')).toBe('2026-06-01');
  });

  it('expands a two-digit year', () => {
    expect(parseStatementDate('01/06/26')).toBe('2026-06-01');
    expect(parseStatementDate('01/06/99')).toBe('1999-06-01');
  });

  it('rejects a date that does not exist rather than rolling it over', () => {
    // `new Date(2026, 1, 31)` is the second of March. Storing that would silently
    // relabel a row nobody could then find.
    expect(parseStatementDate('31/02/2026')).toBeNull();
    expect(parseStatementDate('32/01/2026')).toBeNull();
    expect(parseStatementDate('00/01/2026')).toBeNull();
  });

  it('is null for anything unreadable', () => {
    expect(parseStatementDate('')).toBeNull();
    expect(parseStatementDate('last Tuesday')).toBeNull();
    expect(parseStatementDate('June 2026')).toBeNull();
  });
});

describe('buildRows', () => {
  const roles: ColumnRole[] = ['date', 'description', 'amount'];

  it('reads a signed amount column into a kind and a magnitude', () => {
    // Positive stays income, negative becomes spend — and the amount is stored as a
    // magnitude, because direction lives in the kind everywhere in this app.
    const { rows } = buildRows(
      [
        ['2026-06-01', 'Tesco', '-42.10'],
        ['2026-06-02', 'Salary', '3000.00'],
      ],
      { roles },
    );
    expect(rows).toEqual([
      { occurred_on: '2026-06-01', amount_cents: 4210, description: 'Tesco', kind: 'expense' },
      { occurred_on: '2026-06-02', amount_cents: 300000, description: 'Salary', kind: 'income' },
    ]);
  });

  it('can be told the file signs spending positive', () => {
    // Banks split about evenly on this, and inferring it from a sample is confidently
    // backwards for the whole file when the sample happens to be unrepresentative.
    const { rows } = buildRows([['2026-06-01', 'Tesco', '42.10']], {
      roles,
      positiveIsSpend: true,
    });
    expect(rows[0].kind).toBe('expense');
  });

  it('reads a debit and credit pair, ignoring the sign written inside', () => {
    const pair: ColumnRole[] = ['date', 'description', 'debit', 'credit'];
    const { rows } = buildRows(
      [
        ['2026-06-01', 'Tesco', '42.10', ''],
        ['2026-06-02', 'Salary', '', '3000.00'],
        // Some exports write the debit negative as well as putting it in the debit
        // column. The column has already said which way it goes.
        ['2026-06-03', 'Rent', '-950.00', ''],
      ],
      { roles: pair },
    );
    expect(rows.map((r) => [r.kind, r.amount_cents])).toEqual([
      ['expense', 4210],
      ['income', 300000],
      ['expense', 95000],
    ]);
  });

  it('reports what it could not read instead of dropping it', () => {
    // The worst version of this feature quietly skips the lines it did not understand:
    // the total looks plausible, the ledger is short, and nothing says so.
    const { rows, rejected } = buildRows(
      [
        ['2026-06-01', 'Tesco', '-42.10'],
        ['not a date', 'Mystery', '-5.00'],
        ['2026-06-03', 'Balance', 'n/a'],
        ['2026-06-04', 'Nothing happened', '0.00'],
      ],
      { roles },
    );
    expect(rows).toHaveLength(1);
    expect(rejected.map((r) => [r.line, r.reason])).toEqual([
      [2, 'No date'],
      [3, 'No amount'],
      [4, 'Zero amount'],
    ]);
  });

  it('gives a nameless line a description rather than refusing it', () => {
    const { rows } = buildRows([['2026-06-01', '   ', '-42.10']], { roles });
    expect(rows[0].description).toBe('Imported');
  });

  it('truncates a very long narrative rather than losing the transaction', () => {
    const { rows, rejected } = buildRows([['2026-06-01', 'x'.repeat(900), '-42.10']], { roles });
    expect(rejected).toEqual([]);
    expect(rows[0].description).toHaveLength(500);
  });

  it('passes the day-first setting through to every row', () => {
    const { rows } = buildRows([['03/04/2026', 'Tesco', '-42.10']], { roles, dayFirst: false });
    expect(rows[0].occurred_on).toBe('2026-03-04');
  });
});
