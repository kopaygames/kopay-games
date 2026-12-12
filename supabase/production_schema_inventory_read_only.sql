-- KOPAY GAMES production schema inventory (READ ONLY)
-- Safe to run: reads metadata only; does not change tables or data.

-- Columns, types and defaults.
select
  'COLUMN' as object_type,
  c.table_name || '.' || c.column_name as object_name,
  concat_ws(' ', c.data_type,
    case when c.is_nullable='NO' then 'NOT NULL' else 'NULLABLE' end,
    case when c.column_default is not null then 'DEFAULT ' || c.column_default end
  ) as details
from information_schema.columns c
where c.table_schema='public'
  and c.table_name in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- Constraints.
select 'CONSTRAINT',
  conrelid::regclass::text || '.' || conname,
  pg_get_constraintdef(oid)
from pg_constraint
where connamespace='public'::regnamespace
  and conrelid::regclass::text in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- RLS and policies.
select 'RLS', n.nspname || '.' || c.relname,
  'enabled=' || c.relrowsecurity || '; forced=' || c.relforcerowsecurity
from pg_class c join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public'
  and c.relname in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes','game_entries','game_secrets'
  )

union all

select 'POLICY', schemaname || '.' || tablename || '.' || policyname,
  'command=' || cmd || '; roles=' || array_to_string(roles, ',') ||
  '; using=' || coalesce(qual,'') || '; check=' || coalesce(with_check,'')
from pg_policies
where schemaname='public'
  and tablename in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes','game_entries','game_secrets'
  )

union all

-- Triggers.
select 'TRIGGER', c.relname || '.' || t.tgname, pg_get_triggerdef(t.oid)
from pg_trigger t
join pg_class c on c.oid=t.tgrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public' and not t.tgisinternal
  and c.relname in ('rooms','players','matches','match_games','player_game_results')

union all

-- Existing lifecycle functions.
select 'FUNCTION',
  p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
  'returns ' || pg_get_function_result(p.oid) ||
  '; security_definer=' || p.prosecdef || '; language=' || l.lanname
from pg_proc p
join pg_namespace n on n.oid=p.pronamespace
join pg_language l on l.oid=p.prolang
where n.nspname='public'
  and p.proname in (
    'create_room','close_room','heartbeat_room','is_room_member','is_own_player',
    'update_room_settings','start_match_voting','finalize_game_selection',
    'start_match_game_phase','start_match_game','submit_game_entry',
    'host_start_match_game','host_set_game_phase','host_pause_match_game',
    'enforce_room_age_confirmations'
  )

union all

-- Index definitions.
select 'INDEX', schemaname || '.' || tablename || '.' || indexname, indexdef
from pg_indexes
where schemaname='public'
  and tablename in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- Installed extensions.
select 'EXTENSION', extname, extversion from pg_extension

order by object_type, object_name;
