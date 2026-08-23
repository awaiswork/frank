import { useContext, useMemo } from 'react';
import { AuthContext } from '../auth/AuthContext';
import {
  conventionFor,
  formatForeign,
  formatMoney,
  moneyParts,
  parseAmountToCents,
  type Convention,
} from './money';

/**
 * The reporting currency, bound once, so no screen has to remember to pass it.
 *
 * `lib/money.ts` stays a pure module — no React, no context — which is what keeps its
 * tests running on node rather than jsdom and keeps the formatting logic testable
 * against a currency the signed-in user does not have. This hook is the only place the
 * two meet: it reads `user.currency` and hands back the same functions with that
 * argument already applied.
 *
 * **The fallback is EUR, and that is not the bug this replaced.** The old code hardcoded
 * a euro sign for a user whose currency was something else; this falls back only when
 * there is no user at all — a screen rendering before session restore finishes, or the
 * marketing-side routes. Nothing in that state is showing anybody's money.
 *
 * The context is read directly rather than through `useAuth`, which throws when no
 * provider is above it. That strictness is right for anything needing a *session* and
 * wrong here: this needs a currency, and "no provider" and "no user yet" are the same
 * situation with the same answer. Insisting otherwise made every component that renders
 * a figure untestable without standing up an auth provider first, which is a lot of
 * ceremony to assert that a number reads "1 247,30 €".
 */
export interface Money {
  /** ISO code, e.g. `GBP`. */
  code: string;
  /** The symbol, or the code where no symbol names this currency uniquely. */
  mark: string;
  /** Whether the mark belongs before the digits. */
  markLeads: boolean;
  convention: Convention;
  format: (cents: number, opts?: { signed?: boolean; symbol?: boolean }) => string;
  parts: (cents: number) => { negative: boolean; whole: string; fraction: string };
  /** An amount in a currency that is not the reporting one — `45,00 USD`. */
  foreign: (cents: number, currency: string) => string;
  parseAmount: (input: string) => number | null;
}

export function useMoney(): Money {
  const auth = useContext(AuthContext);
  const code = (auth?.user?.currency ?? 'EUR').toUpperCase();
  return useMemo(() => {
    const convention = conventionFor(code);
    return {
      code,
      mark: convention.mark,
      markLeads: convention.lead,
      convention,
      format: (cents, opts) => formatMoney(cents, { currency: code, ...opts }),
      parts: (cents) => moneyParts(cents, code),
      foreign: (cents, currency) => formatForeign(cents, currency, code),
      parseAmount: (input) => parseAmountToCents(input, code),
    };
  }, [code]);
}
