import { useState, type FormEvent } from 'react';
import {
  useAccounts,
  useAddContribution,
  useAssets,
  useCreateAccount,
  useCreateAsset,
  useDeleteAccount,
  useNetWorth,
  useCategories,
  usePortfolio,
  useReconcileAccount,
  useUpdateAccount,
  useUpdateAsset,
  useValueAsset,
} from '../api/hooks';
import type {
  Account,
  AccountType,
  Asset,
  AssetFlow,
  AssetGroup,
  ReconcileTreatment,
} from '../api/types';
import { NetWorthTrend } from '../components/NetWorthTrend';
import { Button, Card, EmptyState, Field, SectionLabel, TextInput } from '../components/ui';
import { Money } from '../components/Money';
import { todayISO } from '../lib/date';
import { parseAmountToCents, parseSignedAmountToCents } from '../lib/money';
import { useMoney } from '../lib/useMoney';

/** Ledger accounts only — a car or a flat has no entries to sum, so it isn't one. */
const TYPES: { value: AccountType; label: string; hint: string }[] = [
  { value: 'current', label: 'Current', hint: 'Everyday spending' },
  { value: 'savings', label: 'Savings', hint: 'Money set aside' },
  { value: 'cash', label: 'Cash', hint: 'What you carry' },
  { value: 'liability', label: 'Owed', hint: 'Credit card, overdraft' },
];

type GroupKey = 'liquid' | 'owesYou' | 'youOwe' | 'owed';

const GROUP_LABELS: Record<GroupKey, string> = {
  liquid: 'Liquid',
  owesYou: 'Owes you',
  youOwe: 'You owe',
  owed: 'Owed',
};

const GROUP_ORDER: GroupKey[] = ['liquid', 'owesYou', 'youOwe', 'owed'];

/**
 * Which section an account belongs in.
 *
 * A `switch` with a `never` fallthrough rather than a list of types per group. The
 * list version compiled perfectly happily when `person` was added and rendered those
 * accounts *nowhere* — while still counting them in the total, so the rows would have
 * stopped adding up to the figure above them with nothing on screen to say why. This
 * shape stops compiling until a new type is placed.
 *
 * People are grouped by the sign of what they owe, not by a label chosen when the
 * account was made: a balance cannot go stale and a label can.
 */
function groupOf(account: Account): GroupKey {
  switch (account.type) {
    case 'current':
    case 'savings':
    case 'cash':
      return 'liquid';
    case 'liability':
      return 'owed';
    case 'person':
      return account.balance_cents < 0 ? 'youOwe' : 'owesYou';
    default: {
      const unreachable: never = account.type;
      return unreachable;
    }
  }
}

