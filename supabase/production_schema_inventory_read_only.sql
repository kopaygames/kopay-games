-- KOPAY GAMES production schema inventory (READ ONLY)
-- Run after production_preflight_read_only.sql.
-- This script only reads PostgreSQL catalog metadata. It does not change data or schema.

-- 1) Actual columns and types in core tables.
select
  'COLUMN'::text as object_type,
  c.table_name || '.' || c.column_name as object_name,
  concat_ws(' ',
    c.data_type,
    case when c.character_maximum_length is not null then '(' || c.character_maximum_length || ')' end,
    case when c.numeric_precision is not null then '(' || c.numeric_precision ||
      case when c.numeric_scale is not null then ',' || c.numeric_scale end || ')' end,
    case when c.is_nullable = 'NO' then 'NOT NULL' else 'NULLABLE' end,
    case when c.column_default is not null then 'DEFAULT ' || c.column_default end
  ) as details
from information_schema.columns c
where c.table_schema = 'public'
  and c.table_name in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- 2) Constraints on those tables (including check and foreign-key definitions).
select
  'CONSTRAINT',
  conrelid::regclass::text || '.' || conname,
  pg_get_constraintdef(oid)
from pg_constraint
where connamespace = 'public'::regnamespace
  and conrelid::regclass::text in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- 3) RLS status and policies.
select
  'RLS',
  n.nspname || '.' || c.relname,
  'enabled=' || c.relrowsecurity || '; forced=' || c.relforcerowsecurity
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname='public'
  and c.relname in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes',
    'game_entries','game_secrets'
  )

union all

select
  'POLICY',
  schemaname || '.' || tablename || '.' || policyname,
  'command=' || cmd || '; roles=' || array_to_string(roles, ',') ||
  '; using=' || coalesce(qual,'') || '; check=' || coalesce(with_check,'')
from pg_policies
where schemaname='public'
  and tablename in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes',
    'game_entries','game_secrets'
  )

union all

-- 4) Triggers on core tables.
select
  'TRIGGER',
  c.relname || '.' || t.tgname,
  pg_get_triggerdef(t.oid)
from pg_trigger t
join pg_class c on c.oid=t.tgrelid
join pg_namespace n on n.oid=c.relnamespace
where n.nspname='public'
  and not t.tgisinternal
  and c.relname in ('rooms','players','matches','match_games','player_game_results')

union all

-- 5) Existing functions that overlap with old/new room and game lifecycle.
select
  'FUNCTION',
  p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
  'returns ' || pg_get_function_result(p.oid) ||
  '; security_definer=' || p.prosecdef ||
  '; language=' || l.lanname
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

-- 6) Whether the usual Supabase migration history exists.
select
  'MIGRATION_HISTORY',
  'supabase_migrations.schema_migrations',
  case when to_regclass('supabase_migrations.schema_migrations') is null
    then 'NOT FOUND'
    else 'FOUND'
  end


union all

-- 7) Indexes on the existing core tables (including uniqueness and predicates).
select
  'INDEX',
  schemaname || '.' || tablename || '.' || indexname,
  indexdef
from pg_indexes
where schemaname='public'
  and tablename in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )

union all

-- 8) Table and sequence grants for client roles.
select
  'TABLE GRANT',
  table_schema || '.' || table_name || ' -> ' || grantee,
  'privileges=' || string_agg(privilege_type, ',' order by privilege_type)
from information_schema.role_table_grants
where table_schema='public'
  and table_name in (
    'rooms','players','matches','match_games','player_game_results',
    'game_submissions','game_votes','match_game_votes'
  )
group by table_schema, table_name, grantee

union all

select
  'SEQUENCE GRANT',
  sequence_schema || '.' || sequence_name || ' -> ' || grantee,
  'privileges=' || string_agg(privilege_type, ',' order by privilege_type)
from information_schema.role_usage_grants
where object_type='SEQUENCE'
  and sequence_schema='public'
group by sequence_schema, sequence_name, grantee

union all

-- 9) User-defined enum/domain types referenced by public tables.
select
  'TYPE',
  n.nspname || '.' || t.typname,
  case
    when t.typtype='e' then 'ENUM: ' || (
      select string_agg(e.enumlabel, ', ' order by e.enumsortorder)
      from pg_enum e where e.enumtypid=t.oid
    )
    when t.typtype='d' then 'DOMAIN over ' || format_type(t.typbasetype, t.typtypmod)
    else 'type=' || t.typtype
  end
from pg_type t
join pg_namespace n on n.oid=t.typnamespace
where n.nspname='public'
  and t.typtype in ('e','d')

union all

-- 10) Views/materialized views in public that may depend on core tables.
select
  'VIEW',
  schemaname || '.' || viewname,
  definition
from pg_views
where schemaname='public'

union all

select
  'MATERIALIZED VIEW',
  schemaname || '.' || matviewname,
  definition
from pg_matviews
where schemaname='public'

union all

-- 11) Installed extensions and versions.
select
  'EXTENSION',
  extname,
  extversion
from pg_extension

order by object_type, object_name;
