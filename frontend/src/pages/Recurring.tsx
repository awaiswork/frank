import { useState, type FormEvent } from 'react';
import {
  useAccounts,
  useCategories,
  useCreateRecurring,
  useDetectedRecurring,
  useDeleteRecurring,
  useRecurring,
  useSkipOccurrence,
  useUpcoming,
  useUpdateRecurring,
} from '../api/hooks';
import type { Cadence, Kind, Recurring as RecurringItem, Upcoming } from '../api/types';
import { Money } from '../components/Money';
import { Button, Card, EmptyState, Field, SectionLabel, TextInput } from '../components/ui';
import { monthLabel, todayISO } from '../lib/date';
import { parseAmountToCents } from '../lib/money';

const CADENCES: { value: Cadence; label: string }[] = [
  { value: 'weekly', label: 'Every week' },
  { value: 'monthly', label: 'Every month' },
  { value: 'yearly', label: 'Every year' },
];

const CADENCE_LABEL: Record<Cadence, string> = {
  weekly: 'weekly',
  monthly: 'monthly',
  yearly: 'yearly',
};

function whenLabel(iso: string | null): string {
  if (!iso) return 'finished';
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString('en-GB', { day: 'numeric', month: 'long' });
}

/**
 * The things that repeat.
 *
 * A template is a schedule, not money. Occurrences become ordinary transactions on the
 * day they fall due and not a moment earlier, so nothing here counts toward what you
 * have spent until it actually has been — a rent payment due next month is a plan.
 */
export function Recurring() {
  const items = useRecurring();
  const [adding, setAdding] = useState(false);

  const rows = items.data ?? [];
  const income = rows.filter((r) => r.kind === 'income');
  const expense = rows.filter((r) => r.kind === 'expense');

  return (
    <section className="animate-fade-up mx-auto flex max-w-[640px] flex-col gap-6">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="font-display text-[24px] font-semibold tracking-[-0.02em]">Repeating</h1>
          <p className="mt-1 text-[14.5px] text-muted">
            Rent, salary, subscriptions. Frankly logs them on the day, so you don't have to.
          </p>
        </div>
        {rows.length > 0 && !adding && (
          <Button variant="secondary" onClick={() => setAdding(true)}>
            Add one
          </Button>
        )}
      </div>

      {adding && <AddRecurring onDone={() => setAdding(false)} />}

      {!items.isPending && rows.length === 0 && !adding && (
        <>
          <EmptyState
            title="Nothing repeating yet"
            hint="Add the things that turn up every month and they'll log themselves."
          />
          <Button onClick={() => setAdding(true)}>Add your first one</Button>
        </>
      )}

      <Noticed />
      <Group label="Going out" items={expense} />
      <Group label="Coming in" items={income} />
      {rows.length > 0 && <UpcomingList />}
    </section>
  );
}

/**
 * Repeats the ledger already shows that nobody declared.
 *
 * The list this screen manages only knows what someone typed into it, and the
 * subscriptions people forget are exactly the ones they never got round to entering.
 * They have been in the transaction history the whole time.
 *
 * It states its evidence rather than its conclusion — how many times, since when, at what
 * price — because it is making a claim about somebody's money on the strength of
 * arithmetic. "Netflix, monthly" asks to be believed; "9,99 € a month, 7 times since
 * January" can be disagreed with.
 *
 * Nothing is created without a tap. Turning a guess into a template would put forecast
 * money against safe-to-spend that nobody agreed to.
 */
function Noticed() {
  const detected = useDetectedRecurring();
  const create = useCreateRecurring();
  const [dismissed, setDismissed] = useState<Set<string>>(new Set());
  const found = (detected.data ?? []).filter((d) => !dismissed.has(d.label));

  if (found.length === 0) return null;

  return (
    <div className="flex flex-col gap-2.5">
      <SectionLabel>Frankly noticed</SectionLabel>
      <Card className="flex flex-col gap-4">
        <p className="text-[13.5px] leading-relaxed text-muted">
          These look like they repeat, and aren't on your list. Adding one lets Frankly log it on
          the day and count it in what's still to come.
        </p>
        {found.map((d) => (
          <div
            key={d.label}
            className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 border-t border-line pt-4 first:border-0 first:pt-0"
          >
            <div className="min-w-0">
              <div className="truncate text-[14.5px] font-medium text-ink capitalize">
                {d.label}
              </div>
              <div className="text-[12.5px] text-muted">
                <Money cents={d.amount_cents} tone="muted" className="!text-[12.5px]" />{' '}
                {CADENCE_WORD[d.cadence]} · <span className="num">{d.occurrences}</span> times since{' '}
                {monthLabel(d.first_on)} · next around {shortDate(d.next_expected_on)}
              </div>
            </div>
            <div className="flex shrink-0 items-center gap-2">
              <Button
                variant="secondary"
                disabled={create.isPending}
                onClick={() =>
                  create.mutate({
                    name: d.label.replace(/\b\w/g, (c) => c.toUpperCase()),
                    kind: 'expense',
                    amount_cents: d.amount_cents,
                    cadence: d.cadence,
                    // The next one it expects, not today: a template starting today would
                    // materialise a charge that has not happened.
                    start_on: d.next_expected_on,
                    category_id: d.category_id,
                    account_id: d.account_id,
                  })
                }
              >
                Add it
              </Button>
              <button
                onClick={() => setDismissed((prev) => new Set(prev).add(d.label))}
                aria-label={`Ignore ${d.label}`}
                className="text-[13px] font-semibold text-muted hover:text-ink"
              >
                Not this
              </button>
            </div>
          </div>
        ))}
      </Card>
    </div>
  );
}

