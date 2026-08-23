import { useState } from 'react';
import { useInsights } from '../api/hooks';
import type { MonthTotals } from '../api/types';
import { Money } from '../components/Money';
import { FranklyCallout } from '../components/bits';
import { MonthSwitcher } from '../components/MonthSwitcher';
import { Card, EmptyState } from '../components/ui';
import { categoryColor } from '../lib/categoryColor';
import { currentMonth } from '../lib/date';
import { useMoney } from '../lib/useMoney';

const R = 42;
const CIRC = 2 * Math.PI * R;

export function Insight() {
  const money = useMoney();
  const [month, setMonth] = useState(currentMonth());
  const insights = useInsights(month);

  const spend = (insights.data?.spend_by_category ?? []).filter((s) => s.spent_cents > 0);
  const mom = insights.data?.month_over_month ?? [];

  const thisTotal = spend.reduce((a, s) => a + s.spent_cents, 0);
  const prevTotal = mom.reduce((a, m) => a + m.prev_month_cents, 0);
  const delta = thisTotal - prevTotal;

  const movers = [...mom]
    .filter((m) => m.delta_cents !== 0)
    .sort((a, b) => Math.abs(b.delta_cents) - Math.abs(a.delta_cents));
  const topIncrease = movers.find((m) => m.delta_cents > 0) ?? null;
  const maxAbs = movers.length ? Math.abs(movers[0].delta_cents) : 1;

  // Donut segments — offset is the prefix sum of the slices before this one.
  const frac = (cents: number) => (thisTotal > 0 ? cents / thisTotal : 0);
  const donut = spend.map((s, i) => {
    const before = spend.slice(0, i).reduce((a, x) => a + frac(x.spent_cents), 0);
    const f = frac(s.spent_cents);
    return {
      color: categoryColor(s.category_name, s.color),
      dash: `${f * CIRC} ${CIRC - f * CIRC}`,
      offset: -before * CIRC,
    };
  });

  const headline =
    thisTotal === 0
      ? 'Nothing logged yet this month.'
      : prevTotal === 0
        ? 'Your first month with Frankly.'
        : delta < 0
          ? 'A lighter month than last.'
          : delta > 0
            ? "Spending's up this month."
            : 'Holding steady with last month.';

  return (
    <section className="animate-fade-up mx-auto flex max-w-[680px] flex-col gap-3.5">
      <div className="flex items-center justify-between">
        <div className="text-[12.5px] font-bold tracking-[0.14em] text-muted uppercase">
          Your month
        </div>
        <MonthSwitcher month={month} onChange={setMonth} />
      </div>

      <h1 className="font-display text-[30px] leading-[1.15] font-semibold tracking-[-0.02em] text-balance">
        {headline}
      </h1>

      <MonthLedger totals={insights.data?.totals ?? null} />

      {thisTotal === 0 ? (
        <EmptyState title="No spending to analyse" hint="Log a few transactions and check back." />
      ) : (
        <>
          <p className="text-[16px] leading-relaxed text-ink-2 text-pretty">
            You've spent <Num className="text-ink">{money.format(thisTotal)}</Num> this month
            {prevTotal > 0 && (
              <>
                {' — '}
                <Num className={delta <= 0 ? 'text-go' : 'text-over'}>
                  {money.format(Math.abs(delta))}
                </Num>{' '}
                {delta <= 0 ? 'less' : 'more'} than last month
              </>
            )}
            .{' '}
            {topIncrease && (
              <>
                The line to watch is {topIncrease.category_name ?? 'uncategorised'}: up{' '}
                <Num className="text-over">{money.format(topIncrease.delta_cents)}</Num>.
              </>
            )}
          </p>

          {/* Where it went */}
          <Card>
            <h2 className="mb-[18px] text-[14px] font-semibold">Where it went</h2>
            <div className="flex flex-wrap items-center gap-7">
              <svg viewBox="0 0 100 100" width="132" height="132" className="shrink-0 -rotate-90">
                {donut.map((d, i) => (
                  <circle
                    key={i}
                    cx="50"
                    cy="50"
                    r={R}
                    fill="none"
                    stroke={d.color}
                    strokeWidth="13"
                    strokeDasharray={d.dash}
                    strokeDashoffset={d.offset}
                  />
                ))}
              </svg>
              {/* `basis-[200px]` rather than `min-w-[200px]`: the legend still
                  wraps below the donut at the same point, but it no longer
                  carries a 200px floor it can never go under. */}
              <div className="flex min-w-0 flex-1 basis-[200px] flex-col gap-[11px]">
                {spend.map((s) => (
                  <div key={s.category_id ?? 'unc'} className="flex items-center gap-2.5">
                    <span
                      className="h-[9px] w-[9px] shrink-0 rounded-full"
                      style={{ background: categoryColor(s.category_name, s.color) }}
                    />
                    <span className="min-w-0 flex-1 truncate text-[13.5px] text-ink-2">
                      {s.category_name ?? 'Uncategorised'}
                    </span>
                    <span className="num shrink-0 text-[13.5px] text-muted">
                      {Math.round((s.spent_cents / thisTotal) * 100)}%
                    </span>
                    <Amount value={money.format(s.spent_cents)} />
                  </div>
                ))}
              </div>
            </div>
          </Card>

          {/* What changed */}
          {movers.length > 0 && (
            <Card>
              <h2 className="mb-[18px] text-[14px] font-semibold">What changed vs last month</h2>
              <div className="flex flex-col gap-3.5">
                {movers.slice(0, 5).map((m) => {
                  const up = m.delta_cents > 0;
                  return (
                    <div key={m.category_id ?? 'unc'} className="flex items-center gap-3.5">
                      <span className="w-24 shrink-0 truncate text-[13.5px]">
                        {m.category_name ?? 'Uncategorised'}
                      </span>
                      <div className="relative h-2 flex-1 overflow-hidden rounded-full bg-inset">
                        <div
                          className="absolute inset-y-0 left-0 rounded-full"
                          style={{
                            width: `${(Math.abs(m.delta_cents) / maxAbs) * 100}%`,
                            background: up ? 'var(--over)' : 'var(--go)',
                          }}
                        />
                      </div>
                      <Amount
                        value={money.format(m.delta_cents, { signed: true })}
                        color={up ? 'var(--over)' : 'var(--go)'}
                      />
                    </div>
                  );
                })}
              </div>
            </Card>
          )}

          {topIncrease && (
            <FranklyCallout>
              If you want one thing to act on: keep an eye on{' '}
              {topIncrease.category_name ?? 'that category'} next month — it's where the creep is.
            </FranklyCallout>
          )}
        </>
      )}
    </section>
  );
}

