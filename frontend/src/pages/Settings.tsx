import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { ApiError } from '../api/client';
import {
  downloadExport,
  fetchAllTransactions,
  useCategories,
  useCreateCategory,
  useDeleteMyAccount,
  useDeleteCategory,
  useFeatures,
  useNotifications,
  useTransactions,
  useUpdateCategory,
  useUpdateMe,
  useUpdateNotifications,
} from '../api/hooks';
import type { Category, Kind, Transaction, User } from '../api/types';
import { useAuth } from '../auth/useAuth';
import { CategoryAvatar } from '../components/CategoryAvatar';
import { ImportSheet } from '../components/ImportSheet';
import { ComingSoonBadge } from '../components/bits';
import { Button, Card, SectionLabel, TextInput } from '../components/ui';
import { CATEGORY_PALETTE } from '../lib/categoryColor';
import { currentMonth, monthLabel } from '../lib/date';
import { currencyMark, SUPPORTED_CURRENCIES } from '../lib/money';
import { useMoney } from '../lib/useMoney';

export function Settings() {
  const { user, setUser, logout, logoutEverywhere } = useAuth();
  const [endingAll, setEndingAll] = useState(false);
  const navigate = useNavigate();

  return (
    <section className="animate-fade-up mx-auto flex max-w-[640px] flex-col gap-6">
      <div>
        <h1 className="font-display text-[24px] font-semibold tracking-[-0.02em]">Settings</h1>
        <p className="mt-1 text-[14.5px] text-muted">
          Your money, your categories, your data — all in one place.
        </p>
      </div>

      <Block label="Money">
        <Card className="flex flex-col gap-5">
          <CurrencyRow
            currency={user?.currency ?? 'EUR'}
            locked={user?.currency_locked ?? true}
            onSaved={setUser}
          />
          <div className="h-px bg-line" />
          <IncomeRow incomeCents={user?.monthly_income_cents ?? null} onSaved={setUser} />
          <div className="h-px bg-line" />
          <TimezoneRow timezone={user?.timezone ?? null} onSaved={setUser} />
        </Card>
      </Block>

      <Block label="Email">
        <Card>
          <DigestRow timezone={user?.timezone ?? null} />
        </Card>
      </Block>

      <Block label="Frankly's AI">
        <AiFeaturesCard />
      </Block>

      <Block label="Categories">
        <CategoriesCard />
      </Block>

      <Block label="Your data">
        <Card className="flex flex-col gap-4">
          <ImportRow />
          <div className="h-px bg-line" />
          <ExportRow />
          <div className="h-px bg-line" />
          <Row label="Set-up walkthrough" hint="Re-run the welcome flow any time.">
            <Button variant="secondary" onClick={() => navigate('/onboarding')}>
              Replay setup
            </Button>
          </Row>
          <div className="h-px bg-line" />
          <FullExportRow />
          <div className="h-px bg-line" />
          <DeleteAccountRow email={user?.email ?? ''} onDeleted={logout} />
        </Card>
      </Block>

      <Block label="Account">
        <Card className="flex flex-wrap items-center justify-between gap-x-4 gap-y-3">
          <div className="min-w-0">
            <div className="text-[13px] font-medium text-muted">Signed in as</div>
            <div className="truncate text-[15px] font-semibold text-ink">{user?.email}</div>
          </div>
          <div className="flex shrink-0 flex-wrap gap-2">
            <Button variant="secondary" onClick={logout}>
              Sign out
            </Button>
            {/* The one to reach for after "was that me?" — it ends every session
                on every device, not just this browser's. */}
            <Button
              variant="secondary"
              disabled={endingAll}
              onClick={() => {
                setEndingAll(true);
                void logoutEverywhere().finally(() => setEndingAll(false));
              }}
            >
              {endingAll ? 'Signing out…' : 'Sign out everywhere'}
            </Button>
          </div>
        </Card>
      </Block>
    </section>
  );
}

