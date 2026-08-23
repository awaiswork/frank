import { Link } from 'react-router-dom';
import { useBudgets, useCategories, useInsights, useTransactions } from '../api/hooks';
import type { Category } from '../api/types';
import { BudgetBar } from '../components/BudgetBar';
import { Capture } from '../components/Capture';
import { CategoryAvatar } from '../components/CategoryAvatar';
import { FranklyDaily } from '../components/FranklyDaily';
import { AiBadge, RetryLine } from '../components/bits';
import { Money } from '../components/Money';
import { Card, EmptyState } from '../components/ui';
import { categoryColor } from '../lib/categoryColor';
import { currentMonth, relativeDay } from '../lib/date';
import { MINUS_SIGN } from '../lib/money';
import { useMoney } from '../lib/useMoney';
import { useCountUp } from '../lib/useCountUp';

export function Home() {
  const money = useMoney();
  const month = currentMonth();
  const insights = useInsights(month);
  const budgets = useBudgets(month);
  const transactions = useTransactions({ month });
  const categories = useCategories();

  const catById = new Map<string, Category>((categories.data ?? []).map((c) => [c.id, c]));
  const catName = (id: string | null) => (id ? (catById.get(id)?.name ?? null) : null);

  const safe = insights.data?.safe_to_spend;
  const safeCents = safe?.safe_to_spend_cents ?? 0;
  const animatedCents = useCountUp(safeCents);
  const parts = safe ? money.parts(animatedCents) : null;

  const today = new Date();
  const daysInMonth = new Date(today.getFullYear(), today.getMonth() + 1, 0).getDate();
  const daysLeft = daysInMonth - today.getDate();
  const elapsedPct = (today.getDate() / daysInMonth) * 100;
  const monthName = today.toLocaleDateString('en-GB', { month: 'long' });
  const perDay = safe && daysLeft > 0 ? Math.max(0, safe.safe_to_spend_cents) / daysLeft : 0;

  const recent = (transactions.data?.items ?? []).slice(0, 5);

  return (
    <div className="animate-fade-up flex flex-col gap-[18px]">
      <FranklyDaily />

      {/* Safe-to-spend hero. With no income on file the figure is just negative
          spend, so we show what we actually know and ask for the missing number
          rather than printing a confident 0,00 €. */}
      <Card className="px-6 py-7 sm:px-8 sm:py-[30px]">
        <div className="text-[13px] font-semibold tracking-[0.12em] text-muted uppercase">
          {safe && !safe.income_known ? 'Spent this month' : 'Safe to spend'}
        </div>
        {safe && !safe.income_known ? (
          <NeedsIncome spentCents={safe.spent_cents} monthName={monthName} />
        ) : parts ? (
          <>
            {/* One font-size drives the figure; the other two are `em` of it, so
                the design's 56/28/24 and 84/38/32 ratios survive at any size.
                It scales against the *card* (`cqi`), not the window, because the
                same hero has to work in a full-width card and a narrow column —
                and it caps at the redlined sizes, so 375px and up look exactly
                as designed. Money can never wrap (`lib/money.ts` groups with
                U+202F, a no-break space), so `truncate` is the backstop: past
                roughly a million the figure clips instead of widening the page,
                with the full value on the row's title. */}
            <HeroAmount cents={animatedCents} />
            <div className="mt-1.5 text-[14.5px] text-ink-2">
              for the rest of {monthName} · <span className="num">{daysLeft}</span> days to go.{' '}
              {perDay > 0 && (
                <span className="text-muted">
                  That's about <Money cents={perDay} tone="muted" className="!text-[14.5px]" /> a
                  day.
                </span>
              )}{' '}
              {/* Recurring items are held back from the figure above, so say so. A
                  hero number that drops by a month's rent with nothing to explain it
                  is exactly the unexplained movement this app must never show. */}
              {(safe?.upcoming_cents ?? 0) > 0 && (
                <span className="text-muted">
                  <Money cents={safe!.upcoming_cents} tone="muted" className="!text-[14.5px]" /> of
                  repeating bills is already held back.
                </span>
              )}
            </div>
            <MonthPulse elapsedPct={elapsedPct} daysInMonth={daysInMonth} monthName={monthName} />
          </>
        ) : insights.isError ? (
          <div className="mt-3">
            <RetryLine
              message="Couldn't reach the server."
              onRetry={() => void insights.refetch()}
            />
          </div>
        ) : (
          <p className="mt-3 text-muted">Loading…</p>
        )}
      </Card>

      <Capture />

      {/* Recent + Budgets glance. `minmax(0, …)` rather than a bare `1.15fr`:
          an `fr` track floors at min-content, so the longest merchant name in
          the list would set the column's width and push the page wider. The
          ratio is unchanged — the tracks just gained permission to shrink. */}
      <div className="grid grid-cols-1 gap-[18px] lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
        <Card className="p-0">
          <div className="flex items-center justify-between px-[22px] pt-5 pb-1">
            <h2 className="text-[15px] font-semibold text-ink">Recent</h2>
            <span className="text-[13px] text-muted">last few</span>
          </div>
          <div className="px-[22px] pb-2">
            {recent.length > 0 ? (
              recent.map((t) => {
                const income = t.kind === 'income';
                const label = t.merchant ?? t.description;
                return (
                  <div
                    key={t.id}
                    className="flex items-center gap-[13px] border-b border-line py-3 last:border-0"
                  >
                    <CategoryAvatar
                      initial={label.charAt(0).toUpperCase()}
                      category={catName(t.category_id)}
                    />
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center gap-[7px] text-[14.5px] font-semibold text-ink">
                        <span className="truncate" title={label}>
                          {label}
                        </span>
                        {t.source === 'nl_parse' && <AiBadge />}
                      </div>
                      <div className="text-[12.5px] text-muted">
                        {catName(t.category_id) ?? 'Uncategorised'} · {relativeDay(t.occurred_on)}
                      </div>
                    </div>
                    <Money
                      cents={income ? t.base_amount_cents : -t.base_amount_cents}
                      signed={income}
                      tone={income ? 'go' : 'default'}
                      className="!text-[16px] font-semibold"
                    />
                  </div>
                );
              })
            ) : (
              <p className="py-6 text-center text-[14px] text-muted">
                No transactions yet this month.
              </p>
            )}
          </div>
        </Card>

        <Card className="p-0">
          <div className="flex items-center justify-between px-[22px] pt-5 pb-3.5">
            <h2 className="text-[15px] font-semibold text-ink">Budgets</h2>
            {budgets.data && budgets.data.some((b) => !b.on_track) && (
              <span className="text-[12.5px] font-semibold text-wait">running hot</span>
            )}
          </div>
          <div className="flex flex-col gap-4 px-[22px] pb-5">
            {budgets.data && budgets.data.length > 0 ? (
              budgets.data.slice(0, 4).map((b) => (
                <div key={b.category_id}>
                  <div className="mb-[7px] flex items-center justify-between">
                    <div className="flex items-center gap-2 text-[14px] font-semibold text-ink">
                      <span
                        className="h-[9px] w-[9px] rounded-full"
                        style={{ background: categoryColor(b.category_name, b.color) }}
                      />
                      {b.category_name}
                    </div>
                    <div className="num text-[13px] text-muted">
                      <Money cents={b.spent_cents} tone="muted" className="!text-[13px]" /> /{' '}
                      <Money cents={b.limit_cents} tone="muted" className="!text-[13px]" />
                    </div>
                  </div>
                  <BudgetBar budget={b} />
                </div>
              ))
            ) : (
              <EmptyState title="No budgets yet" hint="Set monthly limits on the Budgets tab." />
            )}
          </div>
        </Card>
      </div>
    </div>
  );
}

