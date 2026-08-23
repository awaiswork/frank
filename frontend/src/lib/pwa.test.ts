// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * The service worker is a plain script, not a module, so it is read and evaluated here
 * against a stubbed global rather than imported. That is worth the awkwardness: its
 * routing decides what does and does not get cached, and the rule it enforces — never
 * cache the API — is the one that keeps a stale balance off the screen.
 */
// Imported as text through Vite rather than read with `node:fs`: the app's tsconfig has
// no Node types, and this keeps the test in the same module world as everything else.
import swSource from '../../public/sw.js?raw';

interface FakeRequest {
  url: string;
  method: string;
  mode?: string;
  destination?: string;
}

/** Load `sw.js` and hand back the handlers it registered. */
function loadWorker(origin = 'https://askfrankly.app') {
  const listeners: Record<string, (event: unknown) => void> = {};
  const scope = {
    addEventListener: (name: string, fn: (event: unknown) => void) => {
      listeners[name] = fn;
    },
    location: { origin },
    skipWaiting: () => Promise.resolve(),
    clients: { claim: () => Promise.resolve() },
  };
  // The stubs return real promises: `respondWith` is called synchronously, but the
  // handlers chain off `caches.match` and `fetch` first, so a bare `vi.fn()` throws
  // before the assertion can be reached.
  const cache = { put: () => Promise.resolve(), addAll: () => Promise.resolve() };
  const caches = {
    open: () => Promise.resolve(cache),
    match: () => Promise.resolve(undefined),
    keys: () => Promise.resolve([]),
    delete: () => Promise.resolve(true),
  };
  const run = new Function('self', 'caches', 'fetch', 'Response', 'URL', swSource);
  run(scope, caches, () => Promise.resolve(new Response('')), globalThis.Response, globalThis.URL);
  return listeners;
}

/** Whether the worker took over the request, i.e. whether it may serve it from cache. */
function handled(request: FakeRequest, origin?: string): boolean {
  const listeners = loadWorker(origin);
  let responded = false;
  listeners.fetch({
    request,
    respondWith: () => {
      responded = true;
    },
  });
  return responded;
}

const asset = (url: string, destination: string): FakeRequest => ({
  url,
  method: 'GET',
  mode: 'no-cors',
  destination,
});

describe('the service worker never caches money', () => {
  it('leaves API reads to the network, whatever the connection', () => {
    // A cached balance is a confidently wrong number, which is the failure this whole
    // codebase is built to avoid. Offline it would be as stale as the last signal and
    // still look like fact.
    for (const path of ['/insights/summary', '/transactions', '/accounts', '/me']) {
      expect(
        handled({ url: `https://api.askfrankly.app${path}`, method: 'GET', destination: '' }),
      ).toBe(false);
    }
  });

  it('leaves every write alone, whatever its origin', () => {
    for (const method of ['POST', 'PATCH', 'DELETE', 'PUT']) {
      expect(handled({ url: 'https://api.askfrankly.app/transactions', method })).toBe(false);
      expect(handled({ url: 'https://askfrankly.app/transactions', method })).toBe(false);
    }
  });

  it('does not depend on the API hostname to decide that', () => {
    // `VITE_API_URL` differs between production and a preview deploy, so a hardcoded
    // host here would be right in one environment and silently wrong in the other —
    // caching live financial data on previews, the one place it must not happen.
    expect(
      handled({ url: 'https://frankly-api-8d2s.onrender.com/insights/summary', method: 'GET' }),
    ).toBe(false);
    expect(handled({ url: 'https://something-else.example/accounts', method: 'GET' })).toBe(false);
  });

  it('does cache the shell, which carries no claims about anybody', () => {
    expect(handled(asset('https://askfrankly.app/assets/index-abc123.js', 'script'))).toBe(true);
    expect(handled(asset('https://askfrankly.app/assets/index-abc123.css', 'style'))).toBe(true);
    expect(handled(asset('https://askfrankly.app/icon-192.png', 'image'))).toBe(true);
  });

  it('handles a navigation, so the app opens before the network answers', () => {
    expect(
      handled({
        url: 'https://askfrankly.app/',
        method: 'GET',
        mode: 'navigate',
        destination: 'document',
      }),
    ).toBe(true);
  });
});

describe('useOnline', () => {
  beforeEach(() => {
    vi.resetModules();
  });
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it('registers nothing in development, where a cached shell hides your edits', async () => {
    // The failure this avoids is half an hour spent looking for a bug in the wrong file
    // because the browser is serving the previous build.
    const register = vi.fn();
    vi.stubGlobal('navigator', { serviceWorker: { register } });
    const { registerServiceWorker } = await import('./pwa');
    registerServiceWorker();
    window.dispatchEvent(new Event('load'));
    expect(register).not.toHaveBeenCalled();
  });
});