export function Wealth() {
  const accounts = useAccounts();
  const assets = useAssets();
  const worth = useNetWorth();
  const [adding, setAdding] = useState(false);
  const [addingAsset, setAddingAsset] = useState(false);

  const rows = accounts.data?.accounts ?? [];
  const ownedThings = assets.data ?? [];
  const startsOn = accounts.data?.ledger_starts_on ?? null;
  // The figure people came for is everything, not just what sits in accounts — so it
  // comes from the same series the trend is drawn from, and the two cannot disagree.
  const total = worth.data?.points.at(-1)?.total_cents ?? accounts.data?.total_cents ?? 0;

  return (
    <section className="animate-fade-up mx-auto flex max-w-[640px] flex-col gap-6">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="font-display text-[24px] font-semibold tracking-[-0.02em]">Wealth</h1>
          <p className="mt-1 text-[14.5px] text-muted">
            What you have, and what you owe. A weekly look, not a daily one.
          </p>
        </div>
        {rows.length > 0 && !adding && (
          <Button variant="secondary" onClick={() => setAdding(true)}>
            Add account
          </Button>
        )}
      </div>

      {rows.length > 0 && (
        <Card className="flex flex-col gap-1.5">
          <SectionLabel>Total</SectionLabel>
          <div className="num text-[34px] font-semibold tracking-[-0.02em]">
            <Money cents={total} />
          </div>
          {worth.data && worth.data.points.length > 1 && (
            <div className="mt-2">
              <NetWorthTrend data={worth.data} />
            </div>
          )}
          {startsOn && (
            // Never let the total read as though it covers all the history the app
            // holds. Anything logged before the ledger opened is spending, not balance.
            <p className="text-[13px] text-muted">
              Balances count entries from{' '}
              {new Date(startsOn).toLocaleDateString('en-GB', {
                day: 'numeric',
                month: 'long',
                year: 'numeric',
              })}
              .
            </p>
          )}
        </Card>
      )}

      {adding && <AddAccount onDone={() => setAdding(false)} />}

      {accounts.isPending ? (
        <p className="text-[14px] text-muted">Loading your accounts…</p>
      ) : rows.length === 0 && !adding ? (
        <EmptyState
          title="No accounts yet"
          hint="Add where your money actually sits, and Frankly can keep a running balance."
        />
      ) : null}

      {rows.length === 0 && !adding && (
        <Button onClick={() => setAdding(true)}>Add your first account</Button>
      )}

      <Investments />

      {ownedThings.length > 0 && (
        <div className="flex flex-col gap-2.5">
          <SectionLabel>Things you own</SectionLabel>
          <Card className="flex flex-col gap-4">
            {ownedThings.map((asset, i) => (
              <AssetRow key={asset.id} asset={asset} last={i === ownedThings.length - 1} />
            ))}
          </Card>
        </div>
      )}

      {addingAsset && <AddAsset onDone={() => setAddingAsset(false)} />}
      {!addingAsset && rows.length > 0 && (
        <Button variant="secondary" onClick={() => setAddingAsset(true)}>
          Add something you own
        </Button>
      )}

      {GROUP_ORDER.map((key) => {
        const inGroup = rows.filter(
          // A settled IOU is finished: it contributes nothing to the total, so hiding
          // it costs no accuracy and keeps the list to live relationships.
          (a) => groupOf(a) === key && !(a.type === 'person' && a.balance_cents === 0),
        );
        if (!inGroup.length) return null;
        return (
          <div key={key} className="flex flex-col gap-2.5">
            <SectionLabel>{GROUP_LABELS[key]}</SectionLabel>
            <Card className="flex flex-col gap-4">
              {inGroup.map((account, i) => (
                <AccountRow key={account.id} account={account} last={i === inGroup.length - 1} />
              ))}
            </Card>
          </div>
        );
      })}
    </section>
  );
}

/**
 * What everything is worth against what went into it.
 *
 * `asset_valuations` could always say a fund was worth €5,500. Nothing said what went
 * into it, so it could never say **up €500** — and that difference is the whole of
 * investment tracking.
 *
 * Every gain here is **on paper**. It is not income, it does not reach safe-to-spend, and
 * the copy says so: a fund rising does not give anybody more money to spend this month,
 * and a screen that implied otherwise would be the most expensive kind of wrong this app
 * could be.
 *
 * Silent when there is nothing to say. Somebody with a car and no investments should not
 * be shown an empty portfolio.
 */
