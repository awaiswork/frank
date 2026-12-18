/** TanStack Query hooks — one place per resource (technical-plan.md §9). */

import {
  useInfiniteQuery,
  useMutation,
  useQuery,
  useQueryClient,
  type QueryClient,
} from '@tanstack/react-query';
import { apiFetch, apiFetchBlob, json } from './client';
import type {
  Account,
  AccountCreate,
  AccountsPayload,
  AdviceHistory,
  Asset,
  AssetGroup,
  BudgetActual,
  Category,
  CategoryCreate,
  CategoryUpdate,
  DailyNote,
  DetectedRecurring,
  Features,
  Goal,
  ImportResult,
  ImportRow,
  InsightsSummary,
  LabelSuggestion,
  LendPayload,
  NetWorth,
  NlDraft,
  Notifications,
  AssetContribution,
  AssetFlow,
  Portfolio,
  Recurring,
  ReconcileTreatment,
  RecurringCreate,
  Transaction,
  TransactionsPage,
  TransactionCreate,
  Upcoming,
  User,
} from './types';

const qs = (params: Record<string, string | undefined>): string => {
  const entries = Object.entries(params).filter(([, v]) => v != null && v !== '');
  return entries.length ? `?${new URLSearchParams(entries as [string, string][])}` : '';
};

// Money writes ripple into the budget + insights aggregates (the "64% -> 71%"
// moment), so invalidate them together after any transaction change. 'daily' is in
// here because the server re-reads the mood on every fetch and rewrites the note if
// the day has turned — that's what keeps Frankly's line and the ambient glow honest
// the instant you log something.
function invalidateMoney(client: QueryClient): void {
  void client.invalidateQueries({ queryKey: ['transactions'] });
  void client.invalidateQueries({ queryKey: ['budgets'] });
  void client.invalidateQueries({ queryKey: ['insights'] });
  void client.invalidateQueries({ queryKey: ['daily'] });
  // Balances are derived from the same rows, so any transaction write moves them too.
  void client.invalidateQueries({ queryKey: ['accounts'] });
}

// --- Accounts ---------------------------------------------------------------

export function useAccounts(includeArchived = false) {
  return useQuery({
    queryKey: ['accounts', includeArchived],
    queryFn: () =>
      apiFetch<AccountsPayload>(`/accounts${includeArchived ? '?include_archived=true' : ''}`),
  });
}

export function useCreateAccount() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: AccountCreate) =>
      apiFetch<Account>('/accounts', { method: 'POST', body: json(body) }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['accounts'] }),
  });
}

export function useUpdateAccount() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({
      id,
      ...body
    }: { id: string } & Partial<AccountCreate> & { archived?: boolean }) =>
      apiFetch<Account>(`/accounts/${id}`, { method: 'PATCH', body: json(body) }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['accounts'] }),
  });
}

export function useLend() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: LendPayload) =>
      apiFetch<Account>('/accounts/lend', { method: 'POST', body: json(body) }),
    // Writes a transfer, so it moves balances and the activity list with it.
    onSuccess: () => invalidateMoney(client),
  });
}

export function useReconcileAccount() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({
      id,
      actualBalanceCents,
      treatment,
      categoryId,
    }: {
      id: string;
      actualBalanceCents: number;
      // Optional so an existing caller keeps the old behaviour rather than silently
      // starting to write spending — the server defaults to `correction` for the same
      // reason.
      treatment?: ReconcileTreatment;
      categoryId?: string | null;
    }) =>
      apiFetch<Account>(`/accounts/${id}/reconcile`, {
        method: 'POST',
        body: json({
          actual_balance_cents: actualBalanceCents,
          treatment,
          category_id: categoryId ?? undefined,
        }),
      }),
    // Writes a transaction, so it moves everything a transaction moves — including the
    // activity list, where the correction has to be visible.
    onSuccess: () => invalidateMoney(client),
  });
}

export function useDeleteAccount() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (id: string) => apiFetch<void>(`/accounts/${id}`, { method: 'DELETE' }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['accounts'] }),
  });
}

/** Everything off — what we assume until the server tells us otherwise. */
const ALL_OFF: Features = {
  ai_enabled: false,
  nl_capture: false,
  advisor: false,
  ai_daily_note: false,
};

