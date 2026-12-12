-- KOPAY GAMES — production post-upgrade verification (READ ONLY)
-- Run after applying migrations 003–006, one at a time, and again at the end.
-- This script does not modify production data or schema.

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
expected_tables(table_name) as (
  values
    ('game_entries'),('game_secrets'),('funny_prompt_bank'),
    ('draw_word_bank'),('bluff_fact_bank'),('quiz_answer_bank'),
    ('adult_funny_prompts'),('adult_what_scenarios')
),
expected_functions(function_name) as (
  values
    ('is_room_host'),('host_set_room_game_options'),('confirm_room_age'),
    ('host_start_match_game'),('host_set_game_phase'),('host_pause_match_game'),
    ('submit_game_entry'),('host_set_game_secret'),('host_prepare_funny_cards'),
    ('host_reveal_game_round'),('host_finish_match_game'),('host_advance_match_game'),
    ('host_prepare_draw_word_options'),('host_auto_select_artist_word'),
    ('host_auto_select_hero_choice'),('get_artist_draw_word_options'),
    ('host_prepare_bluff_fact'),('host_reveal_bluff_story'),
    ('host_prepare_quiz_secret'),('host_show_draw_hint'),
    ('host_pick_funny_prompt'),('host_pick_adult_funny_prompt'),
    ('host_pick_adult_what_scenario'),('get_reaction_schedule')
),
checks as (
  select
    'COLUMN'::text as category,
    e.table_name || '.' || e.column_name as item,
    case when c.column_name is null then 'MISSING' else 'OK' end as status
  from expected_columns e
  left join information_schema.columns c
    on c.table_schema='public'
   and c.table_name=e.table_name
   and c.column_name=e.column_name

  union all

  select
    'TABLE',
    e.table_name,
    case when t.table_name is null then 'MISSING' else 'OK' end
  from expected_tables e
  left join information_schema.tables t
    on t.table_schema='public' and t.table_name=e.table_name

  union all

  select
    'FUNCTION',
    e.function_name,
    case when p.proname is null then 'MISSING' else 'OK' end
  from expected_functions e
  left join (
    select distinct proname
    from pg_proc join pg_namespace n on n.oid=pronamespace
    where n.nspname='public'
  ) p on p.proname=e.function_name
),
data_checks as (
  select 'DATA'::text as category, 'rooms'::text as item,
    (select count(*)::text from public.rooms) as status
  union all
  select 'DATA','players',
    (select count(*)::text from public.players)
  union all
  select 'DATA','matches',
    (select count(*)::text from public.matches)
  union all
  select 'DATA','match_games',
    (select count(*)::text from public.match_games)
  union all
  select 'DATA','match_game_votes',
    (select count(*)::text from public.match_game_votes)
  union all
  select 'DATA','game_submissions (legacy, preserve)',
    (select count(*)::text from public.game_submissions)
  union all
  select 'DATA','game_votes (legacy, preserve)',
    (select count(*)::text from public.game_votes)
  union all
  select 'DATA','backup schema exists',
    case when to_regnamespace('kopay_backup_20261212') is null then 'MISSING' else 'OK' end
  union all
  select 'DATA','backup manifest rows',
    (select count(*)::text from kopay_backup_20261212.snapshot_manifest)
)
select * from checks
union all
select * from data_checks
order by category, item;
