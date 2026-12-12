import { createClient } from '@supabase/supabase-js'

// Publishable keys are designed for browser apps. Database access is protected by RLS.
const DEFAULT_SUPABASE_URL = 'https://jkuyaufvmwlxsdjnbubd.supabase.co'
const DEFAULT_SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_AecYcE5XxVIUU_YZzihDZA_unuJl0JP'

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL || DEFAULT_SUPABASE_URL
const supabasePublishableKey =
  import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY || DEFAULT_SUPABASE_PUBLISHABLE_KEY

export const isSupabaseConfigured = Boolean(
  supabaseUrl && supabasePublishableKey
)

export const supabase = isSupabaseConfigured
  ? createClient(supabaseUrl, supabasePublishableKey, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true
      }
    })
  : null

// Each browser gets its own Supabase-managed anonymous account.
export async function signInAsGuest() {
  if (!supabase) {
    throw new Error('Supabase ещё не настроен. Проверь URL и Publishable key.')
  }

  const { data, error } = await supabase.auth.getSession()
  if (error) throw error
  if (data.session) return data.session

  const result = await supabase.auth.signInAnonymously()
  if (result.error) throw result.error
  return result.data.session
}