/**
 * Server-owned feature flags. The model-backed features cost API usage, so this
 * fails closed: if the flags can't be read we treat them as off (and the API
 * would 503 those calls anyway). `ready` distinguishes "known off" from "not
 * loaded yet", so we never flash "coming soon" at someone who has them on.
 */
export function useFeatures(): { features: Features; ready: boolean } {
  const query = useQuery({
    queryKey: ['features'],
    // Per account: Ask Frankly can be on for one user and off for the rest, so the
    // answer has to come from who is asking. Every caller sits inside the signed-in
    // app, and sign-out clears the query cache, so it can't leak between accounts.
    queryFn: () => apiFetch<Features>('/me/features'),
    staleTime: Infinity,
    retry: 1,
  });
  return { features: query.data ?? ALL_OFF, ready: !query.isPending };
}

export function useCategories() {
  return useQuery({
    queryKey: ['categories'],
    queryFn: () => apiFetch<Category[]>('/categories'),
    staleTime: 5 * 60 * 1000,
  });
}

/**
 * Creating, editing and removing a category all invalidate money, not just the category
 * list. A rename changes what every chart's legend says, a merge moves spending from one
 * slice to another, and a delete empties a budget — so the figures downstream are stale
 * the moment any of these succeeds.
 */
function categoryChanged(client: QueryClient) {
  void client.invalidateQueries({ queryKey: ['categories'] });
  invalidateMoney(client);
}

export function useCreateCategory() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: CategoryCreate) =>
      apiFetch<Category>('/categories', { method: 'POST', body: json(body) }),
    onSuccess: () => categoryChanged(client),
  });
}

export function useUpdateCategory() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...body }: CategoryUpdate & { id: string }) =>
      apiFetch<Category>(`/categories/${id}`, { method: 'PATCH', body: json(body) }),
    onSuccess: () => categoryChanged(client),
  });
}

/** `into` merges rather than deletes — see the router for what happens to budgets. */
export function useDeleteCategory() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, into }: { id: string; into?: string }) =>
      apiFetch<void>(`/categories/${id}${into ? `?into=${into}` : ''}`, { method: 'DELETE' }),
    onSuccess: () => categoryChanged(client),
  });
}

/**
 * What this user has filed under which category, by the label they typed.
 *
 * Fetched once and matched locally: the alternative is a request per keystroke while
 * someone types a description, which is a lot of round-trips to save one tap. The map is
 * capped server-side, and it is only invalidated when money changes, so it costs one
 * request per session in practice.
 */
export function useLabelSuggestions() {
  return useQuery({
    queryKey: ['transactions', 'labels'],
    queryFn: () => apiFetch<LabelSuggestion[]>('/transactions/labels'),
    staleTime: 5 * 60 * 1000,
  });
}

/**
 * Everything on file, as a file.
 *
 * Not a `useQuery`: it runs on a click and its result is a download, not something a
 * screen renders. Caching a copy of someone's entire ledger in memory to show a button
 * would be the wrong shape twice over.
 */
export async function downloadExport(): Promise<void> {
  const blob = await apiFetchBlob('/export');
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = `frankly-${new Date().toISOString().slice(0, 10)}.json`;
  a.click();
  URL.revokeObjectURL(url);
}

/**
 * Delete the *user's* account — not a bank account, which is `useDeleteAccount` above.
 * Confirmed by typing the address.
 *
 * No cache invalidation on success: there is nothing left to invalidate, and the caller
 * signs out immediately. Refetching would fire a round of 401s on the way to the login
 * screen.
 */
export function useDeleteMyAccount() {
  return useMutation({
    mutationFn: (email: string) =>
      apiFetch<void>('/me', { method: 'DELETE', body: json({ email }) }),
  });
}

export interface ImportPayload {
  rows: ImportRow[];
  account_id: string | null;
  allow_duplicates?: number[];
}

/**
 * Import a statement, or — with `dry` — find out what importing it would do.
 *
 * The dry pass is not an optimisation, it is the confirm step: a bulk write is the one
 * place where "are you sure" has to mean something more specific than a shrug, and the
 * only honest version of it is the server saying what it would create and what it thinks
 * you already have.
 */
export function useImport() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ dry, ...body }: ImportPayload & { dry?: boolean }) =>
      apiFetch<ImportResult>(`/transactions/import${dry ? '?dry=true' : ''}`, {
        method: 'POST',
        body: json(body),
      }),
    onSuccess: (result) => {
      // A dry run changed nothing, so invalidating would throw away good caches and
      // re-fetch the whole money surface to learn the same numbers back.
      if (!result.dry) invalidateMoney(client);
    },
  });
}

