import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { DB_REQUEST_TIMEOUT_MS, fetchWithTimeout } from "./timeout.ts";

/** A fetch that never answers on its own: it only ends when its signal aborts. */
const hanging: typeof fetch = (_input, init) =>
  new Promise((_resolve, reject) => {
    // Like a real open socket, keep the process alive (AbortSignal.timeout's timer does not).
    const alive = setTimeout(() => {}, 60_000);
    init?.signal?.addEventListener("abort", () => {
      clearTimeout(alive);
      reject(init.signal?.reason);
    });
  });

describe("database request timeout", () => {
  test("a request that never answers fails after the limit instead of hanging", async () => {
    const started = Date.now();
    await assert.rejects(fetchWithTimeout(hanging, 50)("https://db.example/rest/v1/squads"), (e: unknown) => {
      // Reported as an AbortError so postgrest-js does not retry it (4 x the wait).
      assert.equal((e as Error).name, "AbortError");
      assert.match((e as Error).message, /timed out after 50 ms/);
      return true;
    });
    const took = Date.now() - started;
    assert.ok(took >= 45 && took < 1000, `took ${took} ms`);
  });
  test("a normal answer passes through untouched, with the caller's options", async () => {
    let seen: RequestInit | undefined;
    const ok: typeof fetch = async (_input, init) => {
      seen = init;
      return new Response("[]", { status: 200 });
    };
    const res = await fetchWithTimeout(ok, 50)("https://db.example/rest/v1/squads", { method: "POST", headers: { a: "1" } });
    assert.equal(res.status, 200);
    assert.equal(seen?.method, "POST");
    assert.deepEqual(seen?.headers, { a: "1" });
    assert.ok(seen?.signal instanceof AbortSignal);
  });
  test("the caller's own abort still works", async () => {
    const caller = new AbortController();
    const pending = fetchWithTimeout(hanging, 10_000)("https://db.example/x", { signal: caller.signal });
    caller.abort(new Error("cancelled by caller"));
    await assert.rejects(pending, /cancelled by caller/);
  });
  test("other failures are passed on unchanged (the library may retry those)", async () => {
    const offline: typeof fetch = async () => {
      throw new TypeError("fetch failed");
    };
    await assert.rejects(fetchWithTimeout(offline, 50)("https://db.example/x"), (e: unknown) => {
      assert.ok(e instanceof TypeError);
      return true;
    });
  });
  test("the default limit is 10 s", () => {
    assert.equal(DB_REQUEST_TIMEOUT_MS, 10_000);
  });
});