/**
 * The reporting currency — settable while it still can be, and read-only after.
 *
 * This is not a display preference. Every `base_amount_cents` on file is frozen in this
 * unit at write time, and every report sums that column, so changing it once entries
 * exist would put euros and pounds in one total with nothing on the rows to tell them
 * apart. The server refuses that with a 409; this screen says so *before* the attempt
 * rather than letting someone pick from a list and then be told no.
 *
 * The lock is deliberately not a hidden control. A currency that silently cannot be
 * changed reads as a bug; one that explains why reads as a decision.
 */
function CurrencyRow({
  currency,
  locked,
  onSaved,
}: {
  currency: string;
  locked: boolean;
  onSaved: (user: User) => void;
}) {
  const update = useUpdateMe();
  const [editing, setEditing] = useState(false);
  const [value, setValue] = useState(currency);

  // `locked` comes from `/me`, computed by the same helper that raises the 409. An
  // earlier version worked it out here from the accounts list and this month's
  // transactions, which was wrong in one direction: a ledger whose entries are all older
  // than this month read as empty, so the screen offered a change the server was always
  // going to refuse. One rule, defined once, on the side that enforces it.

  if (!editing) {
    return (
      <Row
        label="Currency"
        hint={
          locked
            ? 'Fixed — everything on file is already recorded in it.'
            : 'Set this before you start. It cannot change once entries exist.'
        }
      >
        <div className="flex items-center gap-3">
          <span className="num text-[15px] font-semibold text-ink">
            {currency} · {currencyMark(currency)}
          </span>
          {!locked && (
            <Button
              variant="secondary"
              onClick={() => {
                setValue(currency);
                setEditing(true);
              }}
            >
              Change
            </Button>
          )}
        </div>
      </Row>
    );
  }

  return (
    <div className="flex flex-col gap-2.5">
      <div className="text-[15px] font-semibold text-ink">Currency</div>
      <div className="flex flex-wrap items-center gap-2.5">
        <select
          autoFocus
          value={value}
          onChange={(e) => setValue(e.target.value)}
          aria-label="Currency"
          className="h-11 min-w-0 flex-1 rounded-input border border-line-2 bg-field px-3 text-[16px] text-ink"
        >
          {SUPPORTED_CURRENCIES.map((code) => (
            <option key={code} value={code}>
              {code} · {currencyMark(code)}
            </option>
          ))}
        </select>
        <Button
          type="button"
          disabled={update.isPending}
          onClick={() =>
            update.mutate(
              { currency: value },
              {
                onSuccess: (u) => {
                  onSaved(u);
                  setEditing(false);
                },
              },
            )
          }
        >
          {update.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={() => setEditing(false)}>
          Cancel
        </Button>
      </div>
      <p className="text-[13px] text-muted">
        Every amount is stored in this currency. Once anything is recorded there is no honest way to
        restate it, so this is a one-time choice.
      </p>
      {update.isError && (
        <p className="text-[13px] text-over">
          {update.error instanceof ApiError ? update.error.message : "Couldn't save — try again."}
        </p>
      )}
    </div>
  );
}

function Block({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col gap-2.5">
      <SectionLabel>{label}</SectionLabel>
      {children}
    </div>
  );
}

/** The browser's IANA list, or just the detected zone if the runtime is too old. */
function zoneOptions(detected: string): string[] {
  const supported =
    typeof Intl.supportedValuesOf === 'function' ? Intl.supportedValuesOf('timeZone') : [];
  return supported.length ? supported : [detected];
}

function TimezoneRow({
  timezone,
  onSaved,
}: {
  timezone: string | null;
  onSaved: (user: User) => void;
}) {
  const update = useUpdateMe();
  const [editing, setEditing] = useState(false);
  const detected = Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  const [value, setValue] = useState(timezone ?? detected);

  function save(next: string) {
    update.mutate(
      { timezone: next },
      {
        onSuccess: (u) => {
          onSaved(u);
          setEditing(false);
        },
      },
    );
  }

  if (!editing) {
    return (
      <Row
        label="Time zone"
        hint={
          timezone
            ? 'Your day rolls over at midnight here.'
            : `Not set — days roll over at UTC midnight. Looks like you're in ${detected}.`
        }
      >
        <div className="flex items-center gap-3">
          <span className="text-[15px] font-semibold text-ink">{timezone ?? 'UTC'}</span>
          <Button
            variant="secondary"
            onClick={() => {
              setValue(timezone ?? detected);
              setEditing(true);
            }}
          >
            {timezone ? 'Edit' : 'Set'}
          </Button>
        </div>
      </Row>
    );
  }

  return (
    <div className="flex flex-col gap-2.5">
      <div className="text-[15px] font-semibold text-ink">Time zone</div>
      <div className="flex flex-wrap items-center gap-2.5">
        <select
          autoFocus
          value={value}
          onChange={(e) => setValue(e.target.value)}
          aria-label="Time zone"
          className="h-11 min-w-0 flex-1 rounded-input border border-line-2 bg-field px-3 text-[16px] text-ink"
        >
          {zoneOptions(detected).map((z) => (
            <option key={z} value={z}>
              {z}
            </option>
          ))}
        </select>
        <Button type="button" onClick={() => save(value)} disabled={update.isPending}>
          {update.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={() => setEditing(false)}>
          Cancel
        </Button>
      </div>
      {value !== detected && (
        <button
          type="button"
          onClick={() => setValue(detected)}
          className="self-start text-[13px] text-muted underline underline-offset-2"
        >
          Use {detected}, detected from this device
        </button>
      )}
      {update.isError && <p className="text-[13px] text-over">Couldn't save — try again.</p>}
    </div>
  );
}

function Row({
  label,
  hint,
  children,
}: {
  label: string;
  hint?: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex items-center justify-between gap-4">
      <div className="min-w-0">
        <div className="text-[15px] font-semibold text-ink">{label}</div>
        {hint && <div className="mt-0.5 text-[13px] text-muted">{hint}</div>}
      </div>
      {children}
    </div>
  );
}

/**
 * Says plainly which model-backed features are live. They're the only ones that
 * cost API usage, so they're switched off server-side until they're paid for —
 * this makes the "coming soon" labels elsewhere make sense.
 */
function AiFeaturesCard() {
  const { features, ready } = useFeatures();
  const rows: ReadonlyArray<readonly [string, string, boolean]> = [
    [
      'Natural-language capture',
      'Type “8,40 coffee” and have Frankly fill in the rest.',
      features.nl_capture,
    ],
    ['Ask Frankly', 'A grounded verdict on a purchase you’re weighing.', features.advisor],
    ['Written daily note', 'Today’s check-in, written fresh each morning.', features.ai_daily_note],
  ];

  return (
    <Card className="flex flex-col gap-5">
      {rows.map(([label, hint, on], i) => (
        <div key={label} className="flex flex-col gap-5">
          {i > 0 && <div className="h-px bg-line" />}
          <Row label={label} hint={hint}>
            {!ready ? (
              <span className="text-[13px] text-faint">…</span>
            ) : on ? (
              <span className="text-[13px] font-semibold text-go">On</span>
            ) : (
              <ComingSoonBadge />
            )}
          </Row>
        </div>
      ))}
      {ready && !features.ai_enabled && (
        <p className="text-[13px] leading-relaxed text-muted">
          These three are the only parts of Frankly that call a model, so they're off for now. Your
          numbers, budgets, goals and insights are unaffected — and you can still log everything by
          hand.
        </p>
      )}
    </Card>
  );
}

function IncomeRow({
  incomeCents,
  onSaved,
}: {
  incomeCents: number | null;
  onSaved: (user: User) => void;
}) {
  const money = useMoney();
  const update = useUpdateMe();
  const [editing, setEditing] = useState(false);
  const [value, setValue] = useState(incomeCents != null ? String(incomeCents / 100) : '');

  function save(e: FormEvent) {
    e.preventDefault();
    const cents = money.parseAmount(value);
    if (cents == null) return;
    update.mutate(
      { monthly_income_cents: cents },
      {
        onSuccess: (u) => {
          onSaved(u);
          setEditing(false);
        },
      },
    );
  }

  if (!editing) {
    return (
      <Row label="Monthly income" hint="Frankly uses this to work out what's safe to spend.">
        <div className="flex items-center gap-3">
          <span className="num text-[15px] font-semibold text-ink">
            {incomeCents != null ? money.format(incomeCents) : 'Not set'}
          </span>
          <Button
            variant="secondary"
            onClick={() => {
              setValue(incomeCents != null ? String(incomeCents / 100) : '');
              setEditing(true);
            }}
          >
            Edit
          </Button>
        </div>
      </Row>
    );
  }

  return (
    <form onSubmit={save} className="flex flex-col gap-2.5">
      <div className="text-[15px] font-semibold text-ink">Monthly income</div>
      <div className="flex items-center gap-2.5">
        <div className="relative flex-1">
          <span className="absolute top-1/2 left-3 -translate-y-1/2 text-[15px] text-muted">
            {money.mark}
          </span>
          <TextInput
            autoFocus
            inputMode="decimal"
            value={value}
            onChange={(e) => setValue(e.target.value)}
            placeholder="3200"
            className={money.mark.length > 1 ? 'pl-12' : 'pl-7'}
          />
        </div>
        <Button type="submit" disabled={money.parseAmount(value) == null || update.isPending}>
          {update.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={() => setEditing(false)}>
          Cancel
        </Button>
      </div>
      {update.isError && <p className="text-[13px] text-over">Couldn't save — try again.</p>}
    </form>
  );
}

/**
 * The category list, editable.
 *
 * It was read-only, with a docstring saying custom categories were out of scope — and
 * because budgets are keyed on a category, that made the seven seeded ones the only
 * things anyone could ever budget for.
 *
 * Deleting is the part that needed care. It is not a no-op: transactions and recurring
 * templates keep their money and lose their category, and budgets for it go entirely.
 * That is right — a limit on a category that no longer exists is not a limit on anything
 * — but it is invisible from a button, so the counts come down from the server and the
 * confirmation states them. Merging is offered alongside, because two names for one
 * thing is the normal way a list goes wrong and the fix should move the history rather
 * than strip it.
 */
function CategoriesCard() {
  const categories = useCategories();
  const [adding, setAdding] = useState(false);
  const rows = categories.data ?? [];

  return (
    <div className="flex flex-col gap-3">
      <Card className="p-0">
        {categories.isLoading ? (
          <p className="px-5 py-6 text-[14px] text-muted">Loading your categories…</p>
        ) : rows.length ? (
          rows.map((c, i) => (
            <CategoryRow key={c.id} category={c} siblings={rows} last={i === rows.length - 1} />
          ))
        ) : (
          <p className="px-5 py-6 text-[14px] text-muted">No categories yet.</p>
        )}
      </Card>
      {adding ? (
        <NewCategory onDone={() => setAdding(false)} />
      ) : (
        <Button variant="secondary" onClick={() => setAdding(true)}>
          Add a category
        </Button>
      )}
    </div>
  );
}

function ColorPicker({
  value,
  onChange,
}: {
  value: string | null;
  onChange: (color: string) => void;
}) {
  return (
    <div className="flex flex-wrap gap-2">
      {CATEGORY_PALETTE.map((hex) => (
        <button
          key={hex}
          type="button"
          aria-label={`Colour ${hex}`}
          aria-pressed={value?.toLowerCase() === hex.toLowerCase()}
          onClick={() => onChange(hex)}
          className="h-7 w-7 rounded-full border-2 transition"
          style={{
            background: hex,
            borderColor: value?.toLowerCase() === hex.toLowerCase() ? 'var(--ink)' : 'transparent',
          }}
        />
      ))}
    </div>
  );
}

function NewCategory({ onDone }: { onDone: () => void }) {
  const create = useCreateCategory();
  const [name, setName] = useState('');
  const [kind, setKind] = useState<Kind>('expense');
  const [color, setColor] = useState<string>(CATEGORY_PALETTE[0]);

  function save(e: FormEvent) {
    e.preventDefault();
    if (!name.trim()) return;
    create.mutate({ name: name.trim(), kind, color }, { onSuccess: onDone });
  }

  return (
    <Card>
      <form onSubmit={save} className="flex flex-col gap-3">
        <div className="text-[15px] font-semibold text-ink">New category</div>
        <TextInput
          autoFocus
          value={name}
          onChange={(e) => setName(e.target.value)}
          placeholder="Childcare"
          aria-label="Category name"
          maxLength={40}
        />
        <div className="flex flex-wrap items-center gap-2">
          {(['expense', 'income'] as const).map((k) => (
            <button
              key={k}
              type="button"
              onClick={() => setKind(k)}
              aria-pressed={kind === k}
              className={`h-9 rounded-full border px-3.5 text-[13.5px] font-semibold capitalize ${
                kind === k ? 'border-ink bg-ink text-paper' : 'border-line-2 bg-surface text-ink-2'
              }`}
            >
              {k}
            </button>
          ))}
        </div>
        <ColorPicker value={color} onChange={setColor} />
        <div className="flex flex-wrap items-center gap-2.5">
          <Button type="submit" disabled={!name.trim() || create.isPending}>
            {create.isPending ? 'Adding…' : 'Add'}
          </Button>
          <Button type="button" variant="ghost" onClick={onDone}>
            Cancel
          </Button>
        </div>
        {create.isError && (
          <p className="text-[13px] text-over">
            {create.error instanceof ApiError
              ? create.error.message
              : "Couldn't add it — try again."}
          </p>
        )}
      </form>
    </Card>
  );
}

function CategoryRow({
  category,
  siblings,
  last,
}: {
  category: Category;
  siblings: Category[];
  last: boolean;
}) {
  const [mode, setMode] = useState<'view' | 'edit' | 'remove'>('view');

  if (mode === 'edit') return <EditCategory category={category} onDone={() => setMode('view')} />;
  if (mode === 'remove') {
    return (
      <RemoveCategory category={category} siblings={siblings} onDone={() => setMode('view')} />
    );
  }

  const filed = category.transaction_count + category.budget_count + category.recurring_count;

  return (
    <div className={`flex items-center gap-3 px-5 py-3.5 ${last ? '' : 'border-b border-line'}`}>
      <CategoryAvatar
        initial={category.name.charAt(0)}
        category={category.name}
        color={category.color}
        size={34}
      />
      <div className="min-w-0 flex-1">
        <div className="truncate text-[14.5px] font-medium text-ink">{category.name}</div>
        {filed > 0 && (
          <div className="text-[12.5px] text-muted">
            {category.transaction_count > 0 && (
              <>
                {category.transaction_count}{' '}
                {category.transaction_count === 1 ? 'entry' : 'entries'}
              </>
            )}
            {category.transaction_count > 0 && category.budget_count > 0 && ' · '}
            {category.budget_count > 0 && <>budgeted</>}
          </div>
        )}
      </div>
      <span className="rounded-full bg-inset px-2.5 py-1 text-[11.5px] font-semibold tracking-[0.06em] text-muted uppercase">
        {category.kind}
      </span>
      <button
        onClick={() => setMode('edit')}
        aria-label={`Edit ${category.name}`}
        className="text-[13px] font-semibold text-muted hover:text-ink"
      >
        Edit
      </button>
      <button
        onClick={() => setMode('remove')}
        aria-label={`Remove ${category.name}`}
        className="text-[13px] font-semibold text-muted hover:text-over"
      >
        Remove
      </button>
    </div>
  );
}

function EditCategory({ category, onDone }: { category: Category; onDone: () => void }) {
  const update = useUpdateCategory();
  const [name, setName] = useState(category.name);
  const [color, setColor] = useState<string | null>(category.color);

  function save(e: FormEvent) {
    e.preventDefault();
    update.mutate({ id: category.id, name: name.trim(), color }, { onSuccess: onDone });
  }

  return (
    <form onSubmit={save} className="flex flex-col gap-3 border-b border-line px-5 py-4">
      <TextInput
        autoFocus
        value={name}
        onChange={(e) => setName(e.target.value)}
        aria-label={`Rename ${category.name}`}
        maxLength={40}
      />
      <ColorPicker value={color} onChange={setColor} />
      <div className="flex flex-wrap items-center gap-2.5">
        <Button type="submit" disabled={!name.trim() || update.isPending}>
          {update.isPending ? 'Saving…' : 'Save'}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Cancel
        </Button>
      </div>
      {update.isError && (
        <p className="text-[13px] text-over">
          {update.error instanceof ApiError ? update.error.message : "Couldn't save — try again."}
        </p>
      )}
    </form>
  );
}

/**
 * Remove, or merge into another.
 *
 * The copy states the counts because the deletion is not reversible and not visible: the
 * spending survives and becomes uncategorised, which is a change to every chart that
 * groups by category. Merging is the option most people actually want, so it sits here
 * rather than behind a separate flow — and it is only offered against categories of the
 * same kind, because the alternative files spending under income.
 */
function RemoveCategory({
  category,
  siblings,
  onDone,
}: {
  category: Category;
  siblings: Category[];
  onDone: () => void;
}) {
  const remove = useDeleteCategory();
  const targets = siblings.filter((c) => c.id !== category.id && c.kind === category.kind);
  const [into, setInto] = useState('');

  const consequences: string[] = [];
  if (category.transaction_count > 0) {
    consequences.push(
      `${category.transaction_count} ${category.transaction_count === 1 ? 'entry keeps its amount and loses its category' : 'entries keep their amounts and lose their category'}`,
    );
  }
  if (category.budget_count > 0) {
    consequences.push(
      `${category.budget_count} ${category.budget_count === 1 ? 'budget is' : 'budgets are'} removed`,
    );
  }
  if (category.recurring_count > 0) {
    consequences.push(
      `${category.recurring_count} recurring ${category.recurring_count === 1 ? 'item loses its category' : 'items lose their category'}`,
    );
  }

  return (
    <div className="flex flex-col gap-3 border-b border-line px-5 py-4">
      <div className="text-[14.5px] font-semibold text-ink">Remove {category.name}?</div>
      <p className="text-[13.5px] leading-relaxed text-muted">
        {into
          ? `Everything filed under ${category.name} moves to ${targets.find((t) => t.id === into)?.name}. Budgets for the same month are added together.`
          : consequences.length > 0
            ? `${consequences.join('. ')}. Nothing is deleted except the category itself.`
            : 'Nothing is filed under it, so nothing else changes.'}
      </p>
      {targets.length > 0 && (
        <label className="flex flex-col gap-1.5 text-[13px] text-muted">
          Move everything to
          <select
            value={into}
            onChange={(e) => setInto(e.target.value)}
            className="h-11 rounded-input border border-line-2 bg-field px-3 text-[15px] text-ink"
          >
            <option value="">Nothing — just remove it</option>
            {targets.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </select>
        </label>
      )}
      <div className="flex flex-wrap items-center gap-2.5">
        <Button
          type="button"
          disabled={remove.isPending}
          onClick={() =>
            remove.mutate({ id: category.id, into: into || undefined }, { onSuccess: onDone })
          }
        >
          {remove.isPending ? 'Removing…' : into ? 'Merge' : 'Remove'}
        </Button>
        <Button type="button" variant="ghost" onClick={onDone}>
          Cancel
        </Button>
      </div>
      {remove.isError && (
        <p className="text-[13px] text-over">
          {remove.error instanceof ApiError
            ? remove.error.message
            : "Couldn't remove it — try again."}
        </p>
      )}
    </div>
  );
}

/**
 * Everything on file, as one file.
 *
 * The export beside it is one month of transactions — a report, useful for a spreadsheet
 * and useless for leaving. This is the whole ledger: accounts, budgets, goals, assets,
 * schedules, every transaction. Holding somebody's financial history is only defensible
 * if they can take it with them.
 */
function FullExportRow() {
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);

  return (
    <Row
      label="Download everything"
      hint={
        failed
          ? "Couldn't build the file — nothing was downloaded. Try again."
          : 'Every account, transaction, budget, goal and schedule, as JSON.'
      }
    >
      <Button
        variant="secondary"
        disabled={busy}
        onClick={() => {
          setBusy(true);
          setFailed(false);
          downloadExport()
            .catch(() => setFailed(true))
            .finally(() => setBusy(false));
        }}
      >
        {busy ? 'Preparing…' : 'Download'}
      </Button>
    </Row>
  );
}

/**
 * Close the account for good.
 *
 * Confirmed by typing the address rather than the password, because a Google sign-in has
 * no password and locking those people out of deleting their own account would be the app
 * keeping data because somebody could not phrase the request. The bearer token already
 * proved who this is; what the typing adds is deliberateness.
 *
 * The consequences are spelled out before the field appears, not after. A confirmation
 * that explains itself only once you have committed to it is theatre.
 */
function DeleteAccountRow({ email, onDeleted }: { email: string; onDeleted: () => void }) {
  const remove = useDeleteMyAccount();
  const [open, setOpen] = useState(false);
  const [typed, setTyped] = useState('');
  const matches = typed.trim().toLowerCase() === email.trim().toLowerCase() && email !== '';

  if (!open) {
    return (
      <Row label="Delete account" hint="Removes everything, permanently. There's no undo.">
        <Button variant="secondary" onClick={() => setOpen(true)}>
          Delete
        </Button>
      </Row>
    );
  }

  return (
    <div className="flex flex-col gap-2.5">
      <div className="text-[15px] font-semibold text-ink">Delete this account?</div>
      <p className="text-[13.5px] leading-relaxed text-muted">
        Every transaction, account, budget, goal, asset and schedule goes with it, along with your
        sign-in. It cannot be undone and there is no grace period. Download everything first if you
        might want it.
      </p>
      <label className="flex flex-col gap-1.5 text-[13px] text-muted">
        Type <span className="font-semibold text-ink-2">{email}</span> to confirm
        <TextInput
          value={typed}
          onChange={(e) => setTyped(e.target.value)}
          aria-label="Confirm your email address"
          autoComplete="off"
        />
      </label>
      <div className="flex flex-wrap items-center gap-2.5">
        <Button
          type="button"
          disabled={!matches || remove.isPending}
          onClick={() => remove.mutate(typed.trim(), { onSuccess: onDeleted })}
        >
          {remove.isPending ? 'Deleting…' : 'Delete for good'}
        </Button>
        <Button
          type="button"
          variant="ghost"
          onClick={() => {
            setOpen(false);
            setTyped('');
          }}
        >
          Cancel
        </Button>
      </div>
      {remove.isError && (
        <p className="text-[13px] text-over">
          {remove.error instanceof ApiError
            ? remove.error.message
            : "Couldn't delete it — try again."}
        </p>
      )}
    </div>
  );
}

/**
 * The way in. Manual entry was the only one, so catching up a month meant typing a
 * month — and the thing most likely to stop someone using this at all.
 */
function ImportRow() {
  const [open, setOpen] = useState(false);
  return (
    <>
      <Row
        label="Import a statement"
        hint="A CSV from your bank. It's read in your browser, and you see what would be created before anything is."
      >
        <Button variant="secondary" onClick={() => setOpen(true)}>
          Import CSV
        </Button>
      </Row>
      {open && <ImportSheet onClose={() => setOpen(false)} />}
    </>
  );
}

/**
 * Export the month — all of it.
 *
 * This read the transactions list's first page and wrote those rows to a CSV under the
 * label "N transactions in August". Both halves were drawn from the same truncated
 * array, so they agreed with each other and disagreed with the month: a busy month
 * exported its most recent fifty entries and said fifty was the number.
 *
 * The count now comes from the server's `total` and the rows are fetched page by page on
 * the click. Fetching on the click rather than on render keeps the settings screen from
 * pulling a whole month it will probably never export.
 */
function ExportRow() {
  const money = useMoney();
  const month = currentMonth();
  const page = useTransactions({ month });
  const categories = useCategories();
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const total = page.data?.total ?? 0;

  async function exportCsv() {
    setBusy(true);
    setFailed(false);
    try {
      const { rows } = await fetchAllTransactions({ month });
      const names = new Map((categories.data ?? []).map((c) => [c.id, c.name]));
      const csv = toCsv(rows, names, money.code);
      const blob = new Blob([csv], { type: 'text/csv;charset=utf-8' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `frankly-${month}.csv`;
      a.click();
      URL.revokeObjectURL(url);
    } catch {
      // A half-written CSV is worse than none: it would look complete. Say nothing was
      // written rather than hand over a file that quietly stops partway.
      setFailed(true);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Row
      label="Export this month"
      hint={
        failed
          ? "Couldn't fetch the whole month — nothing was downloaded. Try again."
          : `${total} ${total === 1 ? 'transaction' : 'transactions'} in ${monthLabel(month)}.`
      }
    >
      <Button variant="secondary" disabled={total === 0 || busy} onClick={() => void exportCsv()}>
        {busy ? 'Preparing…' : 'Export CSV'}
      </Button>
    </Row>
  );
}

/** `currency` is the ISO code, not the symbol: a CSV lands in a spreadsheet, where a
 *  code is unambiguous and a symbol is a formatting guess someone else's tool will make. */
function toCsv(rows: Transaction[], names: Map<string, string>, currency: string): string {
  const head = ['Date', 'Description', 'Merchant', 'Category', 'Kind', `Amount (${currency})`];
  const esc = (v: string) => `"${v.replace(/"/g, '""')}"`;
  const lines = rows.map((t) =>
    [
      t.occurred_on,
      esc(t.description),
      esc(t.merchant ?? ''),
      esc(t.category_id ? (names.get(t.category_id) ?? '') : ''),
      t.kind,
      (t.amount_cents / 100).toFixed(2),
    ].join(','),
  );
  return [head.join(','), ...lines].join('\n');
}

// Monday first, because 0 is Monday on the server — `date.weekday()`, not a
// Sunday-first calendar convention. The index into this array *is* the stored value,
// so reordering it silently moves everyone's digest.
const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

function hourLabel(hour: number) {
  return `${String(hour).padStart(2, '0')}:00`;
}

function DigestRow({ timezone }: { timezone: string | null }) {
  const prefs = useNotifications();
  const update = useUpdateNotifications();
  const on = prefs.data?.weekly_digest ?? true;
  const weekday = prefs.data?.send_weekday ?? 0;
  const hour = prefs.data?.send_hour ?? 8;
  const busy = prefs.isPending || update.isPending;

  return (
    <div className="flex flex-col gap-2.5">
      <Row
        label="Weekly summary"
        hint={
          on
            ? // Named rather than implied. Without a zone the server falls back to UTC,
              // and "08:00" meaning something four hours off is exactly the sort of
              // quiet wrongness worth one extra clause to avoid.
              `${DAYS[weekday]} at ${hourLabel(hour)}, ${
                timezone ? `in ${timezone}` : 'UTC — set a time zone above to use your own'
              }. Sign-in codes always come regardless.`
            : 'Off. Sign-in codes always come regardless.'
        }
      >
        <Button
          variant="secondary"
          disabled={busy}
          onClick={() => update.mutate({ weekly_digest: !on })}
          aria-pressed={on}
        >
          {update.isPending ? 'Saving…' : on ? 'On' : 'Off'}
        </Button>
      </Row>
      {on && (
        <div className="flex flex-wrap items-center gap-2.5">
          <select
            value={weekday}
            disabled={busy}
            onChange={(e) => update.mutate({ send_weekday: Number(e.target.value) })}
            aria-label="Day the weekly summary arrives"
            className="h-11 min-w-0 flex-1 rounded-input border border-line-2 bg-field px-3 text-[16px] text-ink"
          >
            {DAYS.map((day, index) => (
              <option key={day} value={index}>
                {day}
              </option>
            ))}
          </select>
          <select
            value={hour}
            disabled={busy}
            onChange={(e) => update.mutate({ send_hour: Number(e.target.value) })}
            aria-label="Hour the weekly summary arrives"
            className="h-11 min-w-0 flex-1 rounded-input border border-line-2 bg-field px-3 text-[16px] text-ink"
          >
            {Array.from({ length: 24 }, (_, h) => (
              <option key={h} value={h}>
                {hourLabel(h)}
              </option>
            ))}
          </select>
        </div>
      )}
    </div>
  );
}
