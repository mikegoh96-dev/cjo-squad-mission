import "server-only";
import { createClient as createSupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { getSupabaseEnv } from "./env";
import { fetchWithTimeout } from "./timeout";

/**
 * Supabase client for server code (Server Components, Server Actions).
 * Uses the publishable key with no user session: it can only do what the
 * anon role may do (public reads + the token-gated update function).
 * Every request gives up after 10 s (`fetchWithTimeout`), so a stuck
 * database API shows the error state instead of an endless loading screen.
 */
export function createClient() {
  const { url, publishableKey } = getSupabaseEnv();
  return createSupabaseClient<Database>(url, publishableKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { fetch: fetchWithTimeout(fetch) },
  });
}