function Investments() {
  const money = useMoney();
  const portfolio = usePortfolio();
  const found = portfolio.data;
  const withMoneyIn = (found?.positions ?? []).filter(
    (p) => p.contributed_cents > 0 || p.withdrawn_cents > 0,
  );

  if (!found || withMoneyIn.length === 0) return null;

  return (
    <div className="flex flex-col gap-2.5">
      <SectionLabel>How they're doing</SectionLabel>
      <Card className="flex flex-col gap-4">
        <div className="flex flex-wrap items-end justify-between gap-x-4 gap-y-2">
          <div className="min-w-0">
            <div className="text-[12.5px] text-muted">Put in</div>
            <Money cents={found.basis_cents} className="!text-[19px] font-semibold" />
          </div>
          <div className="min-w-0">
            <div className="text-[12.5px] text-muted">Worth now</div>
            <Money cents={found.value_cents} className="!text-[19px] font-semibold" />
          </div>
          <div className="min-w-0 text-right">
            <div className="text-[12.5px] text-muted">On paper</div>
            <Gain cents={found.gain_cents} fraction={found.return_fraction} big />
          </div>
        </div>

        {found.unvalued > 0 && (
          <p className="text-[12.5px] text-muted">
            {found.unvalued} {found.unvalued === 1 ? 'holding has' : 'holdings have'} no value yet,
            so {found.unvalued === 1 ? 'it is' : 'they are'} left out of these totals rather than
            counted at what {found.unvalued === 1 ? 'it' : 'they'} cost.
          </p>
        )}

        {withMoneyIn.map((p) => (
          <div
            key={p.asset_id}
            className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1 border-t border-line pt-3.5"
          >
            <div className="min-w-0">
              <div className="truncate text-[14.5px] font-medium text-ink">{p.name}</div>
              <div className="text-[12.5px] text-muted">
                <Money cents={p.basis_cents} tone="muted" className="!text-[12.5px]" /> in
                {p.value_cents !== null && (
                  <>
                    {' · '}
                    <Money cents={p.value_cents} tone="muted" className="!text-[12.5px]" /> now
                  </>
                )}
              </div>
            </div>
            {p.value_cents === null ? (
              <span className="text-[13px] text-muted">Not valued yet</span>
            ) : (
              <Gain cents={p.gain_cents} fraction={p.return_fraction} />
            )}
          </div>
        ))}

        <p className="text-[12px] leading-snug text-muted">
          On paper only. A gain here isn't income and doesn't change what's safe to spend — it
          becomes real money when you sell, and that goes in as income against the account it lands
          in. {money.code} throughout.
        </p>
      </Card>
    </div>
  );
}

/** A gain or a loss, with its percentage when there is one to state. */
function Gain({
  cents,
  fraction,
  big = false,
}: {
  cents: number | null;
  fraction: number | null;
  big?: boolean;
}) {
  if (cents === null) return <span className="text-[13px] text-muted">Unknown</span>;
  const tone = cents > 0 ? 'go' : cents < 0 ? 'over' : 'muted';
  return (
    <div className={big ? 'text-right' : 'flex items-baseline gap-2'}>
      <Money
        cents={cents}
        signed
        tone={tone}
        className={big ? '!text-[19px] font-semibold' : '!text-[14px] font-semibold'}
      />
      {/* Absent rather than 0% when nothing was contributed: a percentage needs
          something to be a percentage of, and 0% would be a claim. */}
      {fraction !== null && (
        <div className={`text-[12.5px] text-muted ${big ? '' : 'inline'}`}>
          {fraction > 0 ? '+' : ''}
          {(fraction * 100).toFixed(1)}%
        </div>
      )}
    </div>
  );
}

function AccountRow({ account, last }: { account: Account; last: boolean }) {
  const money = useMoney();
  const update = useUpdateAccount();
  const remove = useDeleteAccount();
  const [open, setOpen] = useState(false);
  const [reconciling, setReconciling] = useState(false);

  return (
    <div className="flex flex-col gap-3">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        className="flex items-center justify-between gap-4 text-left"
      >
        <div className="min-w-0">
          <div className="truncate text-[15px] font-semibold text-ink">{account.name}</div>
          <div className="mt-0.5 text-[13px] text-muted">
            {account.entry_count === 0
              ? 'No entries yet'
              : `${account.entry_count} ${account.entry_count === 1 ? 'entry' : 'entries'}`}
          </div>
        </div>
        <span className="num shrink-0 text-[16px] font-semibold">
          <Money
            cents={account.balance_cents}
            tone={account.balance_cents < 0 ? 'over' : 'default'}
          />
        </span>
      </button>

      {open && (
        <div className="flex flex-wrap items-center gap-2.5 text-[13px] text-muted">
          <span>
            Opened {account.opened_on} at {money.format(account.opening_balance_cents)}
          </span>
          <span className="grow" />
          <Button variant="ghost" onClick={() => setReconciling((v) => !v)}>
            Reconcile
          </Button>
          {account.entry_count === 0 ? (
            <Button
              variant="ghost"
              onClick={() => remove.mutate(account.id)}
              disabled={remove.isPending}
            >
              Delete
            </Button>
          ) : (
            <Button
              variant="ghost"
              onClick={() => update.mutate({ id: account.id, archived: true })}
              disabled={update.isPending}
            >
              Archive
            </Button>
          )}
        </div>
      )}
      {open && reconciling && <Reconcile account={account} onDone={() => setReconciling(false)} />}
      {!last && <div className="h-px bg-line" />}
    </div>
  );
}

