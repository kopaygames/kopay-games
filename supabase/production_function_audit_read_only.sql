-- KOPAY GAMES — read-only production function compatibility audit
-- Run in the PRODUCTION Supabase SQL Editor. This script makes no changes.
-- Send the complete result before any production migration is prepared/applied.

-- 1) Existing function definitions that the new migration chain replaces or relies on.
select
  p.oid::regprocedure::text as function_signature,
  pg_get_userbyid(p.proowner) as function_owner,
  p.prosecdef as security_definer,
  p.proconfig as function_settings,
  pg_get_functiondef(p.oid) as function_definition
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'heartbeat_room',
    'close_room',
    'is_room_member',
    'is_own_player',
    'create_room',
    'join_room',
    'leave_room',
    'set_player_ready',
    'start_match_voting',
    'submit_game_votes',
    'finalize_game_selection',
    'update_room_settings',
    'start_match_game_phase',
    'get_room_snapshot'
  )
order by p.proname, p.oid::regprocedure::text;

-- 2) Explicit function EXECUTE grants for those routines.
select
  p.oid::regprocedure::text as function_signature,
  coalesce(grantee.rolname, 'PUBLIC') as grantee,
  privilege.privilege_type,
  privilege.is_grantable
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) privilege
left join pg_roles grantee on grantee.oid = privilege.grantee
where n.nspname = 'public'
  and p.proname in (
    'heartbeat_room',
    'close_room',
    'is_room_member',
    'is_own_player',
    'create_room',
    'join_room',
    'leave_room',
    'set_player_ready',
    'start_match_voting',
    'submit_game_votes',
    'finalize_game_selection',
    'update_room_settings',
    'start_match_game_phase',
    'get_room_snapshot'
  )
  and privilege.privilege_type = 'EXECUTE'
order by p.proname, function_signature, grantee;

-- 3) Triggers on core production tables (to identify side effects).
select
  event_object_table as table_name,
  trigger_name,
  action_timing,
  event_manipulation,
  action_statement
from information_schema.triggers
where trigger_schema = 'public'
  and event_object_table in (
    'rooms','players','matches','match_games',
    'player_game_results','match_game_votes','game_submissions','game_votes'
  )
order by event_object_table, trigger_name, event_manipulation;

-- 4) Confirm migration tracking table presence without assuming it exists.
select
  to_regclass('supabase_migrations.schema_migrations') as supabase_migration_history_table,
  to_regclass('public.schema_migrations') as public_migration_history_table;
