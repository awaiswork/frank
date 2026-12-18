// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mutate = vi.fn();
vi.mock('../api/hooks', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../api/hooks')>()),
  useCreateAccount: () => ({ mutate, isPending: false, isError: false }),
}));

const { AddAccount } = await import('./Wealth');

afterEach(cleanup);
beforeEach(() => mutate.mockReset());

function fill(balance: string) {
  render(<AddAccount onDone={() => {}} />);
  fireEvent.change(screen.getByPlaceholderText('Everyday'), { target: { value: 'Card' } });
  fireEvent.change(screen.getByPlaceholderText('0'), { target: { value: balance } });
  return screen.getByRole('button', { name: 'Add account' });
}

const sent = () => mutate.mock.calls[0][0].opening_balance_cents;

describe('adding an account', () => {
  it('keeps a negative opening balance negative', () => {
    // The bug: the form stripped the minus and never put it back, so every overdraft
    // and credit card opened as money in the bank.
    fireEvent.click(fill('-250'));
    expect(sent()).toBe(-25000);
  });

  it('takes the minus formatMoney itself writes', () => {
    fireEvent.click(fill('\u221212,50'));
    expect(sent()).toBe(-1250);
  });

  it('opens a blank balance at zero', () => {
    fireEvent.click(fill(''));
    expect(sent()).toBe(0);
  });

  it('refuses an unreadable balance instead of opening the account at zero', () => {
    const button = fill('25O');
    expect(button).toHaveProperty('disabled', true);
    expect(screen.getByText(/isn't an amount/)).toBeTruthy();
    fireEvent.click(button);
    expect(mutate).not.toHaveBeenCalled();
  });
});