/**
 * Reconcile against what the bank actually says.
 *
 * The screen asks **what the difference was**, because a balance gap is two different
 * events and they must not land in the same place.
 *
 * A correction is the ledger admitting it drifted — a mistyped amount, a row entered
 * twice. No money moved, so no spending figure may notice, which is what
 * `adjustment_up`/`adjustment_down` are for.
 *
 * Money that genuinely moved and was never logged is spending or income, and has to
 * count. Every difference used to be filed as a correction, so forgetting to log a €40
 * card payment made the app quietly agree you had not spent it — wrong in the direction
 * that flatters the reader, which is the worst direction to be wrong.
 *
 * The choice is deliberately unset until made: guessing would put the app back to being
 * confidently wrong half the time, and there is no default that is right more often than
 * asking.
 */
function Reconcile({ account, onDone }: { account: Account; onDone: () => void }) {
  const money = useMoney();
  const reconcile = useReconcileAccount();
  const categories = useCategories();
  const [value, setValue] = useState(String(account.balance_cents / 100));
  const [treatment, setTreatment] = useState<ReconcileTreatment | null>(null);
  const [categoryId, setCategoryId] = useState('');

  // Signed, and zero is allowed: a card paid off reconciles to exactly nothing.
  const signed = parseSignedAmountToCents(value, money.code);
  const delta = signed == null ? null : signed - account.balance_cents;
  const matches = delta === 0;
  const expenseCategories = (categories.data ?? []).filter((c) => c.kind === 'expense');

  function submit(e: FormEvent) {
    e.preventDefault();
    if (signed == null || treatment == null) return;
    reconcile.mutate(
      {
        id: account.id,
        actualBalanceCents: signed,
        treatment,
        categoryId: treatment === 'real' && delta != null && delta < 0 ? categoryId || null : null,
      },
      { onSuccess: onDone },
    );
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-3 rounded-input bg-inset p-3">
      <Field label="What does the bank actually say?">
        <TextInput
          autoFocus
          inputMode="decimal"
          value={value}
          onChange={(e) => setValue(e.target.value)}
        />
      </Field>

      {delta == null || matches ? (
        <p className="text-[13px] text-muted">No correction needed — that matches.</p>
      ) : (
        <>
          <div className="flex flex-col gap-1.5">
            <p className="text-[13.5px] text-ink">
              That's{' '}
              <span className="font-semibold">
                {money.format(Math.abs(delta))} {delta > 0 ? 'more' : 'less'}
              </span>{' '}
              than Frankly has. What happened?
            </p>
            {/* Two buttons rather than a select: the difference between them is the
                difference between counting and not counting, and a dropdown makes that
                look like a formatting preference. */}
            <div className="flex flex-col gap-2 sm:flex-row">
              <Choice
                active={treatment === 'real'}
                onClick={() => setTreatment('real')}
                title={delta > 0 ? 'Money came in' : 'I spent it'}
                hint={
                  delta > 0
                    ? 'Interest, a refund, something I never logged. Counts as income.'
                    : "A payment I forgot to log. Counts as spending, so the month isn't short."
                }
              />
              <Choice
                active={treatment === 'correction'}
                onClick={() => setTreatment('correction')}
                title="Frankly was wrong"
                hint="A typo or a double entry. Fixes the balance and counts as nothing."
              />
            </div>
          </div>

          {treatment === 'real' && delta < 0 && expenseCategories.length > 0 && (
            <label className="flex flex-col gap-1.5 text-[13px] text-muted">
              Where did it go? <span className="text-faint">(optional)</span>
              <select
                value={categoryId}
                onChange={(e) => setCategoryId(e.target.value)}
                className="h-11 rounded-input border border-line-2 bg-field px-3 text-[15px] text-ink"
              >
                <option value="">Leave it uncategorised</option>
                {expenseCategories.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
            </label>
          )}
        </>
      )}

      <div className="flex items-center gap-2.5">
        <Button
          type="submit"
          disabled={signed == null || matches || treatment == null || reconcile.isPending}
        >
          {reconcile.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Cancel
        </Button>
      </div>
      {reconcile.isError && <p className="text-[13px] text-over">Couldn't save — try again.</p>}
    </form>
  );
}

/** One of a small set of mutually exclusive answers, with its consequence spelled out. */
function Choice({
  active,
  onClick,
  title,
  hint,
}: {
  active: boolean;
  onClick: () => void;
  title: string;
  hint: string;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={active}
      className={`flex-1 rounded-input border p-2.5 text-left transition-colors ${
        active ? 'border-ink bg-surface' : 'border-line-2 bg-surface/50 hover:border-line'
      }`}
    >
      <div className="text-[13.5px] font-semibold text-ink">{title}</div>
      <div className="mt-0.5 text-[12px] leading-snug text-muted">{hint}</div>
    </button>
  );
}

export function AddAccount({ onDone }: { onDone: () => void }) {
  const money = useMoney();
  const create = useCreateAccount();
  const [name, setName] = useState('');
  const [type, setType] = useState<AccountType>('current');
  const [opening, setOpening] = useState('');
  const [openedOn, setOpenedOn] = useState(todayISO());

  // Signed on purpose: an overdraft or a card legitimately opens negative. Blank is a
  // new account with nothing in it; anything unreadable is refused rather than read as
  // zero, which would open the account at a balance nobody typed.
  const openingCents = opening.trim() === '' ? 0 : parseSignedAmountToCents(opening, money.code);

  function submit(e: FormEvent) {
    e.preventDefault();
    if (!name.trim() || openingCents == null) return;
    create.mutate(
      {
        name: name.trim(),
        type,
        opening_balance_cents: openingCents,
        opened_on: openedOn,
      },
      { onSuccess: onDone },
    );
  }

  return (
    <Card>
      <form onSubmit={submit} className="flex flex-col gap-4">
        <Field label="Name">
          <TextInput
            autoFocus
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Everyday"
          />
        </Field>

        <Field label="Type">
          <div className="flex flex-wrap gap-2">
            {TYPES.map((t) => (
              <button
                key={t.value}
                type="button"
                onClick={() => setType(t.value)}
                aria-pressed={type === t.value}
                title={t.hint}
                className={`rounded-full px-3.5 py-1.5 text-[13px] font-medium ${
                  type === t.value
                    ? 'bg-ink text-paper'
                    : 'border border-line-2 bg-surface text-ink-2'
                }`}
              >
                {t.label}
              </button>
            ))}
          </div>
        </Field>

        <Field label="Balance today">
          <TextInput
            inputMode="decimal"
            value={opening}
            onChange={(e) => setOpening(e.target.value)}
            placeholder="0"
            aria-invalid={openingCents == null}
          />
          {openingCents == null && (
            <p className="mt-1.5 text-[13px] text-over">
              That isn't an amount. Use a minus for an overdraft or a card: −250.
            </p>
          )}
        </Field>

        <Field label="As of">
          <TextInput type="date" value={openedOn} onChange={(e) => setOpenedOn(e.target.value)} />
        </Field>

        {/* The honesty note: this is where the balance starts counting from, and
            anything logged before it stays out of it. */}
        <p className="text-[13px] text-muted">
          Frankly counts entries from this date on. Anything logged earlier still counts as
          spending, but not toward this balance.
        </p>

        <div className="flex items-center gap-2.5">
          <Button type="submit" disabled={!name.trim() || openingCents == null || create.isPending}>
            {create.isPending ? 'Adding…' : 'Add account'}
          </Button>
          <Button type="button" variant="ghost" onClick={onDone}>
            Cancel
          </Button>
        </div>
        {create.isError && (
          <p className="text-[13px] text-over">
            Couldn't add that — you may already have an account with this name.
          </p>
        )}
      </form>
    </Card>
  );
}

const ASSET_GROUPS: { value: AssetGroup; label: string }[] = [
  { value: 'physical', label: 'Physical' },
  { value: 'investment', label: 'Investment' },
];

/** Beyond this, a stated value has stopped describing anything much. */
const STALE_DAYS = 90;

function AssetRow({ asset, last }: { asset: Asset; last: boolean }) {
  const money = useMoney();
  const value = useValueAsset();
  const update = useUpdateAsset();
  const [editing, setEditing] = useState(false);
  const [moving, setMoving] = useState(false);
  const [amount, setAmount] = useState('');

  const stale = (asset.days_since_valued ?? 0) > STALE_DAYS;

  function submit(e: FormEvent) {
    e.preventDefault();
    const signed = parseSignedAmountToCents(amount, money.code);
    if (signed == null) return;
    value.mutate(
      { id: asset.id, value_cents: signed },
      {
        onSuccess: () => {
          setEditing(false);
          setAmount('');
        },
      },
    );
  }

  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <div className="truncate text-[15px] font-semibold text-ink">{asset.name}</div>
          {/* How old a stated value is matters more here than anywhere else — nothing
              updates it on its own, so a number can quietly become fiction. */}
          <div className={`mt-0.5 text-[13px] ${stale ? 'text-over' : 'text-muted'}`}>
            {asset.last_valued_on
              ? `valued ${asset.days_since_valued === 0 ? 'today' : `${asset.days_since_valued} days ago`}`
              : 'never valued'}
          </div>
        </div>
        <div className="flex shrink-0 items-center gap-2.5">
          <span className="num text-[16px] font-semibold">
            <Money cents={asset.value_cents ?? 0} tone={stale ? 'muted' : 'default'} />
          </span>
          <Button
            variant="secondary"
            onClick={() => {
              setMoving(false);
              setEditing((v) => !v);
            }}
          >
            Revalue
          </Button>
          <Button
            variant="ghost"
            onClick={() => {
              setEditing(false);
              setMoving((v) => !v);
            }}
          >
            Money in/out
          </Button>
        </div>
      </div>

      {editing && (
        <form onSubmit={submit} className="flex flex-col gap-2.5 rounded-input bg-inset p-3">
          <Field label="What's it worth now?">
            <TextInput
              autoFocus
              inputMode="decimal"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
              placeholder={String((asset.value_cents ?? 0) / 100)}
            />
          </Field>
          <div className="flex items-center gap-2.5">
            <Button type="submit" disabled={value.isPending}>
              {value.isPending ? 'Saving…' : 'Save'}
            </Button>
            <Button
              type="button"
              variant="ghost"
              onClick={() => update.mutate({ id: asset.id, archived: true })}
            >
              Sold it
            </Button>
            <Button type="button" variant="ghost" onClick={() => setEditing(false)}>
              Cancel
            </Button>
          </div>
        </form>
      )}
      {moving && <MoveMoney asset={asset} onDone={() => setMoving(false)} />}
      {!last && <div className="h-px bg-line" />}
    </div>
  );
}

/**
 * Money into this asset, or back out of it.
 *
 * This is **cost basis** — what it cost, as against what it is worth. Without it an
 * investment can be shown at €5,500 and never as up €500.
 *
 * It moves no balance and reaches no spending figure, which is exactly what makes
 * double-counting impossible: the cash side of buying an investment is an ordinary entry
 * recorded wherever it actually happened, and this cannot interact with it. The copy says
 * so, because a screen that took an amount without saying where it went would be assumed
 * to have moved money.
 */
function MoveMoney({ asset, onDone }: { asset: Asset; onDone: () => void }) {
  const add = useAddContribution();
  const money = useMoney();
  const [kind, setKind] = useState<AssetFlow>('contribution');
  const [amount, setAmount] = useState('');
  const cents = money.parseAmount(amount);

  function submit(e: FormEvent) {
    e.preventDefault();
    if (cents == null) return;
    add.mutate(
      { assetId: asset.id, kind, amount_cents: cents },
      {
        onSuccess: () => {
          setAmount('');
          onDone();
        },
      },
    );
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-2.5 rounded-input bg-inset p-3">
      <div className="flex flex-wrap gap-2">
        {(['contribution', 'withdrawal'] as const).map((k) => (
          <button
            key={k}
            type="button"
            onClick={() => setKind(k)}
            aria-pressed={kind === k}
            className={`h-9 rounded-full border px-3.5 text-[13.5px] font-semibold ${
              kind === k ? 'border-ink bg-ink text-paper' : 'border-line-2 bg-surface text-ink-2'
            }`}
          >
            {k === 'contribution' ? 'Put in' : 'Took out'}
          </button>
        ))}
      </div>
      <Field label={kind === 'contribution' ? 'How much went in?' : 'How much came out?'}>
        <TextInput
          autoFocus
          inputMode="decimal"
          value={amount}
          onChange={(e) => setAmount(e.target.value)}
        />
      </Field>
      <p className="text-[12px] leading-snug text-muted">
        This records what {asset.name} has cost you, so Frankly can tell a gain from a value. It
        doesn't move an account balance or count as spending — log the money leaving your account
        separately, the way you normally would.
      </p>
      <div className="flex items-center gap-2.5">
        <Button type="submit" disabled={cents == null || add.isPending}>
          {add.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Cancel
        </Button>
      </div>
      {add.isError && <p className="text-[13px] text-over">Couldn't save — try again.</p>}
    </form>
  );
}

function AddAsset({ onDone }: { onDone: () => void }) {
  const create = useCreateAsset();
  const [name, setName] = useState('');
  const [group, setGroup] = useState<AssetGroup>('physical');
  const [amount, setAmount] = useState('');
  const [valuedOn, setValuedOn] = useState(todayISO());

  const cents = parseAmountToCents(amount);

  function submit(e: FormEvent) {
    e.preventDefault();
    if (!name.trim() || cents == null) return;
    create.mutate(
      { name: name.trim(), group, value_cents: cents, valued_on: valuedOn },
      { onSuccess: onDone },
    );
  }

  return (
    <Card>
      <form onSubmit={submit} className="flex flex-col gap-4">
        <Field label="What is it?">
          <TextInput
            autoFocus
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="Car"
          />
        </Field>
        <Field label="Kind">
          <div className="flex flex-wrap gap-2">
            {ASSET_GROUPS.map((g) => (
              <button
                key={g.value}
                type="button"
                onClick={() => setGroup(g.value)}
                aria-pressed={group === g.value}
                className={`rounded-full px-3.5 py-1.5 text-[13px] font-medium ${
                  group === g.value
                    ? 'bg-ink text-paper'
                    : 'border border-line-2 bg-surface text-ink-2'
                }`}
              >
                {g.label}
              </button>
            ))}
          </div>
        </Field>
        <Field label="What's it worth?">
          <TextInput
            inputMode="decimal"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            placeholder="8000"
          />
        </Field>
        <Field label="As of">
          <TextInput type="date" value={valuedOn} onChange={(e) => setValuedOn(e.target.value)} />
        </Field>
        {/* Backdating is the useful case, not an edge one: it is how the trend gets a
            past worth looking at instead of a step on the day you signed up. */}
        <p className="text-[13px] text-muted">
          Frankly counts this from the date you give it. Put in an older date and the trend fills in
          behind you.
        </p>
        <div className="flex items-center gap-2.5">
          <Button type="submit" disabled={!name.trim() || cents == null || create.isPending}>
            {create.isPending ? 'Adding…' : 'Add it'}
          </Button>
          <Button type="button" variant="ghost" onClick={onDone}>
            Cancel
          </Button>
        </div>
        {create.isError && (
          <p className="text-[13px] text-over">
            Couldn't add that — you may already have something with this name.
          </p>
        )}
      </form>
    </Card>
  );
}
