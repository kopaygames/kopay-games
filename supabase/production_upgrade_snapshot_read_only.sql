-- KOPAY GAMES — one-result-set production upgrade snapshot
-- READ ONLY. Run in the production Supabase SQL Editor.
-- Returns one row per section so the complete output is easier to copy.

with
functions as (
  select jsonb_agg(jsonb_build_object(
    'signature', p.oid::regprocedure::text,
    'owner', pg_get_userbyid(p.proowner),
    'security_definer', p.prosecdef,
    'settings', p.proconfig,
    'definition', pg_get_functiondef(p.oid)
  ) order by p.proname, p.oid::regprocedure::text) as data
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in (
      'heartbeat_room','close_room','is_room_member','is_own_player',
      'create_room','join_room','leave_room','set_player_ready',
      'start_match_voting','submit_game_votes','finalize_game_selection',
      'update_room_settings','start_match_game_phase','get_room_snapshot'
    )
),
grants as (
  select jsonb_agg(jsonb_build_object(
    'function', p.oid::regprocedure::text,
    'grantee', coalesce(r.rolname, 'PUBLIC'),
    'privilege', a.privilege_type,
    'grantable', a.is_grantable
  ) order by p.proname, p.oid::regprocedure::text, coalesce(r.rolname, 'PUBLIC')) as data
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
  left join pg_roles r on r.oid = a.grantee
  where n.nspname = 'public'
    and p.proname in (
      'heartbeat_room','close_room','is_room_member','is_own_player',
      'create_room','join_room','leave_room','set_player_ready',
      'start_match_voting','submit_game_votes','finalize_game_selection',
      'update_room_settings','start_match_game_phase','get_room_snapshot'
    )
    and a.privilege_type = 'EXECUTE'
),
triggers as (
  select jsonb_agg(jsonb_build_object(
    'table', event_object_table,
    'trigger', trigger_name,
    'timing', action_timing,
    'event', event_manipulation,
    'action', action_statement
  ) order by event_object_table, trigger_name, event_manipulation) as data
  from information_schema.triggers
  where trigger_schema = 'public'
    and event_object_table in (
      'rooms','players','matches','match_games',
      'player_game_results','match_game_votes','game_submissions','game_votes'
    )
),
live_state as (
  select jsonb_build_object(
    'rooms', (select jsonb_agg(jsonb_build_object('status', status, 'count', n) order by status)
              from (select status, count(*) n from public.rooms group by status) s),
    'matches', (select jsonb_agg(jsonb_build_object('status', status, 'count', n) order by status)
                from (select status, count(*) n from public.matches group by status) s),
    'match_games', (select jsonb_agg(jsonb_build_object(
                      'match_game_id', mg.id, 'match_id', mg.match_id,
                      'game_key', mg.game_key, 'position', mg.position,
                      'status', mg.status, 'phase_key', mg.phase_key
                    ) order by mg.match_id, mg.position) from public.match_games mg),
    'legacy_match_game_votes', (select count(*) from public.match_game_votes),
    'players', (select count(*) from public.players),
    'rooms_total', (select count(*) from public.rooms),
    'matches_total', (select count(*) from public.matches)
  ) as data
),
history as (
  select jsonb_build_object(
    'supabase_migrations_schema_migrations',
      to_regclass('supabase_migrations.schema_migrations')::text,
    'public_schema_migrations',
      to_regclass('public.schema_migrations')::text
  ) as data
)
select 'FUNCTION_DEFINITIONS' as section, coalesce(functions.data, '[]'::jsonb) as details from functions
union all
select 'FUNCTION_EXECUTE_GRANTS', coalesce(grants.data, '[]'::jsonb) from grants
union all
select 'TRIGGERS', coalesce(triggers.data, '[]'::jsonb) from triggers
union all
select 'LIVE_ROOM_AND_MATCH_STATE', live_state.data from live_state
union all
select 'MIGRATION_HISTORY_TABLES', history.data from history
order by section;
