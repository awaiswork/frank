import { useMemo, useState } from 'react';
import {
  useAccounts,
  useCategories,
  useDeleteTransaction,
  useTransactionPages,
} from '../api/hooks';
import type { Category, Transaction } from '../api/types';
import { useCapture } from '../capture/useCapture';
import { CategoryAvatar } from '../components/CategoryAvatar';
import { AiBadge } from '../components/bits';
import { Money } from '../components/Money';
import { Button, Card } from '../components/ui';
import { currentMonth, monthLabel, shiftMonth } from '../lib/date';
import { dayNet } from '../lib/net';
import { useMoney } from '../lib/useMoney';

function dayHeading(iso: string): string {
  const [y, m, d] = iso.split('-').map(Number);
  const that = new Date(y, m - 1, d);
  const now = new Date();
  const diff = Math.round(
    (new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() - that.getTime()) /
      86_400_000,
  );
  if (diff === 0) return 'Today';
  if (diff === 1) return 'Yesterday';
  return that.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'long' });
}

export function Transactions() {
  const money = useMoney();
  const [month, setMonth] = useState(currentMonth());
  const capture = useCapture();
  const [q, setQ] = useState('');
  const [categoryId, setCategoryId] = useState<string | null>(null);
  const categories = useCategories();
  const accounts = useAccounts(true); // archived included: their history still shows
  const accountNames = useMemo(
    () => new Map((accounts.data?.accounts ?? []).map((a) => [a.id, a.name])),
    [accounts.data],
  );
  const transactions = useTransactionPages({
    month,
    q: q.trim() || undefined,
    categoryId: categoryId ?? undefined,
  });
  // Every page fetched so far, and what the server says the month actually holds. The
  // two are separate on purpose: `loaded.length` is what is on screen and `total` is
  // what exists, and the whole bug this replaced was treating the first for the second.
  const loaded = useMemo(
    () => transactions.data?.pages.flatMap((p) => p.items) ?? [],
    [transactions.data],
  );
  const total = transactions.data?.pages[0]?.total ?? 0;

  const catById = useMemo(() => {
    const map = new Map<string, Category>();
    for (const c of categories.data ?? []) map.set(c.id, c);
    return map;
  }, [categories.data]);

  const groups = useMemo(() => {
    const map = new Map<string, Transaction[]>();
    for (const t of loaded) {
      const arr = map.get(t.occurred_on) ?? [];
      arr.push(t);
      map.set(t.occurred_on, arr);
    }
    return [...map.entries()].sort((a, b) => (a[0] < b[0] ? 1 : -1));
  }, [loaded]);

  const expenseCats = (categories.data ?? []).filter((c) => c.kind === 'expense');

  return (
    <section className="animate-fade-up mx-auto flex max-w-[760px] flex-col gap-[18px]">
      {/* Header. Wraps rather than insisting both halves share a line: the month
          nav can't shrink (arrows plus a nowrap label), so below ~430px the
          search box drops to its own row instead of pushing the page sideways. */}
      <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-3">
        <div className="flex items-center gap-3">
          <button
            aria-label="Previous month"
            onClick={() => setMonth(shiftMonth(month, -1))}
            className="grid h-[34px] w-[34px] place-items-center rounded-[9px] border border-line-2 bg-surface text-ink-2 hover:text-ink"
          >
            ‹
          </button>
          <h1 className="font-display text-[22px] font-semibold tracking-[-0.02em] whitespace-nowrap">
            {monthLabel(month)}
          </h1>
          <button
            aria-label="Next month"
            onClick={() => setMonth(shiftMonth(month, 1))}
            className="grid h-[34px] w-[34px] place-items-center rounded-[9px] border border-line-2 bg-surface text-ink-2 hover:text-ink"
          >
            ›
          </button>
        </div>
        <div className="flex min-w-0 flex-1 basis-[200px] items-center gap-2.5 rounded-[11px] border border-line-2 bg-surface px-3 py-2 sm:max-w-[230px] sm:flex-none">
          <svg
            width="16"
            height="16"
            viewBox="0 0 24 24"
            fill="none"
            stroke="var(--muted)"
            strokeWidth="2"
            strokeLinecap="round"
          >
            <circle cx="11" cy="11" r="7" />
            <path d="m21 21-4.3-4.3" />
          </svg>
          <input
            value={q}
            onChange={(e) => setQ(e.target.value)}
            placeholder="Search"
            className="min-w-0 flex-1 bg-transparent text-[14px] text-ink placeholder:text-faint focus:outline-none"
          />
        </div>
      </div>

      {/* Category chips */}
      <div className="flex flex-wrap gap-2">
        <Chip label="All" active={categoryId === null} onClick={() => setCategoryId(null)} />
        {expenseCats.map((c) => (
          <Chip
            key={c.id}
            label={c.name}
            active={categoryId === c.id}
            onClick={() => setCategoryId(c.id)}
          />
        ))}
      </div>

      {groups.length === 0 ? (
        <Card className="px-6 py-12 text-center">
          <div className="text-[16px] font-semibold text-ink">Nothing here</div>
          <div className="mt-1 text-[14px] text-muted">
            {q || categoryId ? 'No transactions match that.' : 'Nothing logged this month yet.'}
          </div>
          {!q && !categoryId && (
            <button
              onClick={() => capture.open()}
              className="mt-5 inline-flex h-11 items-center justify-center rounded-input bg-ink px-5 text-[14.5px] font-semibold text-paper hover:opacity-90"
            >
              Log your first one
            </button>
          )}
        </Card>
      ) : (
        <div className="flex flex-col gap-[22px]">
          {groups.map(([day, items]) => {
            const net = dayNet(items);
            return (
              <div key={day}>
                <div className="mb-2 flex items-center justify-between px-0.5">
                  <span className="text-[12.5px] font-bold tracking-[0.06em] text-muted uppercase">
                    {dayHeading(day)}
                  </span>
                  <span className="num text-[12.5px] font-semibold text-muted">
                    {money.format(net, { signed: true })}
                  </span>
                </div>
                <Card className="p-0">
                  {items.map((t) => (
                    <Row
                      key={t.id}
                      tx={t}
                      category={t.category_id ? (catById.get(t.category_id) ?? null) : null}
                      accountNames={accountNames}
                    />
                  ))}
                </Card>
              </div>
            );
          })}
          {/* What is on screen, and what there is. The list used to end here with no
              hint that it had stopped short — fifty entries and a clean bottom edge read
              as a finished month. Saying both numbers costs one line and removes the
              only way this screen could mislead. */}
          <div className="flex flex-col items-center gap-3 pt-1 pb-2">
            <p className="text-[13px] text-muted">
              Showing <span className="num">{loaded.length}</span> of{' '}
              <span className="num">{total}</span>
              {total === 1 ? ' entry' : ' entries'}
              {` in ${monthLabel(month)}`}.
            </p>
            {transactions.hasNextPage && (
              <Button
                variant="secondary"
                onClick={() => void transactions.fetchNextPage()}
                disabled={transactions.isFetchingNextPage}
              >
                {transactions.isFetchingNextPage ? 'Loading…' : 'Show more'}
              </Button>
            )}
          </div>
        </div>
      )}
    </section>
  );
}

