-- KOPAY GAMES production preflight (READ ONLY)
-- Run this in Supabase SQL Editor BEFORE applying any migration.
-- It does not create, alter, update, or delete anything.

with expected_columns(table_name, column_name) as (
  values
    ('rooms','host_nickname'),
    ('rooms','host_last_seen_at'),
    ('rooms','host_age_confirmed'),
    ('matches','settings'),
    ('matches','settings_snapshot'),
    ('players','age_confirmed'),
    ('match_games','settings'),
    ('match_games','phase_key'),
    ('match_games','phase_started_at'),
    ('match_games','phase_duration_seconds'),
    ('match_games','phase_paused_at'),
    ('match_games','paused_remaining_seconds'),
    ('match_games','public_state'),
    ('player_game_results','match_points')
),
column_checks as (
  select
    'COLUMN'::text as object_type,
    e.table_name || '.' || e.column_name as object_name,
    case when c.column_name is null then 'MISSING' else 'EXISTS' end as status
  from expected_columns e
  left join information_schema.columns c
    on c.table_schema='public'
   and c.table_name=e.table_name
   and c.column_name=e.column_name
),
expected_tables(table_name) as (
  values
    ('game_entries'),
    ('game_secrets'),
    ('funny_prompt_bank'),
    ('draw_word_bank'),
    ('bluff_fact_bank'),
    ('quiz_answer_bank'),
    ('adult_funny_prompts'),
    ('adult_what_scenarios')
),
table_checks as (
  select
    'TABLE'::text as object_type,
    e.table_name as object_name,
    case when t.table_name is null then 'MISSING' else 'EXISTS' end as status
  from expected_tables e
  left join information_schema.tables t
    on t.table_schema='public' and t.table_name=e.table_name
),
expected_functions(function_name) as (
  values
    ('is_room_host'),
    ('host_set_room_game_options'),
    ('confirm_room_age'),
    ('host_start_match_game'),
    ('host_set_game_phase'),
    ('host_pause_match_game'),
    ('submit_game_entry'),
    ('host_set_game_secret'),
    ('host_prepare_funny_cards'),
    ('host_reveal_game_round'),
    ('host_finish_match_game'),
    ('host_advance_match_game'),
    ('host_prepare_draw_word_options'),
    ('host_auto_select_artist_word'),
    ('host_auto_select_hero_choice'),
    ('get_artist_draw_word_options'),
    ('host_prepare_bluff_fact'),
    ('host_reveal_bluff_story'),
    ('host_prepare_quiz_secret'),
    ('host_show_draw_hint'),
    ('host_pick_funny_prompt'),
    ('host_pick_adult_funny_prompt'),
    ('host_pick_adult_what_scenario'),
    ('get_reaction_schedule')
),
function_checks as (
  select
    'FUNCTION'::text as object_type,
    e.function_name as object_name,
    case when p.proname is null then 'MISSING' else 'EXISTS' end as status
  from expected_functions e
  left join (
    select distinct proname from pg_proc
    join pg_namespace n on n.oid=pronamespace
    where n.nspname='public'
  ) p on p.proname=e.function_name
),
risk_checks as (
  select
    'DATA CHECK'::text as object_type,
    'HOST rows inside players'::text as object_name,
    case
      when count(*)=0 then 'OK: 0 rows'
      else 'REVIEW: ' || count(*)::text || ' rows would be affected by HOST cleanup'
    end as status
  from public.players p
  join public.rooms r on r.id=p.room_id
  where p.user_id=r.host_user_id
  union all
  select
    'MIGRATION HISTORY',
    'supabase_migrations.schema_migrations',
    case when to_regclass('supabase_migrations.schema_migrations') is null
      then 'NOT FOUND: migration history is not available'
      else 'EXISTS'
    end
)
select * from column_checks
union all select * from table_checks
union all select * from function_checks
union all select * from risk_checks
order by object_type, object_name;
