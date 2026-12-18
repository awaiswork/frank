import { describe, expect, it } from 'vitest';
import {
  conventionFor,
  formatForeign,
  formatMoney,
  moneyParts,
  parseAmountToCents,
  parseSignedAmountToCents,
  SUPPORTED_CURRENCIES,
} from './money';

const THIN_SPACE = String.fromCharCode(0x202f);
const NBSP = String.fromCharCode(0x00a0);
const MINUS = String.fromCharCode(0x2212);

const eur = (cents: number, opts?: { signed?: boolean; symbol?: boolean }) =>
  formatMoney(cents, { currency: 'EUR', ...opts });

describe('formatMoney in euros', () => {
  // These assertions are unchanged from before the formatter learned about other
  // currencies, on purpose: the whole point of a convention table rather than
  // `Intl.NumberFormat` was that every existing figure renders byte-for-byte as it did.
  it('formats whole and fractional cents with a comma decimal', () => {
    expect(eur(1230)).toBe(`12,30${NBSP}€`);
    expect(eur(5)).toBe(`0,05${NBSP}€`);
    expect(eur(0)).toBe(`0,00${NBSP}€`);
  });

  it('groups thousands with a thin space', () => {
    expect(eur(124730)).toBe(`1${THIN_SPACE}247,30${NBSP}€`);
    expect(eur(123456789)).toBe(`1${THIN_SPACE}234${THIN_SPACE}567,89${NBSP}€`);
  });

  it('uses a true minus sign for negatives and + only when asked', () => {
    expect(eur(-1230)).toBe(`${MINUS}12,30${NBSP}€`);
    expect(eur(1230, { signed: true })).toBe(`+12,30${NBSP}€`);
    expect(eur(0, { signed: true })).toBe(`+0,00${NBSP}€`);
  });
});

describe('formatMoney in other currencies', () => {
  it('puts a leading mark in front, with anglophone separators', () => {
    expect(formatMoney(124730, { currency: 'GBP' })).toBe('£1,247.30');
    expect(formatMoney(124730, { currency: 'USD' })).toBe('$1,247.30');
    expect(formatMoney(-1230, { currency: 'GBP' })).toBe(`${MINUS}£12.30`);
    expect(formatMoney(1230, { currency: 'GBP', signed: true })).toBe('+£12.30');
  });

  it('separates a lettered mark from the digits, and only a lettered one', () => {
    // `CHF1,247.30` runs together into neither a word nor a number. `£1,247.30` does not.
    expect(formatMoney(124730, { currency: 'CHF' })).toBe(`CHF${NBSP}1,247.30`);
    expect(formatMoney(124730, { currency: 'USD' })).toBe('$1,247.30');
  });

  it('keeps the sign outside a leading mark', () => {
    // `£−0.95` reads as a symbol with a stray dash after it.
    for (const code of ['GBP', 'USD', 'INR', 'CHF']) {
      expect(formatMoney(-95, { currency: code }).startsWith(MINUS)).toBe(true);
    }
  });

  it('keeps a trailing mark trailing', () => {
    expect(formatMoney(124730, { currency: 'PLN' })).toBe(`1${THIN_SPACE}247,30${NBSP}zł`);
  });

  it('falls back to the ISO code rather than guessing a symbol', () => {
    // SEK, NOK and DKK all write "kr"; every dollar writes "$". A guessed symbol would
    // be indistinguishable from a right one, so an unlisted currency shows its code.
    expect(formatMoney(1230, { currency: 'SEK' })).toBe(`12,30${NBSP}SEK`);
    expect(formatMoney(1230, { currency: 'CAD' })).toBe(`12,30${NBSP}CAD`);
    expect(formatMoney(1230, { currency: 'ZZZ' })).toBe(`12,30${NBSP}ZZZ`);
  });

  it('is case-insensitive about the code it is handed', () => {
    expect(formatMoney(1230, { currency: 'gbp' })).toBe(formatMoney(1230, { currency: 'GBP' }));
  });

  it('never renders a euro sign for a currency that is not the euro', () => {
    // The bug this whole parameter exists to prevent, asserted directly.
    for (const code of SUPPORTED_CURRENCIES) {
      const rendered = formatMoney(99_99, { currency: code });
      if (code !== 'EUR') expect(rendered).not.toContain('€');
    }
  });
});

