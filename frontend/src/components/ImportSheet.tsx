import { useMemo, useState } from 'react';
import { ApiError } from '../api/client';
import { useAccounts, useCategories, useImport, useLabelSuggestions } from '../api/hooks';
import type { ImportMatch, ImportRow } from '../api/types';
import {
  buildRows,
  guessColumns,
  parseCsv,
  sniffDelimiter,
  type ColumnRole,
  type RejectedRow,
  type StatementRow,
} from '../lib/csv';
import { suggestCategory } from '../lib/categories';
import { useModal } from '../lib/useModal';
import { useMoney } from '../lib/useMoney';
import { Button, Card, Portal } from './ui';

/**
 * Bring a bank statement in.
 *
 * Four steps, and the order is the point: **pick a file → say what its columns mean →
 * look at what would be created → confirm.** The file is parsed in the browser and
 * nothing reaches the server until the third step's dry run, which asks the server what
 * it would do without doing it.
 *
 * The screen refuses to be clever in three specific places, because each is somewhere a
 * confident guess produces a plausible wrong ledger:
 *
 * * **Which way the amounts point.** Banks sign debits negative or positive about
 *   evenly, and some just label the column "Amount". Inferring it from a sample is
 *   backwards for the whole file when the sample is unrepresentative, so the reading is
 *   shown and can be flipped.
 * * **Day-first or month-first.** `03/04/2026` is two different dates and the string
 *   cannot say which. Guessing misdates rows by up to eleven months while looking
 *   entirely normal.
 * * **What is a duplicate.** Reported, never enforced — two identical coffees on one day
 *   is real, and refusing the second is refusing honest data to prevent a mistake.
 *
 * Lines that could not be read are listed rather than skipped. An importer that quietly
 * drops what it did not understand leaves a ledger that is short with nothing saying so.
 */