export interface TransactionFilters {
  month?: string;
  categoryId?: string;
  q?: string;
}

function transactionsUrl(filters: TransactionFilters, page?: number): string {
  return `/transactions${qs({
    month: filters.month,
    category_id: filters.categoryId,
    q: filters.q,
    page: page && page > 1 ? String(page) : undefined,
  })}`;
}

/**
 * The first page, for the screens that only ever wanted a handful — Home's five most
 * recent, and QuickAdd's category ranking. They read `.items`; the count beside them, if
 * they ever grow one, must come from `.total`.
 */
export function useTransactions(filters: TransactionFilters) {
  return useQuery({
    queryKey: ['transactions', filters],
    queryFn: () => apiFetch<TransactionsPage>(transactionsUrl(filters)),
  });
}

/**
 * Every page, fetched as the reader asks for them.
 *
 * The month list used this endpoint's first page and rendered it as the month. Nothing
 * said otherwise — the response was a bare array and fifty of anything looks like a lot —
 * so a busy month silently lost its older days. `has_more` comes from the server rather
 * than from `items.length === page_size`, which is wrong on an exactly-full last page.
 */
export function useTransactionPages(filters: TransactionFilters) {
  return useInfiniteQuery({
    queryKey: ['transactions', 'paged', filters],
    initialPageParam: 1,
    queryFn: ({ pageParam }) => apiFetch<TransactionsPage>(transactionsUrl(filters, pageParam)),
    getNextPageParam: (last) => (last.has_more ? last.page + 1 : undefined),
  });
}

/**
 * Every transaction matching the filters, in one array — for the CSV export, which has
 * to cover the month or misreport it.
 *
 * Deliberately not a hook: it runs on a click, not on a render, and a query that pulls
 * an unbounded number of pages should be something a caller asks for once rather than
 * something a screen holds. The cap is a guard against a filter that matches far more
 * than anyone meant to export, not a limit anyone should hit.
 */
export async function fetchAllTransactions(
  filters: TransactionFilters,
  maxPages = 200,
): Promise<{ rows: Transaction[]; complete: boolean }> {
  const rows: Transaction[] = [];
  for (let page = 1; page <= maxPages; page++) {
    const body = await apiFetch<TransactionsPage>(transactionsUrl(filters, page));
    rows.push(...body.items);
    if (!body.has_more) return { rows, complete: true };
  }
  return { rows, complete: false };
}

export function useCreateTransaction() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: TransactionCreate) =>
      apiFetch<Transaction>('/transactions', { method: 'POST', body: json(body) }),
    onSuccess: () => invalidateMoney(client),
  });
}

// NL capture: parse only — never writes, so no invalidation. The user confirms
// each draft through useCreateTransaction.
export function useParseNl() {
  return useMutation({
    mutationFn: (text: string) =>
      apiFetch<NlDraft[]>('/nl/parse', { method: 'POST', body: json({ text }) }),
  });
}

// --- Notifications -----------------------------------------------------------

export function useNotifications() {
  return useQuery({
    queryKey: ['notifications'],
    queryFn: () => apiFetch<Notifications>('/notifications'),
  });
}

export function useUpdateNotifications() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: Partial<Notifications>) =>
      apiFetch<Notifications>('/notifications', { method: 'PATCH', body: json(body) }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['notifications'] }),
  });
}

// --- Assets and net worth ----------------------------------------------------

/**
 * What everything is worth against what went into it.
 *
 * A gain here is **on paper**. It is not income, it never reaches safe-to-spend, and it
 * must not: a fund rising does not give anybody more money to spend this month.
 */
export function usePortfolio(group?: AssetGroup) {
  return useQuery({
    queryKey: ['portfolio', group ?? 'all'],
    queryFn: () => apiFetch<Portfolio>(`/assets/portfolio${group ? `?group=${group}` : ''}`),
  });
}

export function useAssetContributions(assetId: string | null) {
  return useQuery({
    queryKey: ['assets', assetId, 'contributions'],
    queryFn: () => apiFetch<AssetContribution[]>(`/assets/${assetId}/contributions`),
    enabled: assetId !== null,
  });
}

/**
 * Money into an asset, or back out of it.
 *
 * Invalidates the portfolio and net worth, but nothing that counts spending — a
 * contribution moves no balance and reaches no aggregate, which is exactly what makes
 * double-counting against the cash side impossible.
 */
