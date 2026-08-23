import { useEffect, useState } from 'react';
/**
 * Registering the service worker, and knowing when the connection is gone.
 *
 * Kept out of `main.tsx` so the entry file stays a list of what wraps what.
 */

/**
 * Register the worker after load.
 *
 * After `load` on purpose: registration competes with the first render for the same
 * connection, and the point of the worker is that the *next* visit is fast, not this one.
 * Doing it eagerly makes the cold start it exists to fix slightly worse.
 *
 * Skipped entirely in development, where a cached shell means an edit that does not
 * appear and half an hour spent looking for a bug in the wrong file.
 */
export function registerServiceWorker(): void {
  if (!('serviceWorker' in navigator)) return;
  if (import.meta.env.DEV) return;
  window.addEventListener('load', () => {
    void navigator.serviceWorker.register('/sw.js').catch(() => {
      // A failed registration is not worth surfacing: everything still works, it is
      // just no faster than it was before.
    });
  });
}

/**
 * Drop the worker and its caches.
 *
 * The escape hatch for a shell that has cached something broken. Without it the only fix
 * on a phone is clearing site data through Safari's settings, which nobody finds.
 */
export async function unregisterServiceWorker(): Promise<void> {
  if (!('serviceWorker' in navigator)) return;
  const registrations = await navigator.serviceWorker.getRegistrations();
  await Promise.all(registrations.map((r) => r.unregister()));
  if ('caches' in window) {
    const keys = await caches.keys();
    await Promise.all(keys.map((k) => caches.delete(k)));
  }
}

/**
 * Whether the browser thinks it has a connection.
 *
 * `navigator.onLine` is famously weak evidence — it means "attached to a network", not
 * "the internet answers". That is fine for what it is used for here: an honest hint
 * *above* the numbers, never a substitute for asking. A false negative shows a banner
 * over data that is really there, which is mild; a false positive shows nothing and the
 * app fails the way it always did. Neither invents a figure.
 */
export function useOnline(): boolean {
  const [online, setOnline] = useState(() =>
    typeof navigator === 'undefined' ? true : navigator.onLine,
  );
  useEffect(() => {
    const up = () => setOnline(true);
    const down = () => setOnline(false);
    window.addEventListener('online', up);
    window.addEventListener('offline', down);
    return () => {
      window.removeEventListener('online', up);
      window.removeEventListener('offline', down);
    };
  }, []);
  return online;
}