const CADENCE_WORD: Record<Cadence, string> = {
  weekly: 'a week',
  monthly: 'a month',
  yearly: 'a year',
};

/** "14 Jun" — enough to recognise, short enough to sit inside a line of prose. */
function shortDate(iso: string): string {
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString(undefined, {
    day: 'numeric',
    month: 'short',
    timeZone: 'UTC',
  });
}

function Group({ label, items }: { label: string; items: RecurringItem[] }) {
  if (!items.length) return null;
  return (
    <div className="flex flex-col gap-2.5">
      <SectionLabel>{label}</SectionLabel>
      <Card className="flex flex-col gap-4">
        {items.map((item, i) => (
          <Row key={item.id} item={item} last={i === items.length - 1} />
        ))}
      </Card>
    </div>
  );
}

function Row({ item, last }: { item: RecurringItem; last: boolean }) {
  const update = useUpdateRecurring();
  const remove = useDeleteRecurring();
  const [open, setOpen] = useState(false);

  return (
    <div className="flex flex-col gap-3">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        className="flex items-center justify-between gap-4 text-left"
      >
        <div className="min-w-0">
          <div className="truncate text-[15px] font-semibold text-ink">{item.name}</div>
          <div className="mt-0.5 text-[13px] text-muted">
            {CADENCE_LABEL[item.cadence]} · next {whenLabel(item.next_on)}
          </div>
        </div>
        <span className="num shrink-0 text-[16px] font-semibold">
          <Money cents={item.amount_cents} tone={item.kind === 'income' ? 'go' : 'default'} />
        </span>
      </button>

      {open && (
        <div className="flex flex-wrap items-center gap-2.5 text-[13px] text-muted">
          <span>Since {whenLabel(item.start_on)}</span>
          <span className="grow" />
          <Button variant="ghost" onClick={() => update.mutate({ id: item.id, archived: true })}>
            Stop
          </Button>
          {/* Deleting removes the schedule, not the money it already logged — those are
              real transactions and the rent really was paid. */}
          <Button variant="ghost" onClick={() => remove.mutate(item.id)}>
            Delete
          </Button>
        </div>
      )}
      {!last && <div className="h-px bg-line" />}
    </div>
  );
}