/**
 * The honest hero for someone who hasn't told us what they earn. Shows the one
 * number we can stand behind (what they've actually spent) and routes them to the
 * setting that unlocks the rest.
 */
/**
 * The one big figure, in the reader's own currency.
 *
 * Extracted because it appeared twice with the decimal separator and the euro sign
 * spelled into the markup — the safe-to-spend hero and the "no income yet" hero were
 * the same design typed out twice, so a currency fix had to be made twice or be half
 * made. Both the separator and the mark now come from the convention, and the mark
 * moves to the front for the currencies that write it there.
 *
 * `truncate` on the whole-units span is the backstop the fluid type needs: money can
 * never wrap (`lib/money.ts` groups with no-break spaces), so past roughly a million the
 * figure clips rather than widening the page, with the full value on the title.
 */
function HeroAmount({ cents }: { cents: number }) {
  const money = useMoney();
  const parts = money.parts(cents);
  const mark = (
    <span
      className={
        money.markLeads
          ? 'mt-[5px] mr-1 shrink-0 text-[0.5em] font-medium text-muted sm:mt-[7px] sm:text-[0.45em]'
          : 'mt-[7px] ml-1.5 shrink-0 text-[0.4286em] font-medium text-muted sm:mt-[9px] sm:text-[0.381em]'
      }
    >
      {money.mark}
    </span>
  );
  return (
    <div
      title={money.format(cents)}
      className="num mt-2 flex min-w-0 items-start gap-0.5 leading-[0.9] text-[clamp(2rem,19.5cqi,3.5rem)] sm:text-[clamp(2.5rem,16cqi,5.25rem)]"
    >
      {money.markLeads && mark}
      <span
        className="min-w-0 truncate font-semibold tracking-[-0.03em]"
        style={{ color: parts.negative ? 'var(--over)' : 'var(--ink)' }}
      >
        {parts.negative ? MINUS_SIGN : ''}
        {parts.whole}
      </span>
      <span className="mt-1.5 shrink-0 text-[0.5em] font-semibold text-ink-2 sm:text-[0.4524em]">
        {money.convention.decimal}
        {parts.fraction}
      </span>
      {!money.markLeads && mark}
    </div>
  );
}

