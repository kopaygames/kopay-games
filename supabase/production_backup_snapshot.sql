-- KOPAY GAMES — one-time production data snapshot
-- RUN ONLY in the production Supabase SQL Editor immediately before the upgrade.
-- This creates a separate schema in the SAME database. It is a recovery copy
-- for table data, NOT an independent database backup and NOT a DDL/permissions backup.
-- Do not run twice. A second run intentionally stops rather than overwriting a snapshot.

do $$
begin
  if exists (
    select 1 from pg_namespace where nspname = 'kopay_backup_20261212'
  ) then
    raise exception 'Backup schema kopay_backup_20261212 already exists. Do not overwrite it.';
  end if;
end
$$;

create schema kopay_backup_20261212;

create table kopay_backup_20261212.rooms as
  table public.rooms;
create table kopay_backup_20261212.players as
  table public.players;
create table kopay_backup_20261212.matches as
  table public.matches;
create table kopay_backup_20261212.match_games as
  table public.match_games;
create table kopay_backup_20261212.player_game_results as
  table public.player_game_results;
create table kopay_backup_20261212.match_game_votes as
  table public.match_game_votes;
create table kopay_backup_20261212.game_submissions as
  table public.game_submissions;
create table kopay_backup_20261212.game_votes as
  table public.game_votes;

-- Record row counts and a completion marker for a simple verification query.
create table kopay_backup_20261212.snapshot_manifest as
select
  now() as captured_at,
  current_database() as database_name,
  'KOPAY GAMES pre-upgrade data snapshot'::text as purpose,
  (select count(*) from kopay_backup_20261212.rooms) as rooms,
  (select count(*) from kopay_backup_20261212.players) as players,
  (select count(*) from kopay_backup_20261212.matches) as matches,
  (select count(*) from kopay_backup_20261212.match_games) as match_games,
  (select count(*) from kopay_backup_20261212.player_game_results) as player_game_results,
  (select count(*) from kopay_backup_20261212.match_game_votes) as match_game_votes,
  (select count(*) from kopay_backup_20261212.game_submissions) as game_submissions,
  (select count(*) from kopay_backup_20261212.game_votes) as game_votes;

-- Verify the snapshot manifest and all row counts.
select * from kopay_backup_20261212.snapshot_manifest;