export function useAddContribution() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({
      assetId,
      ...body
    }: {
      assetId: string;
      kind: AssetFlow;
      amount_cents: number;
      occurred_on?: string;
      note?: string | null;
    }) =>
      apiFetch<AssetContribution>(`/assets/${assetId}/contributions`, {
        method: 'POST',
        body: json(body),
      }),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['portfolio'] });
      void client.invalidateQueries({ queryKey: ['assets'] });
    },
  });
}

export function useDeleteContribution() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ assetId, id }: { assetId: string; id: string }) =>
      apiFetch<void>(`/assets/${assetId}/contributions/${id}`, { method: 'DELETE' }),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['portfolio'] });
      void client.invalidateQueries({ queryKey: ['assets'] });
    },
  });
}

export function useAssets() {
  return useQuery({ queryKey: ['assets'], queryFn: () => apiFetch<Asset[]>('/assets') });
}

export function useNetWorth() {
  return useQuery({
    queryKey: ['net-worth'],
    queryFn: () => apiFetch<NetWorth>('/assets/net-worth'),
  });
}

function invalidateWorth(client: QueryClient): void {
  void client.invalidateQueries({ queryKey: ['assets'] });
  void client.invalidateQueries({ queryKey: ['net-worth'] });
}

export function useCreateAsset() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: {
      name: string;
      group: AssetGroup;
      value_cents: number;
      valued_on?: string;
    }) => apiFetch<Asset>('/assets', { method: 'POST', body: json(body) }),
    onSuccess: () => invalidateWorth(client),
  });
}

export function useValueAsset() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...body }: { id: string; value_cents: number; valued_on?: string }) =>
      apiFetch<Asset>(`/assets/${id}/valuations`, { method: 'POST', body: json(body) }),
    onSuccess: () => invalidateWorth(client),
  });
}

export function useUpdateAsset() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...body }: { id: string; archived?: boolean; name?: string }) =>
      apiFetch<Asset>(`/assets/${id}`, { method: 'PATCH', body: json(body) }),
    onSuccess: () => invalidateWorth(client),
  });
}

// --- Recurring ---------------------------------------------------------------

export function useRecurring() {
  return useQuery({
    queryKey: ['recurring'],
    queryFn: () => apiFetch<Recurring[]>('/recurring'),
  });
}

export function useCreateRecurring() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: RecurringCreate) =>
      apiFetch<Recurring>('/recurring', { method: 'POST', body: json(body) }),
    // A template starting today generates its first row on the very next money read,
    // so everything that counts money has to be refetched, not just this list.
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['recurring'] });
      invalidateMoney(client);
    },
  });
}

export function useUpdateRecurring() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({
      id,
      ...body
    }: { id: string } & Partial<RecurringCreate> & { archived?: boolean }) =>
      apiFetch<Recurring>(`/recurring/${id}`, { method: 'PATCH', body: json(body) }),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['recurring'] });
      invalidateMoney(client);
    },
  });
}

export function useDeleteRecurring() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (id: string) => apiFetch<void>(`/recurring/${id}`, { method: 'DELETE' }),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['recurring'] });
      invalidateMoney(client);
    },
  });
}

/**
 * Repeats already in the ledger that nobody has declared.
 *
 * Kept out of the money fan-out on purpose: it is a suggestion, not a figure, and it
 * changes about as often as somebody's subscriptions do. Refetching it whenever a coffee
 * is logged would be a full history scan for no new information.
 */
export function useDetectedRecurring() {
  return useQuery({
    queryKey: ['recurring', 'detected'],
    queryFn: () => apiFetch<DetectedRecurring[]>('/recurring/detected'),
    staleTime: 30 * 60 * 1000,
  });
}

export function useUpcoming() {
  return useQuery({
    queryKey: ['upcoming'],
    queryFn: () => apiFetch<Upcoming[]>('/recurring/upcoming'),
  });
}

export function useSkipOccurrence() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, on, skip }: { id: string; on: string; skip: boolean }) =>
      skip
        ? apiFetch<void>(`/recurring/${id}/skips`, {
            method: 'POST',
            body: json({ skip_on: on }),
          })
        : apiFetch<void>(`/recurring/${id}/skips/${on}`, { method: 'DELETE' }),
    // Skipping changes what is reserved, so safe-to-spend moves with it.
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['upcoming'] });
      invalidateMoney(client);
    },
  });
}