describe('parseAmountToCents', () => {
  it('accepts comma and dot decimals and grouped input', () => {
    expect(parseAmountToCents('12,50')).toBe(1250);
    expect(parseAmountToCents('12.50')).toBe(1250);
    expect(parseAmountToCents('1 200')).toBe(120000);
    expect(parseAmountToCents('8,40 €')).toBe(840);
    expect(parseAmountToCents('5')).toBe(500);
  });

  it('rejects empty, zero, negative, and non-numeric input', () => {
    expect(parseAmountToCents('')).toBeNull();
    expect(parseAmountToCents('0')).toBeNull();
    expect(parseAmountToCents('-5')).toBeNull();
    expect(parseAmountToCents('abc')).toBeNull();
  });

  it('strips the active currency mark, so a formatted amount pastes back in', () => {
    expect(parseAmountToCents('£12.50', 'GBP')).toBe(1250);
    expect(parseAmountToCents('$1,200', 'USD')).toBe(1200_00);
    expect(parseAmountToCents(formatMoney(1250, { currency: 'GBP' }), 'GBP')).toBe(1250);
    expect(parseAmountToCents(formatMoney(1250, { currency: 'PLN' }), 'PLN')).toBe(1250);
  });

  it('round-trips its own output for every currency offered in the picker', () => {
    for (const code of SUPPORTED_CURRENCIES) {
      const rendered = formatMoney(1_234_56, { currency: code });
      expect(parseAmountToCents(rendered, code)).toBe(1_234_56);
    }
  });
});

describe('formatMoney symbol option', () => {
  it('omits the mark when asked', () => {
    expect(eur(400_00, { symbol: false })).toBe(eur(400_00).replace(`${NBSP}€`, ''));
    expect(eur(400_00, { symbol: false })).not.toContain('€');
    expect(formatMoney(400_00, { currency: 'GBP', symbol: false })).toBe('400.00');
  });

  it('is what a caller stripping " €" by hand was reaching for', () => {
    // The three call sites in Budgets used `.replace(' €', '')` with an ordinary
    // space. The € is preceded by U+00A0, so every one of them was a no-op — this
    // pins the difference so the shortcut cannot come back unnoticed.
    const withSymbol = eur(400_00);
    expect(withSymbol.replace(' €', '')).toBe(withSymbol);
    expect(eur(400_00, { symbol: false })).not.toBe(withSymbol);
  });

  it('keeps the sign and the grouping either way', () => {
    expect(eur(-1_234_56, { signed: true, symbol: false })).toBe(
      eur(-1_234_56, { signed: true }).replace(`${NBSP}€`, ''),
    );
  });
});

describe('moneyParts', () => {
  it('splits into whole units and the fraction, grouped by the currency', () => {
    expect(moneyParts(124730, 'EUR')).toEqual({
      negative: false,
      whole: `1${THIN_SPACE}247`,
      fraction: '30',
    });
    expect(moneyParts(124730, 'GBP')).toEqual({
      negative: false,
      whole: '1,247',
      fraction: '30',
    });
    expect(moneyParts(-5, 'EUR')).toEqual({ negative: true, whole: '0', fraction: '05' });
  });
});

describe('formatForeign', () => {
  it('marks a foreign amount with its ISO code, in the readers own digit style', () => {
    expect(formatForeign(4500, 'USD', 'EUR')).toBe(`45,00${NBSP}USD`);
    expect(formatForeign(4500, 'USD', 'GBP')).toBe(`45.00${NBSP}USD`);
  });

  it('never uses a symbol, however well known', () => {
    // A `$` beside the reader's own amounts cannot say *which* dollar, and a `£` next
    // to a euro figure reads as the reader's own money. The code is the job here.
    expect(formatForeign(4500, 'GBP', 'EUR')).toContain('GBP');
    expect(formatForeign(4500, 'GBP', 'EUR')).not.toContain('£');
  });
});

describe('conventionFor', () => {
  it('gives every picker currency a mark and a separator pair', () => {
    for (const code of SUPPORTED_CURRENCIES) {
      const c = conventionFor(code);
      expect(c.mark).toBeTruthy();
      expect(c.decimal).toBeTruthy();
      expect(c.group).toBeTruthy();
      expect(c.decimal).not.toBe(c.group);
    }
  });
});

describe('parseSignedAmountToCents', () => {
  it('keeps the sign — an overdraft opens negative', () => {
    expect(parseSignedAmountToCents('-250')).toBe(-25000);
    expect(parseSignedAmountToCents('-12,50')).toBe(-1250);
    expect(parseSignedAmountToCents('1 200')).toBe(120000);
  });

  it('accepts zero, which a balance legitimately is', () => {
    expect(parseSignedAmountToCents('0')).toBe(0);
    expect(parseSignedAmountToCents('0,00')).toBe(0);
    expect(parseSignedAmountToCents('-0')).toBe(0);
  });

  it('round-trips its own formatted negatives, which use U+2212, not a hyphen', () => {
    for (const code of ['EUR', 'GBP', 'USD', 'PLN']) {
      const rendered = formatMoney(-1_234_56, { currency: code });
      expect(rendered).toContain('\u2212');
      expect(parseSignedAmountToCents(rendered, code)).toBe(-1_234_56);
    }
  });

  it('reports unreadable input instead of reading it as zero', () => {
    expect(parseSignedAmountToCents('')).toBeNull();
    expect(parseSignedAmountToCents('-')).toBeNull();
    expect(parseSignedAmountToCents('--5')).toBeNull();
    expect(parseSignedAmountToCents('abc')).toBeNull();
    expect(parseSignedAmountToCents('5-')).toBeNull();
  });
});