function NeedsIncome({ spentCents, monthName }: { spentCents: number; monthName: string }) {
  return (
    <>
      {/* Same fluid hero as the safe-to-spend figure above — see the note there. */}
      <HeroAmount cents={useCountUp(spentCents)} />
      <p className="mt-2 max-w-[46ch] text-[14.5px] leading-relaxed text-ink-2">
        That's everything you've logged in {monthName}. Tell Frankly your monthly income and it can
        work out what's actually safe to spend.
      </p>
      <Link
        to="/settings"
        className="mt-4 inline-flex h-11 items-center justify-center rounded-input bg-ink px-5 text-[14.5px] font-semibold text-paper transition-opacity hover:opacity-90"
      >
        Add your income
      </Link>
    </>
  );
}

function MonthPulse({
  elapsedPct,
  daysInMonth,
  monthName,
}: {
  elapsedPct: number;
  daysInMonth: number;
  monthName: string;
}) {
  return (
    <div className="mt-5">
      <div className="relative h-1.5 overflow-hidden rounded-full bg-inset">
        <div
          className="absolute inset-y-0 left-0 rounded-full"
          style={{
            width: `${elapsedPct}%`,
            background: 'linear-gradient(90deg, var(--line-2), var(--ink-2))',
          }}
        />
        <div
          className="absolute -top-[3px] h-3 w-0.5 rounded-sm bg-ink"
          style={{ left: `${elapsedPct}%` }}
        />
      </div>
      <div className="mt-[7px] flex justify-between text-[11.5px] text-muted">
        <span>{monthName} 1</span>
        <span>today</span>
        <span>
          {monthName} {daysInMonth}
        </span>
      </div>
    </div>
  );
}