export function ImportSheet({ onClose }: { onClose: () => void }) {
  const overlayRef = useModal(onClose);
  const money = useMoney();
  const accounts = useAccounts();
  const categories = useCategories();
  const labels = useLabelSuggestions();
  const run = useImport();

  const [fileName, setFileName] = useState<string | null>(null);
  const [table, setTable] = useState<string[][]>([]);
  const [roles, setRoles] = useState<ColumnRole[]>([]);
  const [hasHeader, setHasHeader] = useState(true);
  const [dayFirst, setDayFirst] = useState(true);
  const [positiveIsSpend, setPositiveIsSpend] = useState(false);
  const [accountId, setAccountId] = useState<string>('');
  const [preview, setPreview] = useState<{
    rows: ImportRow[];
    duplicates: ImportMatch[];
    skipped: number;
  } | null>(null);
  const [keep, setKeep] = useState<Set<number>>(new Set());
  const [done, setDone] = useState<number | null>(null);
  const [readError, setReadError] = useState<string | null>(null);

  const open = accounts.data?.accounts.filter((a) => !a.archived_at) ?? [];
  const body = hasHeader ? table.slice(1) : table;
  const header = hasHeader ? (table[0] ?? []) : (table[0]?.map((_, i) => `Column ${i + 1}`) ?? []);

  const built = useMemo(
    () => buildRows(body, { roles, dayFirst, positiveIsSpend }),
    [body, roles, dayFirst, positiveIsSpend],
  );

  const ready = roles.includes('date') && (roles.includes('amount') || roles.includes('debit'));

  async function pick(file: File) {
    setReadError(null);
    setPreview(null);
    setDone(null);
    try {
      const text = await file.text();
      const parsed = parseCsv(text, sniffDelimiter(text));
      if (!parsed.length) {
        setReadError("That file has no rows in it — check it's the right one.");
        return;
      }
      setFileName(file.name);
      setTable(parsed);
      setRoles(guessColumns(parsed[0]));
    } catch {
      setReadError("Couldn't read that file.");
    }
  }

  /** Attach a category to each row from what the ledger already remembers. */
  function withCategories(rows: StatementRow[]): ImportRow[] {
    const available = categories.data ?? [];
    return rows.map((row) => ({
      ...row,
      category_id:
        row.kind === 'expense'
          ? suggestCategory(
              row.description,
              labels.data ?? [],
              available.filter((c) => c.kind === 'expense'),
            )
          : null,
    }));
  }

  function check() {
    const rows = withCategories(built.rows);
    run.mutate(
      { rows, account_id: accountId || null, dry: true },
      {
        onSuccess: (result) =>
          setPreview({ rows, duplicates: result.duplicates, skipped: result.skipped }),
      },
    );
  }

  function commit() {
    if (!preview) return;
    run.mutate(
      {
        rows: preview.rows,
        account_id: accountId || null,
        allow_duplicates: [...keep],
      },
      { onSuccess: (result) => setDone(result.imported) },
    );
  }

  const willImport = preview
    ? preview.rows.length - preview.duplicates.filter((d) => !keep.has(d.index)).length
    : 0;

  return (
    <Portal>
      <div
        ref={overlayRef}
        role="dialog"
        aria-modal="true"
        aria-label="Import a statement"
        className="fixed inset-0 z-50 flex items-end justify-center bg-black/40 p-0 sm:items-center sm:p-6"
      >
        <Card className="flex max-h-[92vh] w-full max-w-[640px] flex-col gap-4 overflow-y-auto rounded-b-none sm:rounded-b-[18px]">
          <div className="flex items-start justify-between gap-3">
            <div>
              <h2 className="font-display text-[19px] font-semibold tracking-[-0.02em]">
                Import a statement
              </h2>
              <p className="mt-1 text-[13.5px] text-muted">
                Your file is read here in the browser. Nothing is sent until you confirm.
              </p>
            </div>
            <button
              onClick={onClose}
              aria-label="Close"
              className="text-[20px] leading-none text-muted hover:text-ink"
            >
              ×
            </button>
          </div>

          {done !== null ? (
            <div className="flex flex-col gap-3">
              <p className="text-[15px] text-ink">
                Imported <span className="num font-semibold">{done}</span>{' '}
                {done === 1 ? 'transaction' : 'transactions'}.
              </p>
              <Button onClick={onClose}>Done</Button>
            </div>
          ) : (
            <>
              {/* 1 — the file */}
              <label className="flex flex-col gap-1.5 text-[13px] text-muted">
                CSV from your bank
                <input
                  type="file"
                  accept=".csv,text/csv,text/plain"
                  onChange={(e) => {
                    const file = e.target.files?.[0];
                    if (file) void pick(file);
                  }}
                  className="text-[14px] text-ink file:mr-3 file:rounded-input file:border file:border-line-2 file:bg-surface file:px-3 file:py-2 file:text-[13.5px] file:font-semibold file:text-ink"
                />
              </label>
              {readError && <p className="text-[13px] text-over">{readError}</p>}

              {table.length > 0 && (
                <>
                  <p className="text-[13px] text-muted">
                    {fileName} · <span className="num">{body.length}</span> lines
                  </p>

                  {/* 2 — what the columns mean */}
                  <div className="flex flex-col gap-2">
                    <div className="text-[14px] font-semibold text-ink">What is each column?</div>
                    <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
                      {header.map((name, i) => (
                        <label key={i} className="flex flex-col gap-1 text-[12.5px] text-muted">
                          <span className="truncate" title={name}>
                            {name || `Column ${i + 1}`}
                          </span>
                          <select
                            value={roles[i] ?? 'ignore'}
                            onChange={(e) => {
                              const next = [...roles];
                              next[i] = e.target.value as ColumnRole;
                              setRoles(next);
                              setPreview(null);
                            }}
                            className="h-10 rounded-input border border-line-2 bg-field px-2 text-[14px] text-ink"
                          >
                            {(
                              [
                                'ignore',
                                'date',
                                'description',
                                'amount',
                                'debit',
                                'credit',
                              ] as const
                            ).map((role) => (
                              <option key={role} value={role}>
                                {role === 'ignore' ? "Don't use" : role}
                              </option>
                            ))}
                          </select>
                        </label>
                      ))}
                    </div>
                  </div>

                  {/* 3 — the two things a file cannot tell us */}
                  <div className="flex flex-col gap-2 rounded-[12px] bg-inset p-3">
                    <Toggle
                      checked={hasHeader}
                      onChange={(v) => {
                        setHasHeader(v);
                        setPreview(null);
                      }}
                      label="The first line is column titles"
                    />
                    <Toggle
                      checked={dayFirst}
                      onChange={(v) => {
                        setDayFirst(v);
                        setPreview(null);
                      }}
                      label="Dates are day first (01/06 is 1 June)"
                    />
                    {roles.includes('amount') && (
                      <Toggle
                        checked={positiveIsSpend}
                        onChange={(v) => {
                          setPositiveIsSpend(v);
                          setPreview(null);
                        }}
                        label="A positive amount means money going out"
                      />
                    )}
                  </div>

                  <label className="flex flex-col gap-1.5 text-[13px] text-muted">
                    Which account is this?
                    <select
                      value={accountId}
                      onChange={(e) => {
                        setAccountId(e.target.value);
                        setPreview(null);
                      }}
                      className="h-11 rounded-input border border-line-2 bg-field px-3 text-[15px] text-ink"
                    >
                      <option value="">No account — counts as spending only</option>
                      {open.map((a) => (
                        <option key={a.id} value={a.id}>
                          {a.name}
                        </option>
                      ))}
                    </select>
                  </label>

                  {/* 4 — what would happen */}
                  {ready && (
                    <div className="flex flex-col gap-2">
                      <p className="text-[13.5px] text-muted">
                        Reads as <span className="num text-ink">{built.rows.length}</span>{' '}
                        {built.rows.length === 1 ? 'transaction' : 'transactions'}
                        {built.rejected.length > 0 && (
                          <>
                            {' · '}
                            <span className="text-over">
                              {built.rejected.length} unreadable{' '}
                              {built.rejected.length === 1 ? 'line' : 'lines'}
                            </span>
                          </>
                        )}
                        .
                      </p>
                      {built.rows[0] && (
                        <p className="text-[12.5px] text-muted">
                          First: {built.rows[0].occurred_on} · {built.rows[0].description} ·{' '}
                          <span className={built.rows[0].kind === 'income' ? 'text-go' : ''}>
                            {built.rows[0].kind === 'income' ? '+' : '−'}
                            {money.format(built.rows[0].amount_cents, { symbol: false })}
                          </span>
                        </p>
                      )}
                      {built.rejected.length > 0 && <Rejected rows={built.rejected} />}
                    </div>
                  )}

                  {preview && (
                    <div className="flex flex-col gap-2 rounded-[12px] border border-line-2 p-3">
                      <p className="text-[13.5px] text-ink">
                        Ready to import <span className="num font-semibold">{willImport}</span>.
                      </p>
                      {preview.duplicates.length > 0 && (
                        <>
                          <p className="text-[12.5px] text-muted">
                            {preview.duplicates.length} look like entries you already have. They'll
                            be skipped unless you say otherwise.
                          </p>
                          <div className="flex max-h-[160px] flex-col gap-1 overflow-y-auto">
                            {preview.duplicates.map((d) => (
                              <label
                                key={d.index}
                                className="flex items-center gap-2 text-[12.5px] text-muted"
                              >
                                <input
                                  type="checkbox"
                                  checked={keep.has(d.index)}
                                  onChange={(e) => {
                                    const next = new Set(keep);
                                    if (e.target.checked) next.add(d.index);
                                    else next.delete(d.index);
                                    setKeep(next);
                                  }}
                                />
                                <span className="truncate">
                                  {d.occurred_on} · {money.format(d.amount_cents)} · already:{' '}
                                  {d.existing_description}
                                </span>
                              </label>
                            ))}
                          </div>
                        </>
                      )}
                    </div>
                  )}

                  <div className="flex flex-wrap items-center gap-2.5">
                    {preview ? (
                      <Button onClick={commit} disabled={run.isPending || willImport === 0}>
                        {run.isPending ? 'Importing…' : `Import ${willImport}`}
                      </Button>
                    ) : (
                      <Button
                        onClick={check}
                        disabled={!ready || built.rows.length === 0 || run.isPending}
                      >
                        {run.isPending ? 'Checking…' : 'Check what this would do'}
                      </Button>
                    )}
                    <Button variant="ghost" onClick={onClose}>
                      Cancel
                    </Button>
                  </div>
                  {!ready && table.length > 0 && (
                    <p className="text-[13px] text-muted">
                      Pick which column holds the date, and which holds the amount.
                    </p>
                  )}
                  {run.isError && (
                    <p className="text-[13px] text-over">
                      {run.error instanceof ApiError
                        ? run.error.message
                        : "Couldn't reach the server — nothing was imported."}
                    </p>
                  )}
                </>
              )}
            </>
          )}
        </Card>
      </div>
    </Portal>
  );
}

function Toggle({
  checked,
  onChange,
  label,
}: {
  checked: boolean;
  onChange: (v: boolean) => void;
  label: string;
}) {
  return (
    <label className="flex items-center gap-2 text-[13.5px] text-ink-2">
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} />
      {label}
    </label>
  );
}

/** The lines that could not be read, shown rather than swallowed. */
function Rejected({ rows }: { rows: readonly RejectedRow[] }) {
  const [open, setOpen] = useState(false);
  return (
    <div className="text-[12.5px]">
      <button
        onClick={() => setOpen((v) => !v)}
        className="text-muted underline underline-offset-2 hover:text-ink"
      >
        {open ? 'Hide' : 'Show'} the lines I couldn't read
      </button>
      {open && (
        <div className="mt-1.5 flex max-h-[140px] flex-col gap-1 overflow-y-auto text-muted">
          {rows.map((r) => (
            <div key={r.line} className="truncate">
              Line {r.line}: {r.reason} — {r.cells.join(' · ')}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
