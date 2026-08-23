// @vitest-environment jsdom
import { cleanup, fireEvent, render } from '@testing-library/react';
import { afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { QuickAdd } from './QuickAdd';

// Accounts the mocked hook hands back. Mutable so a test can say "none yet".
let accounts: { id: string; name: string; archived_at: string | null }[] = [];
// What the ledger remembers about labels. Mutable so a test can say "nothing yet".
let labels: { label: string; category_id: string; uses: number }[] = [];

// The sheet only needs the shape of these, not a server.
vi.mock('../api/hooks', () => ({
  useCategories: () => ({
    data: [
      {
        id: 'c1',
        name: 'Fun',
        kind: 'expense',
        color: null,
        transaction_count: 0,
        budget_count: 0,
        recurring_count: 0,
      },
    ],
  }),
  // The list endpoint answers with a page now, not a bare array — see `TransactionsPage`.
  useTransactions: () => ({
    data: { items: [], total: 0, page: 1, page_size: 50, has_more: false },
  }),
  useLabelSuggestions: () => ({ data: labels }),
  useCreateTransaction: () => ({ mutate: vi.fn(), isPending: false }),
  useDeleteTransaction: () => ({ mutate: vi.fn() }),
  useAccounts: () => ({
    data: { accounts, total_cents: 0, ledger_starts_on: null },
  }),
}));

vi.mock('../auth/useAuth', () => ({ useAuth: () => ({ user: { id: 'u1' } }) }));

beforeAll(() => {
  // jsdom has no matchMedia; the sheet asks it whether the pointer is coarse.
  vi.stubGlobal('matchMedia', (query: string) => ({
    matches: false,
    media: query,
    addEventListener: () => {},
    removeEventListener: () => {},
  }));
});

/** Stand-in for the app behind the sheet, so we can watch it go inert. */
function mountAppRoot() {
  const appRoot = document.createElement('div');
  appRoot.id = 'root';
  const trigger = document.createElement('button');
  trigger.textContent = 'Log an expense';
  appRoot.append(trigger);
  document.body.append(appRoot);
  trigger.focus();
  return { appRoot, trigger };
}

// Vitest runs without globals, so testing-library never registers its own
// cleanup — without this, each test's sheet stays on <body> and the next test
// queries the previous one.
afterEach(() => {
  cleanup();
  document.getElementById('root')?.remove();
  accounts = [];
  localStorage.clear();
});

function dialog() {
  return document.querySelector<HTMLElement>('[role="dialog"][aria-modal="true"]');
}

function account() {
  return document.querySelector<HTMLSelectElement>('select[aria-label="Account"]');
}

/** The word before the account. Its own text node, so this can't pass on a stray
 *  "to" somewhere else in the sheet. */
function preposition() {
  return account()?.closest('label')?.childNodes[0]?.textContent?.trim() ?? null;
}

function destination() {
  return document.querySelector<HTMLSelectElement>('select[aria-label="Destination account"]');
}

function chip(name: string) {
  return [...document.querySelectorAll('button')].find((b) => b.textContent?.trim() === name);
}
/**
 * Whether a category chip reads as chosen. Asserted on the inline background rather than
 * on the presence of a `style` attribute: React leaves the attribute behind as `""` when
 * it removes the styles, so "has no style attribute" is never true after a deselect.
 */
function chipSelected(name: string) {
  return (chip(name)?.getAttribute('style') ?? '').includes('background');
}
function description() {
  return document.querySelector<HTMLInputElement>('input[aria-label="Description"]')!;
}
function kindButton(kind: 'expense' | 'income' | 'transfer') {
  return [...document.querySelectorAll('button')].find(
    (b) => b.textContent?.trim().toLowerCase() === kind,
  );
}

const TWO = [
  { id: 'a1', name: 'Everyday', archived_at: null },
  { id: 'a2', name: 'Savings', archived_at: null },
];

describe('QuickAdd', () => {
  it('renders onto <body>, not into the tree that mounted it', () => {
    render(<QuickAdd open onClose={() => {}} />);

    // Page roots animate a transform, which makes them the containing block for
    // `position: fixed`. A sheet left inside one centres on that page's column
    // instead of the viewport, so it has to be a child of <body>.
    expect(dialog()?.parentElement).toBe(document.body);
  });

  it('makes the page behind unreachable while it is open', () => {
    const { appRoot } = mountAppRoot();
    const { rerender } = render(<QuickAdd open onClose={() => {}} />);

    expect(appRoot.inert).toBe(true);
    expect(dialog()?.contains(document.activeElement)).toBe(true);

    rerender(<QuickAdd open={false} onClose={() => {}} />);
    expect(appRoot.inert).toBe(false);
  });

  it('hands focus back to whatever opened it', () => {
    const { trigger } = mountAppRoot();
    const { rerender } = render(<QuickAdd open onClose={() => {}} />);
    expect(document.activeElement).not.toBe(trigger);

    rerender(<QuickAdd open={false} onClose={() => {}} />);
    expect(document.activeElement).toBe(trigger);
  });

  it('closes on Escape and releases the scroll lock', () => {
    const onClose = vi.fn();
    const { rerender } = render(<QuickAdd open onClose={onClose} />);
    expect(document.body.style.overflow).toBe('hidden');

    fireEvent.keyDown(window, { key: 'Escape' });
    expect(onClose).toHaveBeenCalled();

    rerender(<QuickAdd open={false} onClose={onClose} />);
    expect(document.body.style.overflow).toBe('');
  });

  it('mounts blank each time, so a visit never inherits the last one', () => {
    const { rerender } = render(<QuickAdd open onClose={() => {}} />);
    const amount = () => document.querySelector<HTMLInputElement>('input[aria-label="Amount"]');
    fireEvent.change(amount()!, { target: { value: '12,50' } });
    expect(amount()?.value).toBe('12,50');

    rerender(<QuickAdd open={false} onClose={() => {}} />);
    rerender(<QuickAdd open onClose={() => {}} />);
    expect(amount()?.value).toBe('');
  });

  it('shows nothing about accounts to someone who has none', () => {
    // The whole point of a nullable account_id: an app with no accounts logs exactly
    // the way it always did.
    render(<QuickAdd open onClose={() => {}} />);
    expect(account()).toBeNull();
    expect(document.body.textContent).not.toMatch(/\bfrom\b/);
  });

  it('states the single account rather than offering a choice of one', () => {
    accounts = [{ id: 'a1', name: 'Everyday', archived_at: null }];
    render(<QuickAdd open onClose={() => {}} />);

    expect(account()).toBeNull(); // no control — there is nothing to pick
    expect(document.body.textContent).toContain('Everyday');
  });

  it('opens on the account used last on this device, not just the first', () => {
    accounts = [
      { id: 'a1', name: 'Everyday', archived_at: null },
      { id: 'a2', name: 'Savings', archived_at: null },
    ];
    localStorage.setItem('frankly-last-account:u1', 'a2');

    render(<QuickAdd open onClose={() => {}} />);
    expect(account()?.value).toBe('a2');
  });

  it('ignores a remembered account that is no longer selectable', () => {
    accounts = [{ id: 'a1', name: 'Everyday', archived_at: null }, ...TWO.slice(1)];
    localStorage.setItem('frankly-last-account:u1', 'archived-or-deleted');

    render(<QuickAdd open onClose={() => {}} />);
    // Falls back to the first rather than to a stale id the server would reject.
    expect(account()?.value).toBe('a1');
  });

  it('offers no transfer until there is somewhere to transfer to', () => {
    // With one account the only possible transfer is to itself, which the database
    // refuses — so offering it would be offering something that cannot be done.
    accounts = [{ id: 'a1', name: 'Everyday', archived_at: null }];
    render(<QuickAdd open onClose={() => {}} />);
    expect(kindButton('transfer')).toBeUndefined();

    cleanup();
    accounts = [...TWO];
    render(<QuickAdd open onClose={() => {}} />);
    expect(kindButton('transfer')).toBeDefined();
  });

  it('reads as from one account to another, and never to itself', () => {
    accounts = [...TWO];
    render(<QuickAdd open onClose={() => {}} />);
    fireEvent.click(kindButton('transfer')!);

    expect(preposition()).toBe('from');
    expect(account()?.value).toBe('a1');
    // The source is absent from the destinations, so "to itself" is unofferable.
    expect([...(destination()?.options ?? [])].map((o) => o.value)).toEqual(['a2']);
  });

  it('drops the categories for a transfer, because it is not spending', () => {
    accounts = [...TWO];
    render(<QuickAdd open onClose={() => {}} />);
    expect(document.body.textContent).toContain('Fun');

    fireEvent.click(kindButton('transfer')!);
    expect(document.body.textContent).not.toContain('Fun');
  });

  it('says money leaves an account but lands in one', () => {
    // "from" both ways would be wrong, and this is the wording transfers extend.
    accounts = [...TWO];
    render(<QuickAdd open onClose={() => {}} />);
    expect(preposition()).toBe('from');

    fireEvent.click(kindButton('income')!);
    expect(preposition()).toBe('to');
  });

  it('pre-fills the category this label went in last time', () => {
    // Read out of the ledger, not a rule anyone wrote — see `suggestCategory`.
    accounts = [];
    labels = [{ label: 'coffee', category_id: 'c1', uses: 4 }];
    render(<QuickAdd open onClose={() => {}} />);
    expect(chipSelected('Fun')).toBe(false);

    fireEvent.change(description(), { target: { value: 'Coffee' } });
    expect(chipSelected('Fun')).toBe(true);
    expect(document.body.textContent).toContain('last time');
  });

  it('lets a suggested category be turned off, and stay off', () => {
    // The bug this guards: with only picked/unpicked, clearing the pick falls straight
    // back to the suggestion, so the chip re-lights on every tap and cannot be cleared.
    accounts = [];
    labels = [{ label: 'coffee', category_id: 'c1', uses: 4 }];
    render(<QuickAdd open onClose={() => {}} />);
    fireEvent.change(description(), { target: { value: 'Coffee' } });
    expect(chipSelected('Fun')).toBe(true);

    fireEvent.click(chip('Fun')!);
    expect(chipSelected('Fun')).toBe(false);
    // And the explanation goes with it — nothing is filed under anything now.
    expect(document.body.textContent).not.toContain('last time');
  });

  it('suggests nothing when the label has never been used', () => {
    accounts = [];
    labels = [{ label: 'coffee', category_id: 'c1', uses: 4 }];
    render(<QuickAdd open onClose={() => {}} />);

    fireEvent.change(description(), { target: { value: 'Dentist' } });
    expect(chipSelected('Fun')).toBe(false);
  });
});