function Chip({ label, active, onClick }: { label: string; active: boolean; onClick: () => void }) {
  return (
    <button
      onClick={onClick}
      className={`rounded-full border px-3.5 py-[7px] text-[13px] font-semibold whitespace-nowrap transition-colors ${
        active
          ? 'border-ink bg-ink text-paper'
          : 'border-line-2 bg-surface text-ink-2 hover:text-ink'
      }`}
    >
      {label}
    </button>
  );
}

function Row({
  tx,
  category,
  accountNames,
}: {
  tx: Transaction;
  category: Category | null;
  accountNames: Map<string, string>;
}) {
  const money = useMoney();
  const del = useDeleteTransaction();
  const capture = useCapture();
  const income = tx.kind === 'income';
  const transfer = tx.kind === 'transfer';
  const refund = tx.kind === 'refund';
  const correction = tx.kind === 'adjustment_up' || tx.kind === 'adjustment_down';
  const label = tx.merchant ?? tx.description;

  // For a transfer the two accounts *are* the information — "moved between accounts"
  // only restates the row. Falls back to the generic line if an account has since been
  // deleted out from under it.
  const from = accountNames.get(tx.account_id ?? '');
  const to = accountNames.get(tx.counter_account_id ?? '');
  // Shown under the row rather than instead of the figure: what reached the reports is
  // what left your account, and the foreign amount is the receipt for it.
  const foreign =
    tx.currency && tx.base_amount_cents !== tx.amount_cents
      ? money.foreign(tx.amount_cents, tx.currency)
      : null;

  const subtitle = transfer
    ? from && to
      ? `${from} → ${to}`
      : 'Moved between accounts'
    : correction
      ? // Says what it is without pretending to know why the ledger drifted.
        `Balance correction${from ? ` · ${from}` : ''}`
      : refund
        ? `Refunded${category ? ` · ${category.name}` : ''}`
        : (category?.name ?? 'Uncategorised');
  return (
    <div className="group flex items-center gap-[13px] border-b border-line px-4 py-[13px] last:border-0">
      <CategoryAvatar
        initial={label.charAt(0).toUpperCase()}
        category={category?.name ?? null}
        size={36}
      />
      <div className="min-w-0 flex-1">
        <div className="flex items-center gap-[7px] text-[14.5px] font-semibold text-ink">
          {/* Truncates rather than widening the row — so the full name has to
              stay reachable. Merchant names are arbitrary user text and are the
              one thing here with no upper bound on length. */}
          <span className="truncate" title={label}>
            {label}
          </span>
          {tx.source === 'nl_parse' && <AiBadge />}
        </div>
        {/* Two account names and an arrow outrun a 320px row, and this line has the
            least space in it. Same answer as the merchant name above: truncate, but
            keep the whole thing reachable. */}
        {/* The foreign amount leads. On a 320px row this line truncates, and what
            gets cut is whatever comes last — so putting "Uncategorised" first hid the
            one thing that made the row worth a second look. A category is guessable
            from the name; what you actually paid is not. */}
        <div
          className="truncate text-[12.5px] text-muted"
          title={foreign ? `${foreign} · ${subtitle}` : transfer ? subtitle : undefined}
        >
          {foreign && <span className="text-ink-2">{foreign}</span>}
          {foreign && category ? ` · ${category.name}` : foreign ? '' : subtitle}
        </div>
      </div>
      {/* You refund *a purchase*, so this opens on that purchase's amount, category
          and account. Retyping what the row already says would be more work and less
          accurate. Offered only on spending — there is nothing to give back on income,
          a move between accounts, or a correction. */}
      {tx.kind === 'expense' && (
        <button
          type="button"
          aria-label="Refund this"
          onClick={() =>
            capture.open({
              kind: 'refund',
              amountCents: tx.amount_cents,
              categoryId: tx.category_id,
              accountId: tx.account_id,
              description: tx.merchant ?? tx.description,
            })
          }
          // `hidden` below sm, not merely transparent: an invisible button still
          // reserves its width, and on a 320px row that width comes straight out of
          // the merchant name — "jacket" was rendering as "j…". Above sm there is room
          // for it to sit invisible until hover. Phones reach a refund through the
          // capture sheet's own Refund mode instead.
          className="hidden text-[12px] font-semibold text-faint opacity-0 transition-opacity group-hover:opacity-100 hover:text-ink-2 sm:inline-block"
        >
          Refund
        </button>
      )}
      <button
        type="button"
        aria-label="Delete transaction"
        disabled={del.isPending}
        onClick={() => del.mutate(tx.id)}
        className="text-[16px] leading-none text-faint opacity-0 transition-opacity group-hover:opacity-100 hover:text-over disabled:opacity-40"
      >
        ×
      </button>
      <Money
        cents={
          transfer || correction
            ? tx.amount_cents
            : income || refund
              ? tx.base_amount_cents
              : -tx.base_amount_cents
        }
        signed={income || refund}
        // A refund is money coming back, so it reads like income. A transfer or a
        // correction is neither a gain nor a loss, so it gets no colour and no sign.
        tone={transfer || correction ? 'muted' : income || refund ? 'go' : 'default'}
        className="!text-[15.5px] font-semibold"
      />
    </div>
  );
}
