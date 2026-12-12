import { createClient } from '@supabase/supabase-js'

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL
const supabasePublishableKey = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY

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

// Each browser gets a Supabase-managed anonymous account.
// No email or password is required for players.
export async function signInAsGuest() {
  if (!supabase) {
    throw new Error('Supabase is not configured. Check your .env.local file.')
  }

  const { data, error } = await supabase.auth.getSession()
  if (error) throw error
  if (data.session) return data.session

  const result = await supabase.auth.signInAnonymously()
  if (result.error) throw result.error
  return result.data.session
}