function AddRecurring({ onDone }: { onDone: () => void }) {
  const create = useCreateRecurring();
  const categories = useCategories();
  const accounts = useAccounts();

  const [name, setName] = useState('');
  const [kind, setKind] = useState<Kind>('expense');
  const [amount, setAmount] = useState('');
  const [cadence, setCadence] = useState<Cadence>('monthly');
  const [startOn, setStartOn] = useState(todayISO());
  const [categoryId, setCategoryId] = useState('');
  const [accountId, setAccountId] = useState('');

  const cents = parseAmountToCents(amount);
  const usable = (accounts.data?.accounts ?? []).filter(
    (a) => a.archived_at === null && a.type !== 'person',
  );
  const pickable = (categories.data ?? []).filter((c) => c.kind === kind);

  function submit(e: FormEvent) {
    e.preventDefault();
    if (!name.trim() || cents == null || cents <= 0) return;
    create.mutate(
      {
        name: name.trim(),
        kind,
        amount_cents: cents,
        cadence,
        start_on: startOn,
        category_id: categoryId || null,
        account_id: accountId || null,
      },
      { onSuccess: onDone },
    );
  }

  return (
    <Card>
      <form onSubmit={submit} className="flex flex-col gap-4">
        <div className="flex self-start rounded-full bg-inset p-1">
          {(['expense', 'income'] as const).map((k) => (
            <button
              key={k}
              type="button"
              onClick={() => {
                setKind(k);
                setCategoryId('');
              }}
              aria-pressed={kind === k}
              className={`rounded-full px-3.5 py-1.5 text-[13px] font-semibold capitalize transition-colors ${
                kind === k ? 'bg-surface text-ink' : 'text-muted hover:text-ink-2'
              }`}
            >
              {k === 'expense' ? 'Going out' : 'Coming in'}
            </button>
          ))}
        </div>

        <Field label="What is it?">
          <TextInput
            autoFocus
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder={kind === 'income' ? 'Salary' : 'Rent'}
          />
        </Field>

        <Field label="How much?">
          <TextInput
            inputMode="decimal"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            placeholder="800"
          />
        </Field>

        <Field label="How often?">
          <select
            value={cadence}
            onChange={(e) => setCadence(e.target.value as Cadence)}
            aria-label="How often"
            className="h-11 w-full rounded-input border border-line-2 bg-field px-2.5 text-[16px] text-ink"
          >
            {CADENCES.map((c) => (
              <option key={c.value} value={c.value}>
                {c.label}
              </option>
            ))}
          </select>
        </Field>

        <Field label="Starting">
          <TextInput type="date" value={startOn} onChange={(e) => setStartOn(e.target.value)} />
        </Field>

        {pickable.length > 0 && (
          <Field label="Category">
            <select
              value={categoryId}
              onChange={(e) => setCategoryId(e.target.value)}
              aria-label="Category"
              className="h-11 w-full rounded-input border border-line-2 bg-field px-2.5 text-[16px] text-ink"
            >
              <option value="">No category</option>
              {pickable.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </Field>
        )}

        {usable.length > 0 && (
          <Field label={kind === 'income' ? 'Into' : 'Out of'}>
            <select
              value={accountId}
              onChange={(e) => setAccountId(e.target.value)}
              aria-label="Account"
              className="h-11 w-full rounded-input border border-line-2 bg-field px-2.5 text-[16px] text-ink"
            >
              <option value="">No account</option>
              {usable.map((a) => (
                <option key={a.id} value={a.id}>
                  {a.name}
                </option>
              ))}
            </select>
          </Field>
        )}

        {/* The honest bit: this is a schedule, and it does not spend anything today. */}
        <p className="text-[13px] text-muted">
          Frankly logs each one on the day it's due — never before, so nothing counts as spent until
          it has been. Backdating the start date logs the ones already past.
        </p>

        <div className="flex items-center gap-2.5">
          <Button type="submit" disabled={!name.trim() || cents == null || create.isPending}>
            {create.isPending ? 'Saving…' : 'Add it'}
          </Button>
          <Button type="button" variant="ghost" onClick={onDone}>
            Cancel
          </Button>
        </div>
        {create.isError && <p className="text-[13px] text-over">Couldn't save — try again.</p>}
      </form>
    </Card>
  );
}

function UpcomingList() {
  const upcoming = useUpcoming();
  const rows = upcoming.data ?? [];
  if (!rows.length) return null;

  return (
    <div className="flex flex-col gap-2.5">
      <SectionLabel>Still to come</SectionLabel>
      {/* Expenses here are already held back from safe-to-spend, so this is where you
          check what that figure is accounting for — and skip anything that won't
          actually happen, which releases the money again. */}
      <Card className="flex flex-col gap-4">
        {rows.map((item, i) => (
          <UpcomingRow
            key={`${item.template_id}-${item.occurs_on}`}
            item={item}
            last={i === rows.length - 1}
          />
        ))}
      </Card>
    </div>
  );
}

function UpcomingRow({ item, last }: { item: Upcoming; last: boolean }) {
  const skip = useSkipOccurrence();
  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <div
            className={`truncate text-[15px] font-semibold ${
              item.skipped ? 'text-faint line-through' : 'text-ink'
            }`}
          >
            {item.name}
          </div>
          <div className="mt-0.5 text-[13px] text-muted">{whenLabel(item.occurs_on)}</div>
        </div>
        <div className="flex shrink-0 items-center gap-2.5">
          <span className={`num text-[15px] font-semibold ${item.skipped ? 'text-faint' : ''}`}>
            <Money
              cents={item.amount_cents}
              tone={item.skipped ? 'muted' : item.kind === 'income' ? 'go' : 'default'}
            />
          </span>
          <Button
            variant="ghost"
            disabled={skip.isPending}
            onClick={() =>
              skip.mutate({ id: item.template_id, on: item.occurs_on, skip: !item.skipped })
            }
          >
            {item.skipped ? 'Undo' : 'Skip'}
          </Button>
        </div>
      </div>
      {!last && <div className="h-px bg-line" />}
    </div>
  );
}
