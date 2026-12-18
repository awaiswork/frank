// @vitest-environment jsdom
import { afterEach, describe, expect, it } from 'vitest';
import { giveAiConsent, hasAiConsent } from './aiConsent';

afterEach(() => localStorage.clear());

describe('AI consent', () => {
  it('starts withheld and is remembered once given', () => {
    expect(hasAiConsent('user-a')).toBe(false);
    giveAiConsent('user-a');
    expect(hasAiConsent('user-a')).toBe(true);
  });

  it('is per account: one person agreeing never covers another', () => {
    giveAiConsent('user-a');
    expect(hasAiConsent('user-b')).toBe(false);
  });

  it('treats unreadable storage as not given', () => {
    const original = Object.getOwnPropertyDescriptor(Storage.prototype, 'getItem');
    Storage.prototype.getItem = () => {
      throw new Error('denied');
    };
    try {
      expect(hasAiConsent('user-a')).toBe(false);
      expect(() => giveAiConsent('user-a')).not.toThrow();
    } finally {
      if (original) Object.defineProperty(Storage.prototype, 'getItem', original);
    }
  });
});
