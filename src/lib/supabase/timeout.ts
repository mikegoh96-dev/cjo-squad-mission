// A fetch that gives up after `ms`. Server-side database requests use it so a
// stuck database API (e.g. its connection pool wedged, 2026-12-17) fails fast:
// pages show their error state ("Try again") within seconds instead of hanging
// until the platform's 60 s limit, and scheduler runs end instead of piling up.
// Saves stay safe: an abandoned write is an "unknown outcome", which the
// conflict-safe save flow already handles (it never counts twice).
// Pure and unit tested.

export const DB_REQUEST_TIMEOUT_MS = 10_000;

/**
 * postgrest-js retries a failed GET up to 3 times with backoff, but never an
 * "AbortError". A timeout is reported as one: a stuck API does not recover in
 * seconds, and 4 x 10 s + backoff would bring back the ~50 s hang. Transient
 * 503 / 520 replies are still retried by the library as before.
 */
export function fetchWithTimeout(fetchImpl: typeof fetch, ms: number = DB_REQUEST_TIMEOUT_MS): typeof fetch {
  return async (input, init) => {
    const timeout = AbortSignal.timeout(ms);
    const signal = init?.signal ? AbortSignal.any([init.signal, timeout]) : timeout;
    try {
      return await fetchImpl(input, { ...init, signal });
    } catch (error) {
      if (timeout.aborted && !init?.signal?.aborted) {
        throw new DOMException(`Database request timed out after ${ms} ms`, "AbortError");
      }
      throw error;
    }
  };
}
