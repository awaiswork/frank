/**
 * Whether this account has agreed, on this device, to Ask Frankly sending its question
 * and a summary of its finances to Anthropic.
 *
 * App Store guideline 5.1.2(i) asks for explicit permission before personal data goes to
 * a third-party AI, and the privacy policy promises it, so nothing is sent until this is
 * true. Kept like `onboarding`: per user, so a second account on the same browser is
 * asked for itself, and in localStorage, because consent given on one device is
 * reasonably asked for again on another.
 */

const PREFIX = 'frankly-ai-consent';

const key = (userId: string) => `${PREFIX}:${userId}`;

export function hasAiConsent(userId: string): boolean {
  try {
    return localStorage.getItem(key(userId)) !== null;
  } catch {
    // Unreadable storage asks again. Assuming consent is the one wrong answer here.
    return false;
  }
}

export function giveAiConsent(userId: string): void {
  try {
    localStorage.setItem(key(userId), '1');
  } catch {
    /* the question is asked again next time, which is harmless */
  }
}