/**
 * What the month actually did: in, out, and the difference.
 *
 * The plainest question a money app can be asked, and until now the closest thing to an
 * answer was safe-to-spend — which is a *forecast*, and deliberately not this. It
 * subtracts budgets still unspent and money set aside for goals, so it answers "what can
 * I still spend", not "what happened".
 *
 * Transfers and corrections are outside both figures by allow-list, which is what makes
 * the pair meaningful: moving your own money between accounts is not a month that went
 * well, and neither is the ledger admitting it drifted.
 */
function MonthLedger({ totals }: { totals: MonthTotals | null }) {
  if (!totals || totals.entry_count === 0) return null;
  const up = totals.net_cents > 0;

  return (
    <Card className="flex flex-wrap items-end justify-between gap-x-6 gap-y-3">
      <div>
        <div className="text-[12.5px] text-muted">Came in</div>
        <Money cents={totals.income_cents} tone="go" className="!text-[20px] font-semibold" />
      </div>
      <div>
        <div className="text-[12.5px] text-muted">Went out</div>
        <Money cents={totals.spent_cents} className="!text-[20px] font-semibold" />
      </div>
      <div className="text-right">
        <div className="text-[12.5px] text-muted">
          {totals.net_cents === 0 ? 'Level' : up ? 'Kept' : 'Short by'}
        </div>
        <Money
          cents={Math.abs(totals.net_cents)}
          tone={totals.net_cents === 0 ? 'muted' : up ? 'go' : 'over'}
          className="!text-[20px] font-semibold"
        />
      </div>
      <p className="w-full text-[12px] leading-snug text-muted">
        What this month actually did, from <span className="num">{totals.entry_count}</span>{' '}
        {totals.entry_count === 1 ? 'entry' : 'entries'} — not a forecast. Money moved between your
        own accounts isn't counted either way.
      </p>
    </Card>
  );
}

function Num({ children, className = '' }: { children: React.ReactNode; className?: string }) {
  return <span className={`num font-bold ${className}`}>{children}</span>;
}

/**
 * The right-hand figure in a legend or mover row.
 *
 * This used to be `w-[72px]` with `whitespace-nowrap` — a box fixed at 72px
 * around content that cannot break, so anything longer simply painted outside
 * it and grew the document while the box itself still measured 72px. (That's
 * why the overflow had no visible culprit.) Now 72px is the *floor*: the column
 * still lines up at ordinary amounts, and an unusually large one truncates with
 * the full value on the title rather than setting the width of the page.
 */
function Amount({ value, color }: { value: string; color?: string }) {
  return (
    <span
      title={value}
      style={color ? { color } : undefined}
      className="num min-w-[72px] shrink truncate text-right text-[13.5px] font-bold"
    >
      {value}
    </span>
  );
}
