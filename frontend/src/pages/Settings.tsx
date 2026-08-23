import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { ApiError } from '../api/client';
import {
  useCategories,
  useFeatures,
  useNotifications,
  fetchAllTransactions,
  useTransactions,
  useUpdateMe,
  useUpdateNotifications,
} from '../api/hooks';
import type { Category, Transaction, User } from '../api/types';
import { useAuth } from '../auth/useAuth';
import { CategoryAvatar } from '../components/CategoryAvatar';
import { ComingSoonBadge } from '../components/bits';
import { Button, Card, SectionLabel, TextInput } from '../components/ui';
import { currentMonth, monthLabel } from '../lib/date';
import { currencyMark, SUPPORTED_CURRENCIES } from '../lib/money';
import { useMoney } from '../lib/useMoney';

export function Settings() {
  const { user, setUser, logout, logoutEverywhere } = useAuth();
  const [endingAll, setEndingAll] = useState(false);
  const categories = useCategories();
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
        <Card className="p-0">
          {categories.data?.length ? (
            categories.data.map((c, i) => (
              <CategoryRow key={c.id} category={c} last={i === categories.data!.length - 1} />
            ))
          ) : (
            <p className="px-5 py-6 text-[14px] text-muted">Loading your categories…</p>
          )}
        </Card>
      </Block>

      <Block label="Your data">
        <Card className="flex flex-col gap-4">
          <ExportRow />
          <div className="h-px bg-line" />
          <Row label="Set-up walkthrough" hint="Re-run the welcome flow any time.">
            <Button variant="secondary" onClick={() => navigate('/onboarding')}>
              Replay setup
            </Button>
          </Row>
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

function CategoryRow({ category, last }: { category: Category; last: boolean }) {
  return (
    <div className={`flex items-center gap-3 px-5 py-3.5 ${last ? '' : 'border-b border-line'}`}>
      <CategoryAvatar initial={category.name.charAt(0)} category={category.name} size={34} />
      <span className="flex-1 text-[14.5px] font-medium text-ink">{category.name}</span>
      <span className="rounded-full bg-inset px-2.5 py-1 text-[11.5px] font-semibold tracking-[0.06em] text-muted uppercase">
        {category.kind}
      </span>
    </div>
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
