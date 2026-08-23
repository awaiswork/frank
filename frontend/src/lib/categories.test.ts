import { describe, expect, it } from 'vitest';
import type { Category, Kind, LabelSuggestion, Transaction } from '../api/types';
import { rankCategories, suggestCategory } from './categories';

const cat = (id: string, name: string, kind: Kind = 'expense'): Category => ({
  id,
  name,
  kind,
  color: null,
  transaction_count: 0,
  budget_count: 0,
  recurring_count: 0,
});

const tx = (categoryId: string | null, kind: Kind = 'expense'): Transaction => ({
  id: `t-${Math.random()}`,
  kind,
  account_id: null,
  counter_account_id: null,
  recurring_template_id: null,
  amount_cents: 100,
  currency: 'EUR',
  base_amount_cents: 100,
  description: 'x',
  merchant: null,
  occurred_on: '2026-07-27',
  category_id: categoryId,
  source: 'manual',
  created_at: '2026-07-27T00:00:00Z',
});

const CATEGORIES = [
  cat('bills', 'Bills'),
  cat('eating', 'Eating out'),
  cat('groceries', 'Groceries'),
  cat('salary', 'Income', 'income'),
];

describe('rankCategories', () => {
  it('puts the most-used category first', () => {
    const used = [tx('groceries'), tx('groceries'), tx('eating')];
    expect(rankCategories(CATEGORIES, used, 'expense').map((c) => c.name)).toEqual([
      'Groceries',
      'Eating out',
      'Bills',
    ]);
  });

  it('keeps never-used categories available, after the used ones', () => {
    const ranked = rankCategories(CATEGORIES, [tx('bills')], 'expense');
    expect(ranked.map((c) => c.name)).toEqual(['Bills', 'Eating out', 'Groceries']);
  });

  it('breaks ties by the original order rather than shuffling the chips', () => {
    // Same usage count everywhere -> the layout must stay stable between renders.
    const ranked = rankCategories(CATEGORIES, [], 'expense');
    expect(ranked.map((c) => c.name)).toEqual(['Bills', 'Eating out', 'Groceries']);
  });

  it('only offers categories matching the kind being logged', () => {
    expect(rankCategories(CATEGORIES, [], 'income').map((c) => c.name)).toEqual(['Income']);
  });

  it('ignores usage from the other kind', () => {
    // Income logged against a category must not promote it in the expense list.
    const ranked = rankCategories(CATEGORIES, [tx('groceries', 'income')], 'expense');
    expect(ranked.map((c) => c.name)).toEqual(['Bills', 'Eating out', 'Groceries']);
  });

  it('ignores uncategorised transactions', () => {
    expect(rankCategories(CATEGORIES, [tx(null), tx(null)], 'expense')).toHaveLength(3);
  });
});

describe('suggestCategory', () => {
  const dining = cat('c-dining', 'Eating out');
  const groceries = cat('c-groceries', 'Groceries');
  const bills = cat('c-bills', 'Bills');
  const available = [dining, groceries, bills];
  const s = (label: string, category_id: string, uses = 1): LabelSuggestion => ({
    label,
    category_id,
    uses,
  });

  it('matches a label exactly, however it was typed', () => {
    const map = [s('coffee', dining.id)];
    for (const typed of ['coffee', 'Coffee', '  COFFEE  ']) {
      expect(suggestCategory(typed, map, available)).toBe(dining.id);
    }
  });

  it('completes a prefix when exactly one label matches', () => {
    const map = [s('coffee', dining.id, 4)];
    expect(suggestCategory('cof', map, available)).toBe(dining.id);
  });

  it('refuses an ambiguous prefix rather than picking one', () => {
    // The wrong category is a real figure on a real chart. No guess beats a coin flip.
    //
    // The prefix has to be three characters or this asserts nothing: an earlier version
    // used 'co', which the length guard rejects before ambiguity is ever considered, so
    // the test passed with the ambiguity check deleted.
    const map = [s('coffee', dining.id, 4), s('coffee beans', groceries.id, 4)];
    expect(suggestCategory('cof', map, available)).toBeNull();
    // Narrow it until only one label survives and the answer comes back.
    expect(suggestCategory('coffee b', map, available)).toBe(groceries.id);
    // An exact hit still wins even though the longer label also starts with it.
    expect(suggestCategory('coffee', map, available)).toBe(dining.id);
  });

  it('will not complete a prefix from a label seen only once', () => {
    // One entry is not a habit, and a stray typo should not start steering later logs.
    expect(suggestCategory('cof', [s('coffee', dining.id, 1)], available)).toBeNull();
    expect(suggestCategory('coffee', [s('coffee', dining.id, 1)], available)).toBe(dining.id);
  });

  it('says nothing at all below three characters', () => {
    const map = [s('coffee', dining.id, 9)];
    expect(suggestCategory('c', map, available)).toBeNull();
    expect(suggestCategory('co', map, available)).toBeNull();
    expect(suggestCategory('', map, available)).toBeNull();
  });

  it('ignores a remembered category that is not on offer', () => {
    // The kind filters the chips — an income category must not be suggested for an
    // expense, and a since-deleted one must not be suggested at all.
    const map = [s('salary', 'c-income-gone', 9)];
    expect(suggestCategory('salary', map, available)).toBeNull();
  });

  it('has nothing to say about a label never seen before', () => {
    expect(suggestCategory('dentist', [s('coffee', dining.id, 9)], available)).toBeNull();
    expect(suggestCategory('dentist', [], available)).toBeNull();
  });
});