export function useUpdateMe() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: {
      monthly_income_cents?: number;
      currency?: string;
      timezone?: string | null;
    }) => apiFetch<User>('/me', { method: 'PATCH', body: json(body) }),
    // Every one of these changes a number the server derives, not just a profile field:
    // income moves safe-to-spend, and timezone moves what day the server thinks it is —
    // which re-dates the note, the streak, the pace marker and the burn window. Only
    // ['insights'] used to be invalidated, so the daily note kept its hour-long cache
    // and sat there contradicting the figure above it.
    onSuccess: () => invalidateMoney(client),
  });
}

// Frankly's daily check-in, and the single source of the day's mood (the ambient
// field reads it too). The server caches the text per mood, so refetching is cheap
// and never buys a second model call while the day's read holds.
export function useDailyNote() {
  return useQuery({
    queryKey: ['daily'],
    queryFn: () => apiFetch<DailyNote>('/advisor/daily'),
    staleTime: 60 * 60 * 1000,
  });
}

export function useAdviceHistory() {
  return useQuery({
    queryKey: ['advice'],
    queryFn: () => apiFetch<AdviceHistory[]>('/advisor/history'),
  });
}

export function useSetFollowed() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, followed }: { id: string; followed: boolean }) =>
      apiFetch<AdviceHistory>(`/advisor/${id}`, {
        method: 'PATCH',
        body: json({ user_followed: followed }),
      }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['advice'] }),
  });
}

export function useDeleteTransaction() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (id: string) => apiFetch<void>(`/transactions/${id}`, { method: 'DELETE' }),
    onSuccess: () => invalidateMoney(client),
  });
}

export function useBudgets(month: string) {
  return useQuery({
    queryKey: ['budgets', month],
    queryFn: () => apiFetch<BudgetActual[]>(`/budgets${qs({ month })}`),
  });
}

export function useDeleteBudget(month: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (categoryId: string) =>
      apiFetch<void>(`/budgets/${categoryId}${qs({ month })}`, { method: 'DELETE' }),
    // Removing a limit changes what safe-to-spend holds back, so insights move too.
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['budgets'] });
      void client.invalidateQueries({ queryKey: ['insights'] });
    },
  });
}

export function useUpsertBudget(month: string) {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ categoryId, limitCents }: { categoryId: string; limitCents: number }) =>
      apiFetch<BudgetActual>(`/budgets/${categoryId}${qs({ month })}`, {
        method: 'PUT',
        body: json({ limit_cents: limitCents }),
      }),
    onSuccess: () => {
      // Not just this month's key: the first write to a month copies the carried set
      // in, so rows the user did not touch have genuinely changed on the server.
      void client.invalidateQueries({ queryKey: ['budgets'] });
      void client.invalidateQueries({ queryKey: ['insights'] });
    },
  });
}

export function useInsights(month: string) {
  return useQuery({
    queryKey: ['insights', month],
    queryFn: () => apiFetch<InsightsSummary>(`/insights/summary${qs({ month })}`),
  });
}

export function useGoals(includeArchived = false) {
  return useQuery({
    queryKey: ['goals', includeArchived],
    queryFn: () =>
      apiFetch<Goal[]>(`/goals${qs({ include_archived: includeArchived ? 'true' : undefined })}`),
  });
}

export function useCreateGoal() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: (body: { name: string; target_cents: number; due_date?: string | null }) =>
      apiFetch<Goal>('/goals', { method: 'POST', body: json(body) }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['goals'] }),
  });
}

export function useUpdateGoal() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...body }: { id: string; archived?: boolean; name?: string }) =>
      apiFetch<Goal>(`/goals/${id}`, { method: 'PATCH', body: json(body) }),
    onSuccess: () => void client.invalidateQueries({ queryKey: ['goals'] }),
  });
}

export function useContribute() {
  const client = useQueryClient();
  return useMutation({
    mutationFn: ({ id, amountCents }: { id: string; amountCents: number }) =>
      apiFetch<unknown>(`/goals/${id}/contributions`, {
        method: 'POST',
        body: json({ amount_cents: amountCents }),
      }),
    onSuccess: () => {
      void client.invalidateQueries({ queryKey: ['goals'] });
      void client.invalidateQueries({ queryKey: ['insights'] });
    },
  });
}
