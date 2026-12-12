-- KOPAY GAMES — CLEAN STAGING INSTALL ONLY
-- Apply only to the newly created empty project kopay-games-staging.
-- NEVER run this combined file against production.
-- This is the ordered contents of migrations 001 through 006.
-- Run the whole script once in the staging project's Supabase SQL Editor.
-- If any statement errors, stop and send the error; do not rerun blindly.

-- ==================== 202612120001_initial_schema.sql ====================

-- KOPAY GAMES v0.1 — initial multiplayer schema
-- Apply this migration in Supabase SQL Editor.
-- Client writes are intentionally routed through SECURITY DEFINER RPCs.

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------------
-- Core tables
-- ---------------------------------------------------------------------------

create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[0-9]{6}$'),
  host_user_id uuid not null references auth.users(id) on delete restrict,
  status text not null default 'lobby'
    check (status in ('lobby', 'in_match', 'finished', 'closed')),
  max_players smallint not null default 4 check (max_players between 2 and 4),
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '12 hours')
);

create table if not exists public.players (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  nickname text not null check (char_length(btrim(nickname)) between 1 and 20),
  avatar_id text not null default 'spark' check (char_length(avatar_id) between 1 and 32),
  is_host boolean not null default false,
  is_ready boolean not null default false,
  is_connected boolean not null default true,
  total_score integer not null default 0 check (total_score >= 0),
  joined_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  unique (room_id, user_id)
);

create index if not exists players_room_id_idx on public.players(room_id);
create index if not exists players_user_id_idx on public.players(user_id);

create table if not exists public.matches (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  status text not null default 'voting'
    check (status in ('voting', 'in_progress', 'finished', 'abandoned')),
  selected_game_keys text[] not null default '{}',
  current_game_position smallint not null default 1
    check (current_game_position between 1 and 5),
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz
);

create index if not exists matches_room_id_idx on public.matches(room_id);

create table if not exists public.match_game_votes (
  id uuid primary key default gen_random_uuid(),
  match_id uuid not null references public.matches(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  game_key text not null check (game_key in (
    'funny-answers',
    'draw-guess',
    'bluff-master',
    'quiz-chaos',
    'what-would-you-do',
    'reaction-battle'
  )),
  created_at timestamptz not null default now(),
  unique (match_id, player_id, game_key)
);

create index if not exists match_game_votes_match_id_idx
  on public.match_game_votes(match_id);

create table if not exists public.match_games (
  id uuid primary key default gen_random_uuid(),
  match_id uuid not null references public.matches(id) on delete cascade,
  game_key text not null check (game_key in (
    'funny-answers',
    'draw-guess',
    'bluff-master',
    'quiz-chaos',
    'what-would-you-do',
    'reaction-battle'
  )),
  position smallint not null check (position between 1 and 5),
  status text not null default 'waiting'
    check (status in ('waiting', 'active', 'revealing', 'finished')),
  public_state jsonb not null default '{}'::jsonb,
  started_at timestamptz,
  finished_at timestamptz,
  unique (match_id, game_key),
  unique (match_id, position)
);

create index if not exists match_games_match_id_idx
  on public.match_games(match_id);

create table if not exists public.game_submissions (
  id uuid primary key default gen_random_uuid(),
  match_game_id uuid not null references public.match_games(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  payload jsonb not null default '{}'::jsonb,
  is_revealed boolean not null default false,
  submitted_at timestamptz not null default now(),
  unique (match_game_id, player_id)
);

create index if not exists game_submissions_match_game_id_idx
  on public.game_submissions(match_game_id);

create table if not exists public.game_votes (
  id uuid primary key default gen_random_uuid(),
  match_game_id uuid not null references public.match_games(id) on delete cascade,
  voter_player_id uuid not null references public.players(id) on delete cascade,
  target_submission_id uuid references public.game_submissions(id) on delete cascade,
  target_player_id uuid references public.players(id) on delete cascade,
  choice text,
  created_at timestamptz not null default now()
);

create index if not exists game_votes_match_game_id_idx
  on public.game_votes(match_game_id);

create table if not exists public.player_game_results (
  id uuid primary key default gen_random_uuid(),
  match_game_id uuid not null references public.match_games(id) on delete cascade,
  player_id uuid not null references public.players(id) on delete cascade,
  points integer not null default 0 check (points >= 0),
  result_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (match_game_id, player_id)
);

create index if not exists player_game_results_match_game_id_idx
  on public.player_game_results(match_game_id);

-- ---------------------------------------------------------------------------
-- Updated-at trigger
-- ---------------------------------------------------------------------------

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists rooms_set_updated_at on public.rooms;
create trigger rooms_set_updated_at
before update on public.rooms
for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- RLS helper functions. SECURITY DEFINER avoids recursive players policies.
-- ---------------------------------------------------------------------------

create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1
    from public.players p
    where p.room_id = p_room_id
      and p.user_id = auth.uid()
  );
$$;

create or replace function public.is_own_player(p_player_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1
    from public.players p
    where p.id = p_player_id
      and p.user_id = auth.uid()
  );
$$;

-- ---------------------------------------------------------------------------
-- RLS policies
-- ---------------------------------------------------------------------------

alter table public.rooms enable row level security;
alter table public.players enable row level security;
alter table public.matches enable row level security;
alter table public.match_game_votes enable row level security;
alter table public.match_games enable row level security;
alter table public.game_submissions enable row level security;
alter table public.game_votes enable row level security;
alter table public.player_game_results enable row level security;

drop policy if exists "room members can read their room" on public.rooms;
create policy "room members can read their room"
on public.rooms for select to authenticated
using (public.is_room_member(id));

drop policy if exists "room members can read players" on public.players;
create policy "room members can read players"
on public.players for select to authenticated
using (public.is_room_member(room_id));

drop policy if exists "room members can read matches" on public.matches;
create policy "room members can read matches"
on public.matches for select to authenticated
using (public.is_room_member(room_id));

drop policy if exists "players can read their own game picks" on public.match_game_votes;
create policy "players can read their own game picks"
on public.match_game_votes for select to authenticated
using (public.is_own_player(player_id));

drop policy if exists "room members can read match games" on public.match_games;
create policy "room members can read match games"
on public.match_games for select to authenticated
using (
  exists (
    select 1 from public.matches m
    where m.id = match_id and public.is_room_member(m.room_id)
  )
);

drop policy if exists "players can read revealed or own submissions" on public.game_submissions;
create policy "players can read revealed or own submissions"
on public.game_submissions for select to authenticated
using (
  public.is_own_player(player_id)
  or (
    is_revealed
    and exists (
      select 1
      from public.match_games mg
      join public.matches m on m.id = mg.match_id
      where mg.id = match_game_id
        and public.is_room_member(m.room_id)
    )
  )
);

drop policy if exists "players can read their own game votes" on public.game_votes;
create policy "players can read their own game votes"
on public.game_votes for select to authenticated
using (public.is_own_player(voter_player_id));

drop policy if exists "room members can read round results" on public.player_game_results;
create policy "room members can read round results"
on public.player_game_results for select to authenticated
using (
  exists (
    select 1
    from public.match_games mg
    join public.matches m on m.id = mg.match_id
    where mg.id = match_game_id
      and public.is_room_member(m.room_id)
  )
);

-- No direct client writes. Mutations go through the checked RPC functions below.
revoke all on public.rooms, public.players, public.matches,
  public.match_game_votes, public.match_games, public.game_submissions,
  public.game_votes, public.player_game_results
from anon, authenticated;

grant select on public.rooms, public.players, public.matches,
  public.match_game_votes, public.match_games, public.game_submissions,
  public.game_votes, public.player_game_results
to authenticated;

-- ---------------------------------------------------------------------------
-- Lobby RPCs
-- Anonymous Sign-Ins must be enabled in Supabase Authentication settings.
-- ---------------------------------------------------------------------------

create or replace function public.create_room(
  p_nickname text,
  p_avatar_id text default 'spark',
  p_max_players integer default 4
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
  v_player_id uuid;
  v_code text;
  v_attempt integer := 0;
begin
  if v_user_id is null then
    raise exception 'Sign in as a guest before creating a room';
  end if;

  if char_length(btrim(coalesce(p_nickname, ''))) not between 1 and 20 then
    raise exception 'Nickname must contain 1 to 20 characters';
  end if;

  if p_max_players not between 2 and 4 then
    raise exception 'Room size must be between 2 and 4 players';
  end if;

  loop
    v_code := lpad(floor(random() * 1000000)::integer::text, 6, '0');
    exit when not exists (select 1 from public.rooms r where r.code = v_code);
    v_attempt := v_attempt + 1;
    if v_attempt > 30 then
      raise exception 'Could not allocate a room code. Please retry.';
    end if;
  end loop;

  insert into public.rooms (code, host_user_id, max_players)
  values (v_code, v_user_id, p_max_players)
  returning id into v_room_id;

  insert into public.players (room_id, user_id, nickname, avatar_id, is_host)
  values (v_room_id, v_user_id, btrim(p_nickname), coalesce(nullif(btrim(p_avatar_id), ''), 'spark'), true)
  returning id into v_player_id;

  return jsonb_build_object(
    'room_id', v_room_id,
    'room_code', v_code,
    'player_id', v_player_id,
    'is_host', true
  );
end;
$$;

create or replace function public.join_room(
  p_code text,
  p_nickname text,
  p_avatar_id text default 'spark'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_player_id uuid;
  v_existing boolean;
  v_count integer;
begin
  if v_user_id is null then
    raise exception 'Sign in as a guest before joining a room';
  end if;

  if char_length(btrim(coalesce(p_nickname, ''))) not between 1 and 20 then
    raise exception 'Nickname must contain 1 to 20 characters';
  end if;

  select * into v_room
  from public.rooms
  where code = upper(btrim(coalesce(p_code, '')))
    and status = 'lobby'
    and expires_at > now()
  for update;

  if not found then
    raise exception 'Room not found or no longer accepting players';
  end if;

  select id into v_player_id
  from public.players
  where room_id = v_room.id and user_id = v_user_id;

  v_existing := found;

  if not v_existing then
    select count(*) into v_count
    from public.players
    where room_id = v_room.id;

    if v_count >= v_room.max_players then
      raise exception 'Room is full';
    end if;

    insert into public.players (room_id, user_id, nickname, avatar_id)
    values (v_room.id, v_user_id, btrim(p_nickname), coalesce(nullif(btrim(p_avatar_id), ''), 'spark'))
    returning id into v_player_id;
  else
    update public.players
    set nickname = btrim(p_nickname),
        avatar_id = coalesce(nullif(btrim(p_avatar_id), ''), 'spark'),
        is_connected = true,
        last_seen_at = now()
    where id = v_player_id;
  end if;

  return jsonb_build_object(
    'room_id', v_room.id,
    'room_code', v_room.code,
    'player_id', v_player_id,
    'is_host', exists (
      select 1 from public.players p
      where p.id = v_player_id and p.is_host
    )
  );
end;
$$;

create or replace function public.set_player_ready(
  p_room_id uuid,
  p_is_ready boolean
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.players p
  set is_ready = p_is_ready,
      last_seen_at = now(),
      is_connected = true
  where p.room_id = p_room_id
    and p.user_id = auth.uid()
    and exists (
      select 1 from public.rooms r
      where r.id = p_room_id and r.status = 'lobby'
    );

  if not found then
    raise exception 'Player not found in an open lobby';
  end if;
end;
$$;

create or replace function public.heartbeat_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.players
  set is_connected = true, last_seen_at = now()
  where room_id = p_room_id and user_id = auth.uid();

  if not found then
    raise exception 'Player not found in this room';
  end if;
end;
$$;

create or replace function public.leave_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.players
  set is_connected = false, is_ready = false, last_seen_at = now()
  where room_id = p_room_id and user_id = auth.uid();

  if not found then
    raise exception 'Player not found in this room';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Match creation and one-time game voting
-- ---------------------------------------------------------------------------

create or replace function public.start_match_voting(p_room_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_match_id uuid;
  v_player_count integer;
  v_ready_count integer;
begin
  if not exists (
    select 1 from public.players
    where room_id = p_room_id and user_id = auth.uid() and is_host
  ) then
    raise exception 'Only the host can start the match';
  end if;

  if not exists (
    select 1 from public.rooms
    where id = p_room_id and status = 'lobby'
  ) then
    raise exception 'Room is not in the lobby';
  end if;

  select count(*), count(*) filter (where is_ready)
  into v_player_count, v_ready_count
  from public.players
  where room_id = p_room_id and is_connected;

  if v_player_count < 2 then
    raise exception 'At least two connected players are required';
  end if;

  if v_ready_count <> v_player_count then
    raise exception 'All connected players must be ready';
  end if;

  insert into public.matches (room_id, status)
  values (p_room_id, 'voting')
  returning id into v_match_id;

  update public.rooms set status = 'in_match' where id = p_room_id;
  return v_match_id;
end;
$$;

create or replace function public.submit_game_votes(
  p_match_id uuid,
  p_game_keys text[]
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_player_id uuid;
  v_room_id uuid;
begin
  if p_game_keys is null or cardinality(p_game_keys) < 1 or cardinality(p_game_keys) > 5 then
    raise exception 'Choose between 1 and 5 games';
  end if;

  if cardinality(p_game_keys) <> (
    select count(distinct x) from unnest(p_game_keys) as t(x)
  ) then
    raise exception 'Duplicate game choices are not allowed';
  end if;

  if exists (
    select 1 from unnest(p_game_keys) as t(x)
    where x not in (
      'funny-answers', 'draw-guess', 'bluff-master',
      'quiz-chaos', 'what-would-you-do', 'reaction-battle'
    )
  ) then
    raise exception 'Unknown game key';
  end if;

  select p.id, p.room_id into v_player_id, v_room_id
  from public.players p
  join public.matches m on m.room_id = p.room_id
  where m.id = p_match_id
    and m.status = 'voting'
    and p.user_id = auth.uid();

  if v_player_id is null then
    raise exception 'Player is not part of this active vote';
  end if;

  delete from public.match_game_votes
  where match_id = p_match_id and player_id = v_player_id;

  insert into public.match_game_votes (match_id, player_id, game_key)
  select p_match_id, v_player_id, x
  from unnest(p_game_keys) as t(x);
end;
$$;

create or replace function public.finalize_game_selection(p_match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_player_count integer;
  v_voter_count integer;
  v_selected text[];
begin
  select room_id into v_room_id
  from public.matches
  where id = p_match_id and status = 'voting'
  for update;

  if not found then
    raise exception 'Match is not accepting votes';
  end if;

  if not exists (
    select 1 from public.players
    where room_id = v_room_id and user_id = auth.uid() and is_host
  ) then
    raise exception 'Only the host can finalize game selection';
  end if;

  select count(*) into v_player_count
  from public.players where room_id = v_room_id and is_connected;

  select count(distinct v.player_id) into v_voter_count
  from public.match_game_votes v
  join public.players p on p.id = v.player_id
  where v.match_id = p_match_id and p.is_connected;

  if v_voter_count < v_player_count then
    raise exception 'Wait until every connected player has voted';
  end if;

  with game_counts as (
    select g.game_key, count(v.game_key)::integer as vote_count
    from unnest(array[
      'funny-answers', 'draw-guess', 'bluff-master',
      'quiz-chaos', 'what-would-you-do', 'reaction-battle'
    ]::text[]) as g(game_key)
    left join public.match_game_votes v
      on v.match_id = p_match_id and v.game_key = g.game_key
    group by g.game_key
  ),
  randomized as (
    select game_key, vote_count, random() as tie_break
    from game_counts
  ),
  picked as (
    select game_key, vote_count, tie_break
    from randomized
    order by vote_count desc, tie_break
    limit 5
  )
  select array_agg(game_key order by random())
  into v_selected
  from picked;

  update public.matches
  set selected_game_keys = v_selected,
      status = 'in_progress',
      started_at = now()
  where id = p_match_id;

  insert into public.match_games (match_id, game_key, position)
  select p_match_id, g.game_key, g.ordinality::smallint
  from unnest(v_selected) with ordinality as g(game_key, ordinality);

  return jsonb_build_object('match_id', p_match_id, 'selected_game_keys', to_jsonb(v_selected));
end;
$$;

-- ---------------------------------------------------------------------------
-- Function permissions
-- ---------------------------------------------------------------------------

revoke all on function public.is_room_member(uuid) from public, anon;
revoke all on function public.is_own_player(uuid) from public, anon;
grant execute on function public.is_room_member(uuid) to authenticated;
grant execute on function public.is_own_player(uuid) to authenticated;

revoke all on function public.create_room(text, text, integer) from public, anon;
revoke all on function public.join_room(text, text, text) from public, anon;
revoke all on function public.set_player_ready(uuid, boolean) from public, anon;
revoke all on function public.heartbeat_room(uuid) from public, anon;
revoke all on function public.leave_room(uuid) from public, anon;
revoke all on function public.start_match_voting(uuid) from public, anon;
revoke all on function public.submit_game_votes(uuid, text[]) from public, anon;
revoke all on function public.finalize_game_selection(uuid) from public, anon;

grant execute on function public.create_room(text, text, integer) to authenticated;
grant execute on function public.join_room(text, text, text) to authenticated;
grant execute on function public.set_player_ready(uuid, boolean) to authenticated;
grant execute on function public.heartbeat_room(uuid) to authenticated;
grant execute on function public.leave_room(uuid) to authenticated;
grant execute on function public.start_match_voting(uuid) to authenticated;
grant execute on function public.submit_game_votes(uuid, text[]) to authenticated;
grant execute on function public.finalize_game_selection(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Supabase Realtime publication
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['rooms', 'players', 'matches', 'match_games', 'player_game_results'] loop
    if not exists (
      select 1
      from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end;
$$;


-- ==================== 202612120002_room_lifecycle.sql ====================

-- KOPAY GAMES v0.1 — room lifecycle helpers
-- Apply after 202612120001_initial_schema.sql.

create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.players
    where room_id = p_room_id
      and user_id = auth.uid()
      and is_host
  ) then
    raise exception 'Only the host can close this room';
  end if;

  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and status <> 'closed';

  if not found then
    raise exception 'Room is already closed or does not exist';
  end if;
end;
$$;

revoke all on function public.close_room(uuid) from public, anon;
grant execute on function public.close_room(uuid) to authenticated;

-- Add the voting table to Realtime publication for future vote-status UI.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'match_game_votes'
  ) then
    alter publication supabase_realtime add table public.match_game_votes;
  end if;
end;
$$;


-- ==================== 202612120003_host_and_game_timing.sql ====================

-- KOPAY GAMES v0.2 — separate host role and configurable game timing.
-- Apply after 202612120001_initial_schema.sql and 202612120002_room_lifecycle.sql.

-- ---------------------------------------------------------------------------
-- Room host metadata and persisted game timing defaults
-- ---------------------------------------------------------------------------

alter table public.rooms
  add column if not exists host_nickname text not null default 'HOST';

alter table public.rooms
  add column if not exists host_last_seen_at timestamptz not null default now();

alter table public.matches
  add column if not exists settings jsonb not null default '{}'::jsonb;

alter table public.match_games
  add column if not exists settings jsonb not null default '{}'::jsonb;

alter table public.match_games
  add column if not exists phase_key text;

alter table public.match_games
  add column if not exists phase_started_at timestamptz;

alter table public.match_games
  add column if not exists phase_duration_seconds integer
  check (phase_duration_seconds is null or phase_duration_seconds between 3 and 300);

alter table public.rooms
  alter column settings set default '{
    "game_durations": {
      "funny-answers": {"answer_seconds": 60, "vote_seconds": 20},
      "draw-guess": {"draw_seconds": 60, "guess_seconds": 45},
      "bluff-master": {"answer_seconds": 45, "vote_seconds": 20},
      "quiz-chaos": {"question_seconds": 15, "question_count": 10},
      "what-would-you-do": {"choice_seconds": 20, "prediction_seconds": 20},
      "reaction-battle": {"rounds": 5}
    }
  }'::jsonb;

update public.rooms
set settings = '{
  "game_durations": {
    "funny-answers": {"answer_seconds": 60, "vote_seconds": 20},
    "draw-guess": {"draw_seconds": 60, "guess_seconds": 45},
    "bluff-master": {"answer_seconds": 45, "vote_seconds": 20},
    "quiz-chaos": {"question_seconds": 15, "question_count": 10},
    "what-would-you-do": {"choice_seconds": 20, "prediction_seconds": 20},
    "reaction-battle": {"rounds": 5}
  }
}'::jsonb
where settings = '{}'::jsonb;

-- Convert existing rooms from the old "host is a player row" model.
update public.rooms r
set host_nickname = p.nickname,
    host_last_seen_at = greatest(r.host_last_seen_at, p.last_seen_at)
from public.players p
where p.room_id = r.id
  and p.user_id = r.host_user_id
  and p.is_host = true;

delete from public.players p
using public.rooms r
where p.room_id = r.id
  and p.user_id = r.host_user_id
  and p.is_host = true;

-- ---------------------------------------------------------------------------
-- Room membership now includes the host identity without creating a player.
-- ---------------------------------------------------------------------------

create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select
    exists (
      select 1
      from public.players p
      where p.room_id = p_room_id
        and p.user_id = auth.uid()
    )
    or exists (
      select 1
      from public.rooms r
      where r.id = p_room_id
        and r.host_user_id = auth.uid()
    );
$$;

revoke all on function public.is_room_member(uuid) from public, anon;
grant execute on function public.is_room_member(uuid) to authenticated;

-- The host may inspect the vote tally, but players can only inspect their own
-- vote rows. The host cannot submit votes because no host player row exists.
drop policy if exists "players can read their own game picks" on public.match_game_votes;
drop policy if exists "players and host can read game picks" on public.match_game_votes;
create policy "players and host can read game picks"
on public.match_game_votes for select to authenticated
using (
  public.is_own_player(player_id)
  or exists (
    select 1
    from public.matches m
    join public.rooms r on r.id = m.room_id
    where m.id = match_id
      and r.host_user_id = auth.uid()
  )
);

-- ---------------------------------------------------------------------------
-- Creating a room creates a host identity, not a player.
-- Keep the old function signature so existing client releases remain compatible.
-- ---------------------------------------------------------------------------

create or replace function public.create_room(
  p_nickname text,
  p_avatar_id text default 'spark',
  p_max_players integer default 4
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
  v_code text;
  v_attempt integer := 0;
begin
  if v_user_id is null then
    raise exception 'Sign in as a guest before creating a room';
  end if;

  if char_length(btrim(coalesce(p_nickname, ''))) not between 1 and 20 then
    raise exception 'Host name must contain 1 to 20 characters';
  end if;

  if p_max_players not between 2 and 4 then
    raise exception 'Room size must be between 2 and 4 players';
  end if;

  loop
    v_code := lpad(floor(random() * 1000000)::integer::text, 6, '0');
    exit when not exists (select 1 from public.rooms r where r.code = v_code);
    v_attempt := v_attempt + 1;
    if v_attempt > 30 then
      raise exception 'Could not allocate a room code. Please retry.';
    end if;
  end loop;

  insert into public.rooms (
    code, host_user_id, host_nickname, host_last_seen_at, max_players
  )
  values (
    v_code, v_user_id, btrim(p_nickname), now(), p_max_players
  )
  returning id into v_room_id;

  return jsonb_build_object(
    'room_id', v_room_id,
    'room_code', v_code,
    'player_id', null,
    'is_host', true,
    'role', 'host'
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Host settings update. Only this allow-listed settings shape can be stored.
-- Durations are bounded and validated server-side.
-- ---------------------------------------------------------------------------

create or replace function public.update_room_settings(
  p_room_id uuid,
  p_settings jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_games jsonb := p_settings -> 'game_durations';
  v_game_count integer;
  v_key text;
  v_field text;
  v_value text;
  v_allowed integer[];
  v_fields jsonb;
  v_result jsonb;
begin
  if not exists (
    select 1
    from public.rooms
    where id = p_room_id
      and host_user_id = auth.uid()
      and status = 'lobby'
  ) then
    raise exception 'Only the host can edit settings before the match';
  end if;

  if v_games is null or jsonb_typeof(v_games) <> 'object' then
    raise exception 'Invalid game timing settings';
  end if;

  select count(*) into v_game_count
  from jsonb_object_keys(v_games);

  if v_game_count <> 6
     or not (v_games ?& array[
       'funny-answers', 'draw-guess', 'bluff-master',
       'quiz-chaos', 'what-would-you-do', 'reaction-battle'
     ]) then
    raise exception 'Timing settings must include all six games';
  end if;

  -- Each game has a fixed set of phase settings and safe duration choices.
  for v_key, v_fields in
    select key, value from jsonb_each(v_games)
  loop
    if v_key not in (
      'funny-answers', 'draw-guess', 'bluff-master',
      'quiz-chaos', 'what-would-you-do', 'reaction-battle'
    ) then
      raise exception 'Unknown game setting: %', v_key;
    end if;

    if jsonb_typeof(v_fields) <> 'object' then
      raise exception 'Invalid timing options for game %', v_key;
    end if;

    for v_field, v_value in
      select key, value #>> '{}' from jsonb_each(v_fields)
    loop
      if v_value !~ '^[0-9]+$' then
        raise exception 'Timing values must be whole numbers';
      end if;

      if v_key = 'funny-answers' and v_field = 'answer_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key = 'funny-answers' and v_field = 'vote_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key = 'draw-guess' and v_field = 'draw_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key = 'draw-guess' and v_field = 'guess_seconds' then
        v_allowed := array[15,30,45,60];
      elsif v_key = 'bluff-master' and v_field = 'answer_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key = 'bluff-master' and v_field = 'vote_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key = 'quiz-chaos' and v_field = 'question_seconds' then
        v_allowed := array[10,15,20,30];
      elsif v_key = 'quiz-chaos' and v_field = 'question_count' then
        v_allowed := array[5,10,15];
      elsif v_key = 'what-would-you-do' and v_field = 'choice_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key = 'what-would-you-do' and v_field = 'prediction_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key = 'reaction-battle' and v_field = 'rounds' then
        v_allowed := array[3,5,7];
      else
        raise exception 'Unknown timing option % for game %', v_field, v_key;
      end if;

      if not (v_value::integer = any(v_allowed)) then
        raise exception 'Unsupported value % for %.%', v_value, v_key, v_field;
      end if;
    end loop;
  end loop;

  -- Store only the validated timing object, not arbitrary client-supplied keys.
  v_result := jsonb_build_object('game_durations', v_games);

  update public.rooms
  set settings = v_result
  where id = p_room_id;

  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Match creation now snapshots the room timing settings.
-- ---------------------------------------------------------------------------

create or replace function public.start_match_voting(p_room_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_match_id uuid;
  v_player_count integer;
  v_ready_count integer;
  v_settings jsonb;
  v_max_players integer;
begin
  select settings, max_players
  into v_settings, v_max_players
  from public.rooms
  where id = p_room_id
    and host_user_id = auth.uid()
    and status = 'lobby'
  for update;

  if not found then
    raise exception 'Only the host can start a room in the lobby';
  end if;

  select count(*), count(*) filter (where is_ready)
  into v_player_count, v_ready_count
  from public.players
  where room_id = p_room_id
    and is_connected;

  if v_player_count < 2 then
    raise exception 'At least two connected players are required';
  end if;

  if v_player_count > v_max_players then
    raise exception 'The room has more players than its configured capacity';
  end if;

  if v_ready_count <> v_player_count then
    raise exception 'All connected players must be ready';
  end if;

  insert into public.matches (room_id, status, settings)
  values (p_room_id, 'voting', v_settings)
  returning id into v_match_id;

  update public.rooms set status = 'in_match' where id = p_room_id;
  return v_match_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Selection can only be finalized by the separate host identity.
-- ---------------------------------------------------------------------------

create or replace function public.finalize_game_selection(p_match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_player_count integer;
  v_voter_count integer;
  v_selected text[];
  v_settings jsonb;
begin
  select m.room_id, m.settings
  into v_room_id, v_settings
  from public.matches m
  join public.rooms r on r.id = m.room_id
  where m.id = p_match_id
    and m.status = 'voting'
    and r.host_user_id = auth.uid()
  for update of m;

  if not found then
    raise exception 'Only the host can finalize an active vote';
  end if;

  select count(*) into v_player_count
  from public.players
  where room_id = v_room_id and is_connected;

  select count(distinct v.player_id) into v_voter_count
  from public.match_game_votes v
  join public.players p on p.id = v.player_id
  where v.match_id = p_match_id and p.is_connected;

  if v_voter_count < v_player_count then
    raise exception 'Wait until every connected player has voted';
  end if;

  with game_counts as (
    select g.game_key, count(v.game_key)::integer as vote_count
    from unnest(array[
      'funny-answers', 'draw-guess', 'bluff-master',
      'quiz-chaos', 'what-would-you-do', 'reaction-battle'
    ]::text[]) as g(game_key)
    left join public.match_game_votes v
      on v.match_id = p_match_id and v.game_key = g.game_key
    group by g.game_key
  ),
  randomized as (
    select game_key, vote_count, random() as tie_break
    from game_counts
  ),
  picked as (
    select game_key, vote_count, tie_break
    from randomized
    order by vote_count desc, tie_break
    limit 5
  )
  select array_agg(game_key order by random())
  into v_selected
  from picked;

  update public.matches
  set selected_game_keys = v_selected,
      status = 'in_progress',
      started_at = now()
  where id = p_match_id;

  insert into public.match_games (match_id, game_key, position, settings)
  select
    p_match_id,
    g.game_key,
    g.ordinality::smallint,
    coalesce(v_settings #> array['game_durations', g.game_key], '{}'::jsonb)
  from unnest(v_selected) with ordinality as g(game_key, ordinality);

  return jsonb_build_object(
    'match_id', p_match_id,
    'selected_game_keys', to_jsonb(v_selected),
    'settings', v_settings
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Host-only synchronized phase clock.
-- The client displays remaining time from phase_started_at + duration.
-- ---------------------------------------------------------------------------

create or replace function public.start_match_game_phase(
  p_match_game_id uuid,
  p_phase_key text,
  p_duration_seconds integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_game_key text;
  v_room_id uuid;
  v_settings jsonb;
  v_expected integer;
  v_now timestamptz := clock_timestamp();
begin
  select mg.game_key, m.room_id, mg.settings
  into v_game_key, v_room_id, v_settings
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  join public.rooms r on r.id = m.room_id
  where mg.id = p_match_game_id
    and m.status = 'in_progress'
    and r.host_user_id = auth.uid()
  for update of mg;

  if not found then
    raise exception 'Only the host can start a phase in this match';
  end if;

  if v_game_key = 'funny-answers' and p_phase_key = 'answer' then
    v_expected := (v_settings ->> 'answer_seconds')::integer;
  elsif v_game_key in ('funny-answers','bluff-master') and p_phase_key = 'vote' then
    v_expected := (v_settings ->> 'vote_seconds')::integer;
  elsif v_game_key = 'draw-guess' and p_phase_key = 'draw' then
    v_expected := (v_settings ->> 'draw_seconds')::integer;
  elsif v_game_key = 'draw-guess' and p_phase_key = 'guess' then
    v_expected := (v_settings ->> 'guess_seconds')::integer;
  elsif v_game_key = 'bluff-master' and p_phase_key = 'answer' then
    v_expected := (v_settings ->> 'answer_seconds')::integer;
  elsif v_game_key = 'quiz-chaos' and p_phase_key = 'question' then
    v_expected := (v_settings ->> 'question_seconds')::integer;
  elsif v_game_key = 'what-would-you-do' and p_phase_key = 'choice' then
    v_expected := (v_settings ->> 'choice_seconds')::integer;
  elsif v_game_key = 'what-would-you-do' and p_phase_key = 'prediction' then
    v_expected := (v_settings ->> 'prediction_seconds')::integer;
  else
    raise exception 'Unsupported phase % for game %', p_phase_key, v_game_key;
  end if;

  if p_duration_seconds is distinct from v_expected then
    raise exception 'Phase duration does not match the saved host settings';
  end if;

  update public.match_games
  set phase_key = p_phase_key,
      phase_started_at = v_now,
      phase_duration_seconds = p_duration_seconds,
      status = 'active',
      started_at = coalesce(started_at, v_now)
  where id = p_match_game_id;

  return jsonb_build_object(
    'match_game_id', p_match_game_id,
    'phase_key', p_phase_key,
    'phase_started_at', v_now,
    'phase_duration_seconds', p_duration_seconds
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Heartbeats recognise either the host or a player.
-- ---------------------------------------------------------------------------

create or replace function public.heartbeat_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_updated boolean := false;
begin
  update public.rooms
  set host_last_seen_at = now()
  where id = p_room_id and host_user_id = auth.uid();

  v_updated := found;

  update public.players
  set is_connected = true, last_seen_at = now()
  where room_id = p_room_id and user_id = auth.uid();

  if found then
    v_updated := true;
  end if;

  if not v_updated then
    raise exception 'You are not connected to this room';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Closing a room belongs to its host, not a player entry.
-- ---------------------------------------------------------------------------

create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and host_user_id = auth.uid()
    and status <> 'closed';

  if not found then
    raise exception 'Only the host can close this room or it is already closed';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC permissions
-- ---------------------------------------------------------------------------

revoke all on function public.create_room(text, text, integer) from public, anon;
revoke all on function public.start_match_voting(uuid) from public, anon;
revoke all on function public.finalize_game_selection(uuid) from public, anon;
revoke all on function public.update_room_settings(uuid, jsonb) from public, anon;
revoke all on function public.start_match_game_phase(uuid, text, integer) from public, anon;
revoke all on function public.heartbeat_room(uuid) from public, anon;
revoke all on function public.close_room(uuid) from public, anon;

grant execute on function public.create_room(text, text, integer) to authenticated;
grant execute on function public.start_match_voting(uuid) to authenticated;
grant execute on function public.finalize_game_selection(uuid) to authenticated;
grant execute on function public.update_room_settings(uuid, jsonb) to authenticated;
grant execute on function public.start_match_game_phase(uuid, text, integer) to authenticated;
grant execute on function public.heartbeat_room(uuid) to authenticated;
grant execute on function public.close_room(uuid) to authenticated;


-- ==================== 202612120004_host_screen_and_game_settings.sql ====================

-- KOPAY GAMES v0.2 — HOST is a spectator/controller, not a player.
-- Apply after 202612120003_host_and_game_timing.sql.

-- ---------------------------------------------------------------------------
-- Room settings and synchronized phase timer columns
-- ---------------------------------------------------------------------------

alter table public.rooms
  add column if not exists host_last_seen_at timestamptz not null default now();

alter table public.matches
  add column if not exists settings_snapshot jsonb not null default '{}'::jsonb;

alter table public.match_games
  add column if not exists settings jsonb not null default '{}'::jsonb,
  add column if not exists phase_key text,
  add column if not exists phase_started_at timestamptz,
  add column if not exists phase_duration_seconds integer
    check (phase_duration_seconds is null or phase_duration_seconds between 3 and 300);

-- Remove only explicitly marked legacy HOST player rows.
-- Never delete a regular guest row merely because its user also owns the room.
-- Existing guest players and the room code are preserved.
delete from public.players p
using public.rooms r
where p.room_id = r.id
  and p.user_id = r.host_user_id
  and p.is_host = true;

-- ---------------------------------------------------------------------------
-- HOST is considered a room member for RLS reads, but never appears in players.
-- ---------------------------------------------------------------------------

create or replace function public.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1
    from public.rooms r
    where r.id = p_room_id
      and r.host_user_id = auth.uid()
  )
  or exists (
    select 1
    from public.players p
    where p.room_id = p_room_id
      and p.user_id = auth.uid()
  );
$$;

-- HOST may see all submissions/votes for the public game screen.
drop policy if exists "players can read their own game votes" on public.game_votes;
drop policy if exists "players and host can read game votes" on public.game_votes;
create policy "players and host can read game votes"
on public.game_votes for select to authenticated
using (
  public.is_own_player(voter_player_id)
  or exists (
    select 1
    from public.match_games mg
    join public.matches m on m.id = mg.match_id
    join public.rooms r on r.id = m.room_id
    where mg.id = match_game_id
      and r.host_user_id = auth.uid()
  )
);

drop policy if exists "players can read revealed or own submissions" on public.game_submissions;
drop policy if exists "players and host can read submissions" on public.game_submissions;
create policy "players and host can read submissions"
on public.game_submissions for select to authenticated
using (
  public.is_own_player(player_id)
  or (
    is_revealed
    and exists (
      select 1
      from public.match_games mg
      join public.matches m on m.id = mg.match_id
      where mg.id = match_game_id
        and public.is_room_member(m.room_id)
    )
  )
  or exists (
    select 1
    from public.match_games mg
    join public.matches m on m.id = mg.match_id
    join public.rooms r on r.id = m.room_id
    where mg.id = match_game_id
      and r.host_user_id = auth.uid()
  )
);

drop policy if exists "players and host can read game picks" on public.match_game_votes;
create policy "players and host can read game picks"
on public.match_game_votes for select to authenticated
using (
  public.is_own_player(player_id)
  or exists (
    select 1
    from public.matches m
    join public.rooms r on r.id = m.room_id
    where m.id = match_id
      and r.host_user_id = auth.uid()
  )
);

-- ---------------------------------------------------------------------------
-- Default game settings
-- ---------------------------------------------------------------------------

create or replace function public.default_game_settings()
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'game_durations', jsonb_build_object(
      'funny-answers', jsonb_build_object(
        'answer_seconds', 60, 'vote_seconds', 20
      ),
      'draw-guess', jsonb_build_object(
        'draw_seconds', 60, 'guess_seconds', 45
      ),
      'bluff-master', jsonb_build_object(
        'answer_seconds', 45, 'vote_seconds', 20
      ),
      'quiz-chaos', jsonb_build_object(
        'question_seconds', 15, 'question_count', 10
      ),
      'what-would-you-do', jsonb_build_object(
        'choice_seconds', 20, 'prediction_seconds', 20
      ),
      'reaction-battle', jsonb_build_object(
        'rounds', 5
      )
    )
  );
$$;

-- Existing rooms get the new defaults while preserving any unrelated settings.
update public.rooms
set settings = public.default_game_settings() || coalesce(settings, '{}'::jsonb)
where settings is null or settings = '{}'::jsonb;

-- ---------------------------------------------------------------------------
-- Creating a room creates HOST identity only; it does not create a player row.
-- ---------------------------------------------------------------------------

create or replace function public.create_room(
  p_nickname text,
  p_avatar_id text default 'spark',
  p_max_players integer default 4
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_room_id uuid;
  v_code text;
  v_attempt integer := 0;
begin
  if v_user_id is null then
    raise exception 'Sign in as a guest before creating a room';
  end if;

  if char_length(btrim(coalesce(p_nickname, ''))) not between 1 and 20 then
    raise exception 'HOST nickname must contain 1 to 20 characters';
  end if;

  if p_max_players not between 2 and 4 then
    raise exception 'Room size must be between 2 and 4 players';
  end if;

  loop
    v_code := lpad(floor(random() * 1000000)::integer::text, 6, '0');
    exit when not exists (select 1 from public.rooms r where r.code = v_code);
    v_attempt := v_attempt + 1;
    if v_attempt > 30 then
      raise exception 'Could not allocate a room code. Please retry.';
    end if;
  end loop;

  insert into public.rooms (
    code, host_user_id, max_players, settings, host_last_seen_at
  )
  values (
    v_code, v_user_id, p_max_players, public.default_game_settings(), now()
  )
  returning id into v_room_id;

  return jsonb_build_object(
    'room_id', v_room_id,
    'room_code', v_code,
    'player_id', null,
    'is_host', true
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Host-authorized room lifecycle functions
-- ---------------------------------------------------------------------------

create or replace function public.touch_host_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.rooms
  set host_last_seen_at = now()
  where id = p_room_id and host_user_id = auth.uid();

  if not found then
    raise exception 'HOST session not found for this room';
  end if;
end;
$$;

create or replace function public.update_room_settings(
  p_room_id uuid,
  p_settings jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_games jsonb := p_settings -> 'game_durations';
  v_game_count integer;
  v_key text;
  v_field text;
  v_value text;
  v_allowed integer[];
  v_fields jsonb;
  v_result jsonb;
begin
  select coalesce(settings,'{}'::jsonb) into v_result
  from public.rooms
  where id = p_room_id
    and host_user_id = auth.uid()
    and status = 'lobby'
  for update;

  if not found then
    raise exception 'Only HOST can edit settings before the match';
  end if;

  if v_games is null or jsonb_typeof(v_games) <> 'object' then
    raise exception 'Invalid game timing settings';
  end if;

  select count(*) into v_game_count from jsonb_object_keys(v_games);
  if v_game_count <> 6 or not (v_games ?& array[
    'funny-answers','draw-guess','bluff-master',
    'quiz-chaos','what-would-you-do','reaction-battle'
  ]) then
    raise exception 'Timing settings must include all six games';
  end if;

  for v_key,v_fields in select key,value from jsonb_each(v_games)
  loop
    if v_key not in (
      'funny-answers','draw-guess','bluff-master',
      'quiz-chaos','what-would-you-do','reaction-battle'
    ) or jsonb_typeof(v_fields) <> 'object' then
      raise exception 'Invalid timing options for game %',v_key;
    end if;

    for v_field,v_value in select key,value #>> '{}' from jsonb_each(v_fields)
    loop
      if v_value !~ '^[0-9]+$' then
        raise exception 'Timing values must be whole numbers';
      end if;

      if v_key='funny-answers' and v_field='answer_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key='funny-answers' and v_field='vote_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key='draw-guess' and v_field='draw_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key='draw-guess' and v_field='guess_seconds' then
        v_allowed := array[15,30,45,60];
      elsif v_key='bluff-master' and v_field='answer_seconds' then
        v_allowed := array[30,45,60,90];
      elsif v_key='bluff-master' and v_field='vote_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key='quiz-chaos' and v_field='question_seconds' then
        v_allowed := array[10,15,20,30];
      elsif v_key='quiz-chaos' and v_field='question_count' then
        v_allowed := array[5,10,15];
      elsif v_key='what-would-you-do' and v_field='choice_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key='what-would-you-do' and v_field='prediction_seconds' then
        v_allowed := array[15,20,30];
      elsif v_key='reaction-battle' and v_field='rounds' then
        v_allowed := array[3,5,7];
      else
        raise exception 'Unknown timing option % for game %',v_field,v_key;
      end if;

      if not (v_value::integer = any(v_allowed)) then
        raise exception 'Unsupported value % for %.%',v_value,v_key,v_field;
      end if;
    end loop;
  end loop;

  v_result := v_result || jsonb_build_object('game_durations',v_games);
  update public.rooms set settings=v_result where id=p_room_id;
  return v_result;
end;
$$;

create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and host_user_id = auth.uid()
    and status <> 'closed';

  if not found then
    raise exception 'Only HOST can close this room, or it is already closed';
  end if;
end;
$$;

create or replace function public.start_match_voting(p_room_id uuid)
returns uuid
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_match_id uuid;
  v_player_count integer;
  v_ready_count integer;
  v_settings jsonb;
begin
  select settings into v_settings
  from public.rooms
  where id = p_room_id
    and host_user_id = auth.uid()
    and status = 'lobby'
  for update;

  if not found then
    raise exception 'Only HOST can start a match from the lobby';
  end if;

  select count(*), count(*) filter (where is_ready)
  into v_player_count, v_ready_count
  from public.players
  where room_id = p_room_id
    and is_connected;

  if v_player_count < 2 then
    raise exception 'At least two connected players are required';
  end if;

  if v_ready_count <> v_player_count then
    raise exception 'All connected players must be ready';
  end if;

  insert into public.matches (room_id, status, settings_snapshot)
  values (p_room_id, 'voting', coalesce(v_settings, public.default_game_settings()))
  returning id into v_match_id;

  update public.rooms set status = 'in_match' where id = p_room_id;
  return v_match_id;
end;
$$;

create or replace function public.finalize_game_selection(p_match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_player_count integer;
  v_voter_count integer;
  v_selected text[];
  v_settings jsonb;
begin
  select m.room_id, m.settings_snapshot
  into v_room_id, v_settings
  from public.matches m
  join public.rooms r on r.id = m.room_id
  where m.id = p_match_id
    and m.status = 'voting'
    and r.host_user_id = auth.uid()
  for update of m;

  if not found then
    raise exception 'Only HOST can finalize an active game vote';
  end if;

  select count(*) into v_player_count
  from public.players
  where room_id = v_room_id and is_connected;

  select count(distinct v.player_id) into v_voter_count
  from public.match_game_votes v
  join public.players p on p.id = v.player_id
  where v.match_id = p_match_id and p.is_connected;

  if v_voter_count < v_player_count then
    raise exception 'Wait until every connected player has voted';
  end if;

  with game_counts as (
    select g.game_key, count(v.game_key)::integer as vote_count
    from unnest(array[
      'funny-answers', 'draw-guess', 'bluff-master',
      'quiz-chaos', 'what-would-you-do', 'reaction-battle'
    ]::text[]) as g(game_key)
    left join public.match_game_votes v
      on v.match_id = p_match_id and v.game_key = g.game_key
    group by g.game_key
  ),
  randomized as (
    select game_key, vote_count, random() as tie_break
    from game_counts
  ),
  picked as (
    select game_key, vote_count, tie_break
    from randomized
    order by vote_count desc, tie_break
    limit 5
  )
  select array_agg(game_key order by random())
  into v_selected
  from picked;

  update public.matches
  set selected_game_keys = v_selected,
      status = 'in_progress',
      started_at = now()
  where id = p_match_id;

  insert into public.match_games (match_id, game_key, position, settings)
  select
    p_match_id,
    g.game_key,
    g.ordinality::smallint,
    coalesce(v_settings -> 'game_durations' -> g.game_key, v_settings -> g.game_key, '{}'::jsonb)
  from unnest(v_selected) with ordinality as g(game_key, ordinality);

  return jsonb_build_object(
    'match_id', p_match_id,
    'selected_game_keys', to_jsonb(v_selected)
  );
end;
$$;

-- HOST starts each synchronized phase. All clients read the same DB timestamp.
create or replace function public.start_game_phase(
  p_match_game_id uuid,
  p_phase_key text,
  p_duration_seconds integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_now timestamptz := clock_timestamp();
  v_game public.match_games%rowtype;
begin
  if p_phase_key is null or p_phase_key !~ '^[a-z_]{2,32}$' then
    raise exception 'Invalid phase key';
  end if;

  if p_duration_seconds not between 3 and 300 then
    raise exception 'Phase duration must be between 3 and 300 seconds';
  end if;

  select m.room_id into v_room_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  join public.rooms r on r.id = m.room_id
  where mg.id = p_match_game_id
    and r.host_user_id = auth.uid()
    and m.status = 'in_progress';

  if not found then
    raise exception 'Only HOST can start a phase in an active match';
  end if;

  update public.match_games
  set status = 'active',
      started_at = coalesce(started_at, v_now),
      phase_key = p_phase_key,
      phase_started_at = v_now,
      phase_duration_seconds = p_duration_seconds
  where id = p_match_game_id
  returning * into v_game;

  return jsonb_build_object(
    'match_game_id', v_game.id,
    'phase_key', v_game.phase_key,
    'phase_started_at', v_game.phase_started_at,
    'phase_duration_seconds', v_game.phase_duration_seconds
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- RPC permissions
-- ---------------------------------------------------------------------------

revoke all on function public.default_game_settings() from public, anon;
grant execute on function public.default_game_settings() to authenticated;

revoke all on function public.create_room(text, text, integer) from public, anon;
revoke all on function public.touch_host_room(uuid) from public, anon;
revoke all on function public.update_room_settings(uuid, jsonb) from public, anon;
revoke all on function public.close_room(uuid) from public, anon;
revoke all on function public.start_match_voting(uuid) from public, anon;
revoke all on function public.finalize_game_selection(uuid) from public, anon;
revoke all on function public.start_game_phase(uuid, text, integer) from public, anon;

grant execute on function public.create_room(text, text, integer) to authenticated;
grant execute on function public.touch_host_room(uuid) to authenticated;
grant execute on function public.update_room_settings(uuid, jsonb) to authenticated;
grant execute on function public.close_room(uuid) to authenticated;
grant execute on function public.start_match_voting(uuid) to authenticated;
grant execute on function public.finalize_game_selection(uuid) to authenticated;
grant execute on function public.start_game_phase(uuid, text, integer) to authenticated;


-- ==================== 202612120005_game_runtime.sql ====================

-- KOPAY GAMES v0.3 — shared runtime for all six mini-games.
-- Apply after migrations 001 through 004.
-- All player writes go through SECURITY DEFINER RPCs. Private entries stay
-- private until the HOST reveals the corresponding round.

alter table public.rooms
  add column if not exists host_age_confirmed boolean not null default false;

alter table public.players
  add column if not exists age_confirmed boolean not null default false;

alter table public.match_games
  add column if not exists phase_paused_at timestamptz;

alter table public.match_games
  add column if not exists paused_remaining_seconds integer
  check (paused_remaining_seconds is null or paused_remaining_seconds between 0 and 300);

alter table public.player_game_results
  add column if not exists match_points numeric(5,1) not null default 0
  check (match_points >= 0);

create table if not exists public.game_entries (
  id uuid primary key default gen_random_uuid(),
  match_game_id uuid not null references public.match_games(id) on delete cascade,
  round_no integer not null check (round_no between 1 and 100),
  player_id uuid not null references public.players(id) on delete cascade,
  entry_key text not null check (entry_key in (
    'category-choice', 'answer', 'judge-vote',
    'secret-word', 'drawing', 'guess',
    'private-role', 'story', 'ballot',
    'quiz-answer',
    'hero-choice', 'prediction',
    'reaction-result'
  )),
  payload jsonb not null default '{}'::jsonb,
  card_token uuid,
  is_revealed boolean not null default false,
  submitted_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (match_game_id, round_no, player_id, entry_key)
);

create index if not exists game_entries_match_round_idx
  on public.game_entries(match_game_id, round_no);

create index if not exists game_entries_player_idx
  on public.game_entries(player_id);

create unique index if not exists game_entries_card_token_idx
  on public.game_entries(card_token)
  where card_token is not null;

create table if not exists public.game_secrets (
  id uuid primary key default gen_random_uuid(),
  match_game_id uuid not null references public.match_games(id) on delete cascade,
  round_no integer not null check (round_no between 1 and 100),
  secret_key text not null check (secret_key in (
    'funny-cards', 'funny-prompt', 'bluff-fact',
    'quiz-answer', 'reaction-schedule'
  )),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (match_game_id, round_no, secret_key)
);

-- Reconcile the key constraint even when this migration is re-applied to
-- a database that already has the earlier, narrower game_secrets definition.
alter table public.game_secrets
  drop constraint if exists game_secrets_secret_key_check;
alter table public.game_secrets
  add constraint game_secrets_secret_key_check
  check (secret_key in (
    'funny-cards', 'funny-prompt', 'bluff-fact',
    'quiz-answer', 'reaction-schedule'
  ));

create index if not exists game_secrets_match_round_idx
  on public.game_secrets(match_game_id, round_no);


-- Funny Answers prompts and decoys are stored server-side.
create table if not exists public.funny_prompt_bank (
  id text primary key,
  category text not null check (category in ('absurd','adult-life','work-study','relationships','friends-party','internet','embarrassing','fantasy')),
  difficulty text not null check (difficulty in ('easy','medium','hard')),
  question text not null check (char_length(btrim(question)) between 1 and 500),
  decoys text[] not null check (cardinality(decoys) between 1 and 8)
);
alter table public.funny_prompt_bank enable row level security;
revoke all on public.funny_prompt_bank from anon, authenticated;
insert into public.funny_prompt_bank(id,category,difficulty,question,decoys) values
('FA-001','absurd','easy',$q$Что нельзя брать с собой на необитаемый остров?$q$,ARRAY[$d$Инструкцию по сборке дивана.$d$,$d$Соседа, который знает всё лучше тебя.$d$,$d$Пульт от телевизора без телевизора.$d$,$d$Три килограмма уверенности в себе.$d$]),
('FA-002','absurd','medium',$q$Почему голуби на самом деле следят за людьми?$q$,ARRAY[$d$У них там собственная социальная сеть.$d$,$d$Они собирают отзывы о хлебе.$d$,$d$Это неоплачиваемая стажировка спецслужб.$d$,$d$Они ищут человека, который должен им 17 рублей.$d$]),
('FA-003','fantasy','hard',$q$Ты стал министром по борьбе с глупостью. Какое первое постановление издашь?$q$,ARRAY[$d$Запретить уверенно говорить о том, чего не знаешь.$d$,$d$Выдать каждому по запасному мозгу на выходные.$d$,$d$Обязать зеркала показывать историю поисковых запросов.$d$,$d$Перевести понедельник на дистанционное обучение.$d$]),
('FA-004','adult-life','easy',$q$Что первым делом говорит банковское приложение после зарплаты?$q$,ARRAY[$d$Рад был видеть. До следующего месяца.$d$,$d$У нас с тобой есть незакрытые вопросы.$d$,$d$Не привыкай.$d$,$d$Я уже распределило всё без тебя.$d$]),
('FA-005','adult-life','medium',$q$Самый бесполезный предмет в квартире взрослого человека?$q$,ARRAY[$d$Красивая чашка, из которой нельзя пить.$d$,$d$Инструкция к стиральной машине, написанная шаманом.$d$,$d$Одинокий контейнер без крышки.$d$,$d$Папка с надписью «важное», где лежат чеки за 2019 год.$d$]),
('FA-006','work-study','easy',$q$Что написать в резюме, если опыта нет, но уверенности хоть отбавляй?$q$,ARRAY[$d$Профессионально открываю новые вкладки.$d$,$d$Умею делать вид, что всё под контролем.$d$,$d$Быстро привыкаю к чужим обязанностям.$d$,$d$Могу смотреть на Excel без страха.$d$]),
('FA-007','work-study','hard',$q$Почему преподаватель поставил тебе пятёрку за пустую работу?$q$,ARRAY[$d$Он оценил минимализм.$d$,$d$Это была контрольная по невидимому искусству.$d$,$d$Я случайно отправил ему его же конспект.$d$,$d$Моя работа была настолько глубокой, что её не видно.$d$]),
('FA-008','relationships','medium',$q$Самая странная фраза после первого свидания?$q$,ARRAY[$d$Ты мне нравишься, но моя кошка пока против.$d$,$d$Давай останемся друзьями. У меня закончились деньги.$d$,$d$В следующий раз встретимся без твоего психолога.$d$,$d$Я сохраню чек, на всякий случай.$d$]),
('FA-010','friends-party','easy',$q$Что обязательно происходит в компании после фразы «я только на часик»?$q$,ARRAY[$d$Кто-то просыпается с чужой курткой.$d$,$d$Появляется план открыть бизнес.$d$,$d$Утром никто не помнит, кто заказал пиццу.$d$,$d$Один человек неожиданно становится диджеем.$d$]),
('FA-012','internet','easy',$q$Что блогер назовёт «случайностью», хотя готовился к этому месяц?$q$,ARRAY[$d$Спонтанную покупку нового автомобиля.$d$,$d$Неожиданную встречу с самим собой в зеркале.$d$,$d$Случайно попавший в кадр рекламный контракт.$d$,$d$Непредвиденный отпуск на Мальдивах.$d$]),
('FA-013','internet','hard',$q$Какой заголовок точно заставит открыть видео?$q$,ARRAY[$d$Я три дня разговаривал с холодильником. Вот что он ответил.$d$,$d$Вы не поверите, что произошло с моим носком.$d$,$d$Я проверил, можно ли жить на одной гречке и амбициях.$d$,$d$Моя правая тапка подала на меня в суд.$d$]),
('FA-014','embarrassing','medium',$q$Как выкрутиться, если ты помахал человеку, который махал не тебе?$q$,ARRAY[$d$Сказать, что проверял подвижность плеча.$d$,$d$Продолжить махать, пока он не ответит.$d$,$d$Сделать вид, что отгоняешь невидимую муху.$d$,$d$Объявить это репетицией прощального жеста.$d$]),
('FA-015','embarrassing','hard',$q$Как объяснить, почему ты случайно отправил начальнику голосовое на семь минут?$q$,ARRAY[$d$Это аудиокнига по повышению продуктивности.$d$,$d$Я тестировал корпоративную связь на выносливость.$d$,$d$Это был подкаст. Первый выпуск.$d$,$d$Я пытался записать звук тишины, но не получилось.$d$]),
('FA-016','fantasy','medium',$q$Что первым делом сделает инопланетянин, прилетевший на Землю?$q$,ARRAY[$d$Попросит пароль от Wi-Fi.$d$,$d$Спросит, почему люди добровольно ходят на работу.$d$,$d$Откроет доставку межгалактической пиццы.$d$,$d$Попросит показать, где здесь отдел возврата планет.$d$]),
('FA-018','work-study','medium',$q$Что нельзя говорить на собеседовании ни при каких обстоятельствах?$q$,ARRAY[$d$Я пришёл проверить, насколько вы уверены в себе.$d$,$d$Я могу приступить после того, как закончится мой отпуск.$d$,$d$Мой главный навык — вовремя исчезать.$d$,$d$Я не опоздал, я создал интригу.$d$]),
('FA-019','relationships','easy',$q$Самая странная причина расставания?$q$,ARRAY[$d$Ты слишком громко жуёшь мечты.$d$,$d$Наши знаки зодиака не прошли собеседование.$d$,$d$Ты не лайкаешь мои любимые облака.$d$,$d$Моя бабушка сказала, что у тебя подозрительная аура.$d$]),
('FA-020','friends-party','hard',$q$Что должно быть написано на гербе вашей компании друзей?$q$,ARRAY[$d$Сначала поедим, потом разберёмся.$d$,$d$План был хороший, но мы пришли.$d$,$d$Никто ничего не помнит, но все согласны.$d$,$d$В единстве наша сила, в чате — хаос.$d$]),
('FA-021','internet','medium',$q$Как понять, что человек слишком много времени проводит в интернете?$q$,ARRAY[$d$Говорит «загрузка» вместо «подожди».$d$,$d$Ставит лайк собственному отражению.$d$,$d$Проверяет Wi-Fi перед тем, как проверить пульс.$d$,$d$Называет родственников по никам.$d$]),
('FA-022','fantasy','hard',$q$Ты нашёл машину времени. Какая самая бесполезная цель путешествия?$q$,ARRAY[$d$Узнать, кто съел последний кусок пиццы в 2014 году.$d$,$d$Предупредить себя, что не стоит покупать тот диван.$d$,$d$Проверить, действительно ли в прошлом было меньше дедлайнов.$d$,$d$Вернуться на пять минут назад и не говорить эту фразу.$d$]),
('FA-024','adult-life','hard',$q$Что бы ты написал на памятнике своей молодости?$q$,ARRAY[$d$Здесь лежат все мои планы на понедельник.$d$,$d$Он хотел многое, но сначала прилёг.$d$,$d$Был полон энергии. Потом пришли счета.$d$,$d$Слишком рано понял, что такое коммуналка.$d$])
on conflict (id) do update set category=excluded.category,difficulty=excluded.difficulty,question=excluded.question,decoys=excluded.decoys;


alter table public.game_secrets
  drop constraint if exists game_secrets_secret_key_check;
alter table public.game_secrets
  add constraint game_secrets_secret_key_check
  check (secret_key in ('quiz-answer','bluff-fact','funny-cards','funny-prompt','reaction-schedule'));

alter table public.game_entries enable row level security;
alter table public.game_secrets enable row level security;

drop policy if exists "players read own or revealed game entries" on public.game_entries;
create policy "players read own or revealed game entries"
on public.game_entries for select to authenticated
using (
  (
    public.is_own_player(player_id)
    and (entry_key <> 'quiz-answer' or is_revealed)
  )
  or (
    is_revealed
    and exists (
      select 1
      from public.match_games mg
      join public.matches m on m.id = mg.match_id
      where mg.id = match_game_id
        and public.is_room_member(m.room_id)
    )
  )
  or (
    entry_key = 'drawing'
    and exists (
      select 1
      from public.match_games mg
      join public.matches m on m.id = mg.match_id
      join public.rooms r on r.id = m.room_id
      where mg.id = match_game_id
        and r.host_user_id = auth.uid()
    )
  )
);

drop policy if exists "only host reads game secrets" on public.game_secrets;
create policy "only host reads game secrets"
on public.game_secrets for select to authenticated
using (
  exists (
    select 1
    from public.match_games mg
    join public.matches m on m.id = mg.match_id
    join public.rooms r on r.id = m.room_id
    where mg.id = match_game_id
      and r.host_user_id = auth.uid()
  )
);

revoke all on public.game_entries, public.game_secrets from anon, authenticated;
grant select on public.game_entries, public.game_secrets to authenticated;

create or replace function public.is_room_host(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select exists (
    select 1 from public.rooms r
    where r.id = p_room_id
      and r.host_user_id = auth.uid()
  );
$$;


revoke all on function public.is_room_host(uuid) from public, anon;
grant execute on function public.is_room_host(uuid) to authenticated;

-- Host-controlled room options that are independent of timing settings.
create or replace function public.host_set_room_game_options(
  p_room_id uuid,
  p_content_mode text,
  p_game_options jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_options jsonb := coalesce(p_game_options, '{}'::jsonb);
  v_mode text := coalesce(p_content_mode, 'all');
begin
  if not public.is_room_host(p_room_id) or not exists (
    select 1 from public.rooms where id = p_room_id and status = 'lobby'
  ) then
    raise exception 'Only the HOST can edit room options in the lobby';
  end if;

  if v_mode not in ('all','18plus') then
    raise exception 'Unknown age content mode';
  end if;

  if jsonb_typeof(v_options) <> 'object'
     or coalesce(v_options ->> 'draw_hints','false') not in ('true','false') then
    raise exception 'Invalid game options';
  end if;

  update public.rooms
  set settings = coalesce(settings, '{}'::jsonb) || jsonb_build_object(
    'content_mode', v_mode,
    'game_options', v_options
  ),
  host_age_confirmed = (v_mode = '18plus')
  where id = p_room_id;

  return jsonb_build_object('content_mode', v_mode, 'game_options', v_options);
end;
$$;

-- Server-backed age confirmation for 18+ rooms.
create or replace function public.confirm_room_age(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $age_gate$
declare
  v_player_id uuid;
  v_mode text;
begin
  select settings ->> 'content_mode' into v_mode
  from public.rooms
  where id = p_room_id and status = 'lobby';
  if not found or v_mode <> '18plus' then
    raise exception 'This room is not accepting an 18+ age confirmation';
  end if;

  update public.players
  set age_confirmed = true
  where room_id = p_room_id
    and user_id = auth.uid()
    and is_connected
  returning id into v_player_id;
  if v_player_id is null then
    raise exception 'Only a connected player can confirm their age';
  end if;
  return jsonb_build_object('confirmed', true, 'player_id', v_player_id);
end;
$age_gate$;

create or replace function public.enforce_room_age_confirmations()
returns trigger
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $age_gate$
declare
  v_settings jsonb;
  v_host_confirmed boolean;
begin
  select settings, host_age_confirmed into v_settings, v_host_confirmed
  from public.rooms where id = new.room_id;
  if coalesce(v_settings ->> 'content_mode', 'all') = '18plus' then
    if not coalesce(v_host_confirmed, false) then
      raise exception 'HOST must confirm being 18 or older before starting this room';
    end if;
    if exists (
      select 1 from public.players
      where room_id = new.room_id and is_connected and not age_confirmed
    ) then
      raise exception 'Every connected player must confirm being 18 or older';
    end if;
  end if;
  return new;
end;
$age_gate$;

drop trigger if exists matches_require_age_confirmations on public.matches;
create trigger matches_require_age_confirmations
before insert on public.matches
for each row execute function public.enforce_room_age_confirmations();

revoke all on function public.confirm_room_age(uuid) from public, anon;
grant execute on function public.confirm_room_age(uuid) to authenticated;
revoke all on function public.enforce_room_age_confirmations() from public, anon;

-- Start the currently selected match game. The HOST remains a non-player.
create or replace function public.host_start_match_game(p_match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_position smallint;
  v_game public.match_games%rowtype;
begin
  select m.room_id, m.current_game_position
  into v_room_id, v_position
  from public.matches m
  where m.id = p_match_id
    and m.status = 'in_progress'
  for update;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can start a game in this match';
  end if;

  select * into v_game
  from public.match_games
  where match_id = p_match_id
    and position = v_position
  for update;

  if not found then
    raise exception 'Current match game was not found';
  end if;

  if v_game.status = 'finished' then
    raise exception 'This game has already finished';
  end if;

  update public.match_games
  set status = 'active',
      started_at = coalesce(started_at, now()),
      phase_key = 'setup',
      phase_started_at = null,
      phase_duration_seconds = null,
      phase_paused_at = null,
      paused_remaining_seconds = null,
      public_state = coalesce(public_state, '{}'::jsonb) || jsonb_build_object(
        'stage', 'setup',
        'round_no', 0,
        'scores', coalesce(public_state -> 'scores', '{}'::jsonb)
      )
  where id = v_game.id
  returning * into v_game;

  return jsonb_build_object(
    'match_game_id', v_game.id,
    'game_key', v_game.game_key,
    'position', v_game.position,
    'phase_key', v_game.phase_key,
    'status', v_game.status,
    'public_state', v_game.public_state
  );
end;
$$;

-- Change phase and public-facing state. Never put secret answers or roles in
-- public_state; use game_entries or game_secrets for private information.
create or replace function public.host_set_game_phase(
  p_match_game_id uuid,
  p_phase_key text,
  p_duration_seconds integer,
  p_public_state jsonb,
  p_game_status text default 'active'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_game_key text;
  v_room_id uuid;
  v_now timestamptz := clock_timestamp();
begin
  select mg.game_key, m.room_id
  into v_game_key, v_room_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id
    and m.status = 'in_progress'
  for update of mg;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can control this game';
  end if;

  if p_phase_key is null or char_length(p_phase_key) > 40 then
    raise exception 'Invalid phase';
  end if;

  if p_game_status not in ('active', 'revealing', 'finished') then
    raise exception 'Invalid game status';
  end if;

  if p_duration_seconds is not null
     and p_duration_seconds not between 3 and 300 then
    raise exception 'Phase duration must be between 3 and 300 seconds';
  end if;

  if not (
    (v_game_key = 'funny-answers' and p_phase_key in ('setup','category-selection','answer-writing','vote','reveal','round-results','game-results'))
    or (v_game_key = 'draw-guess' and p_phase_key in ('setup','word-selection','drawing-guessing','reveal','round-results','game-results'))
    or (v_game_key = 'bluff-master' and p_phase_key in ('setup','story','vote','reveal','round-results','game-results'))
    or (v_game_key = 'quiz-chaos' and p_phase_key in ('setup','question','question-reveal','game-results'))
    or (v_game_key = 'what-would-you-do' and p_phase_key in ('setup','hero-choice','predictions','reveal','round-results','game-results'))
    or (v_game_key = 'reaction-battle' and p_phase_key in ('setup','wait','signal','round-results','game-results'))
  ) then
    raise exception 'Unsupported phase % for game %', p_phase_key, v_game_key;
  end if;

  if p_public_state is not null and jsonb_typeof(p_public_state) <> 'object' then
    raise exception 'Public game state must be a JSON object';
  end if;

  update public.match_games
  set phase_key = p_phase_key,
      phase_started_at = case when p_duration_seconds is null then null else v_now end,
      phase_duration_seconds = p_duration_seconds,
      phase_paused_at = null,
      paused_remaining_seconds = null,
      public_state = coalesce(p_public_state, '{}'::jsonb),
      status = p_game_status,
      finished_at = case when p_game_status = 'finished' then now() else null end
  where id = p_match_game_id;

  return jsonb_build_object(
    'match_game_id', p_match_game_id,
    'phase_key', p_phase_key,
    'phase_started_at', case when p_duration_seconds is null then null else v_now end,
    'phase_duration_seconds', p_duration_seconds,
    'status', p_game_status
  );
end;
$$;

create or replace function public.host_pause_match_game(
  p_match_game_id uuid,
  p_paused boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_started_at timestamptz;
  v_duration integer;
  v_paused_at timestamptz;
  v_remaining integer;
begin
  select m.room_id, mg.phase_started_at, mg.phase_duration_seconds,
         mg.phase_paused_at, mg.paused_remaining_seconds
  into v_room_id, v_started_at, v_duration, v_paused_at, v_remaining
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id
    and mg.status = 'active'
  for update of mg;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can pause this game';
  end if;

  if p_paused then
    if v_paused_at is not null then
      return jsonb_build_object('paused', true, 'remaining_seconds', v_remaining);
    end if;
    if v_started_at is null or v_duration is null then
      raise exception 'This phase has no running timer';
    end if;

    v_remaining := greatest(0, ceil(extract(epoch from (
      v_started_at + make_interval(secs => v_duration) - clock_timestamp()
    )))::integer);

    update public.match_games
    set phase_paused_at = now(),
        paused_remaining_seconds = v_remaining
    where id = p_match_game_id;
  else
    if v_paused_at is null then
      return jsonb_build_object('paused', false);
    end if;

    update public.match_games
    set phase_started_at = clock_timestamp(),
        phase_duration_seconds = coalesce(v_remaining, 0),
        phase_paused_at = null,
        paused_remaining_seconds = null
    where id = p_match_game_id;
  end if;

  return jsonb_build_object(
    'paused', p_paused,
    'remaining_seconds', v_remaining
  );
end;
$$;

-- Player entries are private to their author until HOST reveals the round.
-- A drawing is also readable by HOST while live, but never by other players.
create or replace function public.submit_game_entry(
  p_match_game_id uuid,
  p_round_no integer,
  p_entry_key text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $submit_game_entry$
declare
  v_game_key text;
  v_phase text;
  v_room_id uuid;
  v_public_state jsonb;
  v_player_id uuid;
  v_judge_id uuid;
  v_artist_id uuid;
  v_storyteller_id uuid;
  v_hero_id uuid;
  v_existing jsonb;
  v_attempts jsonb;
  v_text text;
  v_normalized text;
  v_secret jsonb;
  v_alias text;
  v_correct boolean := false;
  v_place integer;
  v_correct_count integer;
  v_now timestamptz := clock_timestamp();
  v_entry_id uuid;
  v_strokes jsonb;
  v_stroke jsonb;
  v_points jsonb;
  v_point jsonb;
  v_stroke_index integer;
  v_point_index integer;
  v_total_points integer := 0;
  v_x numeric;
  v_y numeric;
  v_width numeric;
begin
  if p_round_no is null or p_round_no not between 1 and 100 then
    raise exception 'Invalid round number';
  end if;

  if p_payload is null or jsonb_typeof(p_payload) <> 'object'
     or octet_length(p_payload::text) > 250000 then
    raise exception 'Invalid or oversized game entry';
  end if;

  select mg.game_key, mg.phase_key, mg.public_state, m.room_id,
         (mg.public_state ->> 'judge_player_id')::uuid,
         (mg.public_state ->> 'artist_player_id')::uuid,
         (mg.public_state ->> 'storyteller_player_id')::uuid,
         (mg.public_state ->> 'hero_player_id')::uuid
  into v_game_key, v_phase, v_public_state, v_room_id,
       v_judge_id, v_artist_id, v_storyteller_id, v_hero_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id
    and mg.status = 'active'
    and m.status = 'in_progress'
    and mg.phase_paused_at is null
    and coalesce((mg.public_state ->> 'round_revealed')::boolean,false) = false
    and (
      mg.phase_started_at is null
      or clock_timestamp() <= mg.phase_started_at + make_interval(secs => mg.phase_duration_seconds)
    )
  for update of mg;

  if not found then
    raise exception 'Game phase is over, paused, or unavailable';
  end if;

  select p.id into v_player_id
  from public.players p
  where p.room_id = v_room_id
    and p.user_id = auth.uid();

  if v_player_id is null then
    raise exception 'Only a connected game participant can submit an entry';
  end if;

  if not (
    (v_game_key = 'funny-answers' and (
      (p_entry_key = 'category-choice' and v_phase = 'category-selection' and v_player_id = v_judge_id)
      or (p_entry_key = 'answer' and v_phase = 'answer-writing' and v_player_id <> v_judge_id)
      or (p_entry_key = 'judge-vote' and v_phase = 'vote' and v_player_id = v_judge_id)
    ))
    or (v_game_key = 'draw-guess' and (
      (
        (p_entry_key = 'secret-word' and v_phase = 'word-selection' and v_player_id = v_artist_id)
        or (p_entry_key = 'drawing' and v_phase = 'drawing-guessing' and v_player_id = v_artist_id)
        or (p_entry_key = 'guess' and v_phase = 'drawing-guessing' and v_player_id <> v_artist_id)
      )
    ))
    or (v_game_key = 'bluff-master' and (
      (p_entry_key in ('private-role','story') and v_phase = 'story' and v_player_id = v_storyteller_id)
      or (p_entry_key = 'ballot' and v_phase = 'vote' and v_player_id <> v_storyteller_id)
    ))
    or (v_game_key = 'quiz-chaos' and p_entry_key = 'quiz-answer' and v_phase = 'question')
    or (v_game_key = 'what-would-you-do' and (
      (p_entry_key = 'hero-choice' and v_phase = 'hero-choice' and v_player_id = v_hero_id)
      or (p_entry_key = 'prediction' and v_phase = 'predictions' and v_player_id <> v_hero_id)
    ))
    or (v_game_key = 'reaction-battle' and p_entry_key = 'reaction-result' and v_phase = 'signal')
  ) then
    raise exception 'This action is not allowed in the current game phase';
  end if;

  if p_entry_key = 'category-choice' then
    if coalesce(p_payload ->> 'category','') not in (
      'absurd','adult-life','work-study','relationships',
      'friends-party','internet','embarrassing','fantasy'
    ) then
      raise exception 'Choose a valid category';
    end if;
    update public.match_games
    set public_state = jsonb_set(public_state, '{category}', to_jsonb(p_payload ->> 'category'), true)
    where id = p_match_game_id;
  end if;

  if p_entry_key = 'secret-word' then
    if exists (
      select 1 from public.game_entries
      where match_game_id=p_match_game_id
        and round_no=p_round_no
        and player_id=v_player_id
        and entry_key='secret-word'
    ) then
      return jsonb_build_object('already_selected',true);
    end if;

    if not exists (
      select 1
      from jsonb_array_elements_text(coalesce(v_public_state -> 'word_option_ids','[]'::jsonb)) option_id(value)
      where option_id.value=p_payload ->> 'word_id'
    ) then
      raise exception 'Choose one of the three words prepared for this round';
    end if;

    select jsonb_build_object(
      'answer', answer,
      'accepted_answers', to_jsonb(accepted_answers),
      'hint', hint,
      'word_id', id
    ) into v_secret
    from public.draw_word_bank
    where id = p_payload ->> 'word_id';
    if v_secret is null then raise exception 'Unknown drawing prompt'; end if;
    p_payload := v_secret;
  end if;

  if p_entry_key in ('answer','story','guess')
     and not public.game_text_is_clean(coalesce(p_payload ->> 'text','')) then
    raise exception 'Нецензурная лексика запрещена. Попробуй другую формулировку.';
  end if;

  -- Enforce the answer limit on the server, not only in the phone interface.
  -- This prevents oversized entries from bypassing the 160-character UI limit.
  if p_entry_key = 'answer' then
    v_text := btrim(coalesce(p_payload ->> 'text',''));
    if char_length(v_text) not between 1 and 160 then
      raise exception 'Ответ должен содержать от 1 до 160 символов';
    end if;
    p_payload := jsonb_build_object('text', v_text);
  end if;

  -- The storyteller form has a 280-character limit; enforce it in the
  -- authoritative RPC as well so custom clients cannot submit oversized stories.
  if p_entry_key = 'story' then
    v_text := btrim(coalesce(p_payload ->> 'text',''));
    if char_length(v_text) not between 1 and 280 then
      raise exception 'История должна содержать от 1 до 280 символов';
    end if;
    p_payload := jsonb_build_object('text',v_text);
  end if;

  -- Validate and bound drawing data on the server. A client cannot bypass
  -- the canvas limits by sending a hand-crafted oversized payload.
  if p_entry_key = 'drawing' then
    v_strokes := p_payload -> 'strokes';
    if coalesce(jsonb_typeof(v_strokes),'') <> 'array' then
      raise exception 'Drawing strokes must be an array';
    end if;
    if jsonb_array_length(v_strokes) > 60 then
      raise exception 'A drawing can contain no more than 60 strokes';
    end if;

    if jsonb_array_length(v_strokes) > 0 then
      for v_stroke_index in 0..jsonb_array_length(v_strokes)-1 loop
        v_stroke := v_strokes -> v_stroke_index;
        if coalesce(jsonb_typeof(v_stroke),'') <> 'object'
           or coalesce(jsonb_typeof(v_stroke -> 'color'),'') <> 'string'
           or coalesce(jsonb_typeof(v_stroke -> 'width'),'') <> 'number' then
          raise exception 'Invalid drawing stroke';
        end if;

        if v_stroke ->> 'color' not in (
          '#292B2A','#D95732','#E5AB28','#3159C9',
          '#71A77D','#8B5C9E','#E99B57','#8B6548','#fffdf5'
        ) then
          raise exception 'Unsupported drawing color';
        end if;

        v_width := (v_stroke ->> 'width')::numeric;
        if v_width not in (3,7,13,24) then
          raise exception 'Unsupported drawing brush size';
        end if;

        v_points := v_stroke -> 'points';
        if coalesce(jsonb_typeof(v_points),'') <> 'array'
           or jsonb_array_length(v_points) not between 1 and 64 then
          raise exception 'A drawing stroke must contain between 1 and 64 points';
        end if;

        v_total_points := v_total_points + jsonb_array_length(v_points);
        if v_total_points > 3840 then
          raise exception 'Drawing contains too many points';
        end if;

        for v_point_index in 0..jsonb_array_length(v_points)-1 loop
          v_point := v_points -> v_point_index;
          if coalesce(jsonb_typeof(v_point),'') <> 'object'
             or coalesce(jsonb_typeof(v_point -> 'x'),'') <> 'number'
             or coalesce(jsonb_typeof(v_point -> 'y'),'') <> 'number' then
            raise exception 'Drawing points must contain numeric coordinates';
          end if;

          v_x := (v_point ->> 'x')::numeric;
          v_y := (v_point ->> 'y')::numeric;
          if v_x < 0 or v_x > 1 or v_y < 0 or v_y > 1 then
            raise exception 'Drawing coordinates must be between 0 and 1';
          end if;
        end loop;
      end loop;
    end if;

    p_payload := jsonb_build_object('strokes',v_strokes);
  end if;

  if p_entry_key = 'guess' then
    v_text := btrim(coalesce(p_payload ->> 'text',''));
    if char_length(v_text) not between 1 and 100 then
      raise exception 'Enter a guess';
    end if;

    select payload into v_secret
    from public.game_entries
    where match_game_id = p_match_game_id
      and round_no = p_round_no
      and player_id = v_artist_id
      and entry_key = 'secret-word';

    if v_secret is null then
      raise exception 'The artist has not selected a word yet';
    end if;

    v_normalized := regexp_replace(
      translate(lower(v_text), 'ё', 'е'),
      '[^[:alnum:]]', '', 'g'
    );

    v_correct := v_normalized = regexp_replace(
      translate(lower(coalesce(v_secret ->> 'answer','')), 'ё', 'е'),
      '[^[:alnum:]]', '', 'g'
    );

    if not v_correct and jsonb_typeof(v_secret -> 'accepted_answers') = 'array' then
      for v_alias in select jsonb_array_elements_text(v_secret -> 'accepted_answers')
      loop
        if v_normalized = regexp_replace(
          translate(lower(v_alias), 'ё', 'е'),
          '[^[:alnum:]]', '', 'g'
        ) then
          v_correct := true;
          exit;
        end if;
      end loop;
    end if;

    select payload into v_existing
    from public.game_entries
    where match_game_id = p_match_game_id
      and round_no = p_round_no
      and player_id = v_player_id
      and entry_key = 'guess';

    if coalesce((v_existing ->> 'is_correct')::boolean, false) then
      return jsonb_build_object(
        'is_correct', true,
        'place', (v_existing ->> 'place')::integer,
        'already_correct', true
      );
    end if;

    v_attempts := coalesce(v_existing -> 'attempts', '[]'::jsonb) ||
      jsonb_build_array(v_text);

    if v_correct then
      select count(*) into v_correct_count
      from public.game_entries
      where match_game_id = p_match_game_id
        and round_no = p_round_no
        and entry_key = 'guess'
        and coalesce((payload ->> 'is_correct')::boolean, false);

      v_place := v_correct_count + 1;
    end if;

    insert into public.game_entries (
      match_game_id, round_no, player_id, entry_key, payload, submitted_at, updated_at
    )
    values (
      p_match_game_id, p_round_no, v_player_id, 'guess',
      jsonb_build_object(
        'attempts', v_attempts,
        'is_correct', case when p_entry_key = 'guess' then v_correct else null end,
        'place', v_place
      ),
      v_now, v_now
    )
    on conflict (match_game_id, round_no, player_id, entry_key)
    do update set
      payload = excluded.payload,
      updated_at = excluded.updated_at
    returning id into v_entry_id;

    if v_correct then
      update public.match_games
      set public_state = jsonb_set(
        public_state,
        '{correct_guess_count}',
        to_jsonb((
          select count(*) from public.game_entries
          where match_game_id = p_match_game_id
            and round_no = p_round_no
            and entry_key = 'guess'
            and coalesce((payload ->> 'is_correct')::boolean, false)
        )),
        true
      )
      where id = p_match_game_id;
    end if;

    return jsonb_build_object(
      'entry_id', v_entry_id,
      'is_correct', v_correct,
      'place', v_place,
      'attempts_count', jsonb_array_length(v_attempts),
      'received_at', v_now
    );
  end if;

  if p_entry_key = 'private-role' then
    select payload into v_existing
    from public.game_entries
    where match_game_id=p_match_game_id and round_no=p_round_no
      and player_id=v_player_id and entry_key='private-role';
    if v_existing is not null then
      return jsonb_build_object('role',v_existing ->> 'role','already_assigned',true);
    end if;
    select payload into v_secret
    from public.game_secrets
    where match_game_id=p_match_game_id and round_no=p_round_no and secret_key='bluff-fact';
    if v_secret is null then raise exception 'Private bluff fact is not prepared'; end if;
    if random() < 0.5 then
      p_payload := jsonb_build_object('role','truth','truth',v_secret ->> 'truth','explanation',v_secret ->> 'explanation');
    else
      p_payload := jsonb_build_object('role','bluff');
    end if;
  end if;

  if p_entry_key in ('hero-choice','prediction') then
    if coalesce(p_payload ->> 'choice','') !~ '^[0-3]$'
       or (p_payload ->> 'choice')::integer >= jsonb_array_length(coalesce(v_public_state -> 'options','[]'::jsonb)) then
      raise exception 'Choose one of the available options';
    end if;

    if p_entry_key = 'hero-choice'
       and exists (
         select 1 from public.game_entries
         where match_game_id=p_match_game_id
           and round_no=p_round_no
           and player_id=v_player_id
           and entry_key='hero-choice'
       ) then
      return jsonb_build_object('already_submitted',true);
    end if;
  end if;

  if p_entry_key = 'reaction-result' then
    select payload into v_existing
    from public.game_entries
    where match_game_id=p_match_game_id
      and round_no=p_round_no
      and player_id=v_player_id
      and entry_key='reaction-result';

    if v_existing is not null then
      return jsonb_build_object(
        'already_submitted',true,
        'false_start',(v_existing ->> 'false_start')::boolean,
        'reaction_ms',(v_existing ->> 'reaction_ms')::integer
      );
    end if;

    if coalesce((p_payload ->> 'false_start')::boolean,false)
       and p_payload ->> 'reaction_ms' is not null then
      raise exception 'A false start cannot have a reaction time';
    end if;

    if not coalesce((p_payload ->> 'false_start')::boolean,false)
       and coalesce((p_payload ->> 'reaction_ms')::integer,-1) not between 1 and 5000 then
      raise exception 'Reaction time must be between 1 and 5000 milliseconds';
    end if;
  end if;

  if p_entry_key = 'quiz-answer' then
    select payload into v_secret
    from public.game_secrets
    where match_game_id=p_match_game_id
      and round_no=p_round_no
      and secret_key='quiz-answer';

    if v_secret is null then
      raise exception 'Quiz answer key was not prepared by HOST';
    end if;

    if coalesce(p_payload ->> 'choice','') !~ '^[0-3]$' then
      raise exception 'Choose one of the available quiz answers';
    end if;

    if coalesce(jsonb_typeof(v_public_state -> 'options'),'') <> 'array'
       or coalesce(jsonb_array_length(v_public_state -> 'options'),0) not between 2 and 4 then
      raise exception 'Quiz question options are unavailable';
    end if;

    if (p_payload ->> 'choice')::integer >= jsonb_array_length(v_public_state -> 'options') then
      raise exception 'Choose one of the available quiz answers';
    end if;

    v_correct := (p_payload ->> 'choice')::integer =
      (v_secret ->> 'correct_option')::integer;

    p_payload := jsonb_build_object(
      'choice',p_payload ->> 'choice',
      'is_correct',v_correct,
      -- Tiebreak status comes from HOST's public phase state, never the player.
      'is_tiebreak',coalesce((v_public_state ->> 'is_tiebreak')::boolean,false)
    );
  end if;

  if p_entry_key = 'judge-vote' then
    select payload -> 'cards' into v_secret
    from public.game_secrets
    where match_game_id = p_match_game_id
      and round_no = p_round_no
      and secret_key = 'funny-cards';
    if not exists (
      select 1
      from jsonb_array_elements(coalesce(v_secret,'[]'::jsonb)) card
      where card ->> 'token' = p_payload ->> 'card_token'
    ) then
      raise exception 'This answer card is no longer available';
    end if;
  end if;

  if p_entry_key = 'ballot' then
    if coalesce(p_payload ->> 'choice','') not in ('truth','bluff') then
      raise exception 'Choose truth or bluff';
    end if;
  end if;

  insert into public.game_entries (
    match_game_id, round_no, player_id, entry_key, payload, submitted_at, updated_at
  )
  values (
    p_match_game_id, p_round_no, v_player_id, p_entry_key, p_payload, v_now, v_now
  )
  on conflict (match_game_id, round_no, player_id, entry_key)
  do update set
    payload = excluded.payload,
    updated_at = excluded.updated_at
  returning id into v_entry_id;

  -- Update only non-secret counters/flags used by the shared host UI.
  if p_entry_key = 'category-choice' then
    update public.match_games
    set public_state = public_state || jsonb_build_object(
      'category', p_payload ->> 'category',
      'category_choice_submitted', true
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'secret-word' then
    update public.match_games
    set public_state = public_state || jsonb_build_object(
      'word_ready',true,
      'used_content_ids',coalesce(public_state -> 'used_content_ids','[]'::jsonb)
        || jsonb_build_array(p_payload ->> 'word_id')
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'hero-choice' then
    update public.match_games
    set public_state = public_state || jsonb_build_object('hero_choice_submitted', true)
    where id = p_match_game_id;
  elsif p_entry_key = 'story' then
    update public.match_games
    set public_state = public_state || jsonb_build_object('story_submitted', true)
    where id = p_match_game_id;
  elsif p_entry_key = 'answer' then
    update public.match_games
    set public_state = jsonb_set(
      public_state,
      '{answer_count}',
      to_jsonb((
        select count(*) from public.game_entries
        where match_game_id = p_match_game_id
          and round_no = p_round_no
          and entry_key = 'answer'
      )),
      true
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'ballot' then
    update public.match_games
    set public_state = jsonb_set(
      public_state,
      '{ballot_count}',
      to_jsonb((
        select count(*) from public.game_entries
        where match_game_id = p_match_game_id
          and round_no = p_round_no
          and entry_key = 'ballot'
      )),
      true
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'quiz-answer' then
    update public.match_games
    set public_state = jsonb_set(
      public_state,
      '{quiz_answer_count}',
      to_jsonb((
        select count(*) from public.game_entries
        where match_game_id = p_match_game_id
          and round_no = p_round_no
          and entry_key = 'quiz-answer'
      )),
      true
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'prediction' then
    update public.match_games
    set public_state = jsonb_set(
      public_state,
      '{prediction_count}',
      to_jsonb((
        select count(*) from public.game_entries
        where match_game_id = p_match_game_id
          and round_no = p_round_no
          and entry_key = 'prediction'
      )),
      true
    )
    where id = p_match_game_id;
  elsif p_entry_key = 'reaction-result' then
    update public.match_games
    set public_state = jsonb_set(
      public_state,
      '{reaction_count}',
      to_jsonb((
        select count(*) from public.game_entries
        where match_game_id = p_match_game_id
          and round_no = p_round_no
          and entry_key = 'reaction-result'
      )),
      true
    )
    where id = p_match_game_id;
  end if;

  if p_entry_key = 'guess' then
    return jsonb_build_object(
      'entry_id', v_entry_id,
      'received_at', v_now,
      'is_correct', v_correct
    );
  end if;

  return jsonb_build_object(
    'entry_id', v_entry_id,
    'received_at', v_now
  );
end;
$submit_game_entry$;

-- Store a quiz answer key in a host-only table; players cannot query it.
create or replace function public.host_set_game_secret(
  p_match_game_id uuid,
  p_round_no integer,
  p_secret_key text,
  p_payload jsonb
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
begin
  select m.room_id into v_room_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can set private game data';
  end if;

  if p_secret_key not in ('quiz-answer','bluff-fact')
     or p_round_no not between 1 and 100
     or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Invalid private game data';
  end if;

  insert into public.game_secrets(match_game_id, round_no, secret_key, payload)
  values (p_match_game_id, p_round_no, p_secret_key, p_payload)
  on conflict (match_game_id, round_no, secret_key)
  do update set payload = excluded.payload;
end;
$$;

-- Prepare anonymous funny-answer cards. Card tokens are public; ownership stays
-- in game_entries until the HOST reveals the round.
create or replace function public.host_prepare_funny_cards(
  p_match_game_id uuid,
  p_round_no integer,
  p_decoys text[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_player_count integer;
  v_real_count integer;
  v_decoys text[] := p_decoys;
  v_cards jsonb := '[]'::jsonb;
  v_entry record;
  v_token uuid;
  v_needed integer;
  v_index integer;
  v_decoy text;
begin
  select m.room_id into v_room_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id
    and mg.game_key = 'funny-answers';

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can prepare anonymous answer cards';
  end if;

  if coalesce(array_length(v_decoys,1),0) < 1 then
    select array_agg(decoy.value) into v_decoys
    from public.game_secrets gs
    cross join lateral jsonb_array_elements_text(gs.payload -> 'decoys') decoy(value)
    where gs.match_game_id=p_match_game_id
      and gs.round_no=p_round_no
      and gs.secret_key='funny-prompt';
  end if;

  if coalesce(array_length(v_decoys,1),0) < 1 then
    raise exception 'At least one decoy answer is required';
  end if;

  select count(*) into v_player_count
  from public.players where room_id = v_room_id;

  select count(*) into v_real_count
  from public.game_entries
  where match_game_id = p_match_game_id
    and round_no = p_round_no
    and entry_key = 'answer'
    and char_length(btrim(coalesce(payload ->> 'text',''))) > 0;

  if v_real_count = 0 then
    update public.match_games
    set public_state = public_state || jsonb_build_object(
      'no_answers', true,
      'vote_cards_ready', false,
      'vote_card_count', 0
    )
    where id = p_match_game_id;
    return jsonb_build_object('no_answers', true, 'card_count', 0);
  end if;

  for v_entry in
    select id, payload ->> 'text' as answer_text
    from public.game_entries
    where match_game_id = p_match_game_id
      and round_no = p_round_no
      and entry_key = 'answer'
      and char_length(btrim(coalesce(payload ->> 'text',''))) > 0
    order by random()
  loop
    v_token := gen_random_uuid();
    update public.game_entries set card_token = v_token where id = v_entry.id;
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'token', v_token,
      'text', v_entry.answer_text
    ));
  end loop;

  v_needed := greatest(1, v_player_count - jsonb_array_length(v_cards));
  for v_index in 1..v_needed loop
    v_decoy := v_decoys[1 + floor(random() * array_length(v_decoys,1))::integer];
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'token', gen_random_uuid(),
      'text', v_decoy
    ));
  end loop;

  -- Shuffle the entire deck so decoys are not grouped at the end.
  select coalesce(jsonb_agg(card order by random()), '[]'::jsonb)
  into v_cards
  from jsonb_array_elements(v_cards) card;

  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'funny-cards',jsonb_build_object('cards',v_cards))
  on conflict(match_game_id,round_no,secret_key) do update set payload=excluded.payload;

  update public.match_games
  set public_state = public_state || jsonb_build_object(
    'vote_cards_ready', true,
    'vote_card_count', jsonb_array_length(v_cards)
  )
  where id = p_match_game_id;

  return jsonb_build_object(
    'card_count', jsonb_array_length(v_cards)
  );
end;
$$;

create or replace function public.get_funny_vote_cards(p_match_game_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room uuid;
  v_judge uuid;
  v_player uuid;
  v_cards jsonb;
begin
  select m.room_id,(mg.public_state ->> 'judge_player_id')::uuid
  into v_room,v_judge
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='funny-answers';
  if not found then raise exception 'Funny Answers game not found'; end if;

  select id into v_player from public.players
  where room_id=v_room and user_id=auth.uid();

  if not public.is_room_host(v_room) and (v_player is null or v_player <> v_judge) then
    raise exception 'Only HOST or the current judge can see anonymous cards';
  end if;

  select coalesce(jsonb_agg(card - 'kind' order by random()), '[]'::jsonb)
  into v_cards
  from public.game_secrets gs
  cross join lateral jsonb_array_elements(gs.payload -> 'cards') card
  where gs.match_game_id=p_match_game_id
    and gs.round_no = (select (public_state ->> 'round_no')::integer from public.match_games where id=p_match_game_id)
    and gs.secret_key='funny-cards';

  return coalesce(v_cards,'[]'::jsonb);
end;
$$;

create or replace function public.host_reveal_game_round(
  p_match_game_id uuid,
  p_round_no integer
)
returns integer
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_game_key text;
  v_count integer;
  v_selected_token uuid;
  v_cards jsonb;
  v_judge_id uuid;
  v_auto_selected boolean := false;
begin
  select mg.game_key, m.room_id, (mg.public_state ->> 'judge_player_id')::uuid
  into v_game_key, v_room_id, v_judge_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id
  for update of mg;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can reveal a game round';
  end if;

  update public.game_entries
  set is_revealed = true,
      updated_at = now()
  where match_game_id = p_match_game_id
    and round_no = p_round_no
    and is_revealed = false;

  get diagnostics v_count = row_count;

  if v_game_key = 'funny-answers' then
    select payload -> 'cards' into v_cards
    from public.game_secrets
    where match_game_id=p_match_game_id
      and round_no=p_round_no
      and secret_key='funny-cards';

    if not exists (
      select 1 from public.game_entries
      where match_game_id=p_match_game_id
        and round_no=p_round_no
        and entry_key='judge-vote'
    ) then
      select (card ->> 'token')::uuid into v_selected_token
      from jsonb_array_elements(coalesce(v_cards,'[]'::jsonb)) card
      order by random() limit 1;

      if v_selected_token is not null and v_judge_id is not null then
        insert into public.game_entries(
          match_game_id,round_no,player_id,entry_key,payload,is_revealed
        )
        values(
          p_match_game_id,p_round_no,v_judge_id,'judge-vote',
          jsonb_build_object('card_token',v_selected_token,'auto_selected',true),
          true
        )
        on conflict(match_game_id,round_no,player_id,entry_key) do nothing;
        v_auto_selected := true;
      end if;
    else
      select (ge.payload ->> 'card_token')::uuid into v_selected_token
      from public.game_entries ge
      where ge.match_game_id=p_match_game_id
        and ge.round_no=p_round_no
        and ge.entry_key='judge-vote'
      limit 1;
    end if;

    update public.match_games
    set public_state = public_state || jsonb_build_object(
      'selected_card_token', v_selected_token,
      'auto_selected', v_auto_selected,
      'vote_cards', coalesce(v_cards,'[]'::jsonb)
    )
    where id=p_match_game_id;
  end if;

  update public.match_games
  set public_state = jsonb_set(public_state, '{round_revealed}', 'true'::jsonb, true)
  where id = p_match_game_id;

  -- Publish factual answers only after the round has been revealed.
  update public.match_games mg
  set public_state = mg.public_state || jsonb_build_object(
    'correct_option', (gs.payload ->> 'correct_option')::integer,
    'revealed_explanation', gs.payload ->> 'explanation'
  )
  from public.game_secrets gs
  where mg.id = p_match_game_id
    and gs.match_game_id = p_match_game_id
    and gs.round_no = p_round_no
    and gs.secret_key = 'quiz-answer';

  update public.match_games mg
  set public_state = mg.public_state || jsonb_build_object('revealed_fact', gs.payload)
  from public.game_secrets gs
  where mg.id = p_match_game_id
    and gs.match_game_id = p_match_game_id
    and gs.round_no = p_round_no
    and gs.secret_key = 'bluff-fact';

  return v_count;
end;
$$;

-- Finalize one mini-game, calculate MATCH POINTS from the internal score table,
-- and persist both score systems in one transaction.
create or replace function public.host_finish_match_game(
  p_match_game_id uuid,
  p_results jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_match_id uuid;
  v_game_key text;
  v_player_count integer;
  v_player record;
  v_points integer;
  v_round integer;
  v_rounds integer;
  v_count integer;
  v_role text;
  v_storyteller_id uuid;
  v_hero_id uuid;
  v_hero_choice text;
  v_results jsonb := '[]'::jsonb;
begin
  select m.room_id, m.id, mg.game_key,
         greatest(
           coalesce((mg.public_state ->> 'round_no')::integer,0),
           coalesce((
             select max(ge.round_no) from public.game_entries ge
             where ge.match_game_id=mg.id
           ),0)
         )
  into v_room_id, v_match_id, v_game_key, v_rounds
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and m.status='in_progress'
  for update of mg;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can finalize a mini-game';
  end if;

  select count(*) into v_player_count
  from public.players
  where room_id=v_room_id;

  -- Compute the authoritative score for every player from submitted entries.
  for v_player in
    select p.id
    from public.players p
    where p.room_id=v_room_id
    order by p.joined_at
  loop
    v_points := 0;

    if v_game_key='funny-answers' then
      select coalesce(count(*)*2,0)::integer into v_points
      from public.game_entries answer_entry
      join public.game_entries judge_entry
        on judge_entry.match_game_id=answer_entry.match_game_id
       and judge_entry.round_no=answer_entry.round_no
       and judge_entry.entry_key='judge-vote'
       and judge_entry.payload ->> 'card_token'=answer_entry.card_token::text
      where answer_entry.match_game_id=p_match_game_id
        and answer_entry.player_id=v_player.id
        and answer_entry.entry_key='answer'
        and answer_entry.card_token is not null;

    elsif v_game_key='draw-guess' then
      select coalesce(sum(
        case
          when coalesce((guess_entry.payload ->> 'is_correct')::boolean,false) then
            case coalesce((guess_entry.payload ->> 'place')::integer,0)
              when 1 then 3 when 2 then 2 when 3 then 1 else 0
            end
          else 0
        end
      ),0)::integer into v_points
      from public.game_entries guess_entry
      where guess_entry.match_game_id=p_match_game_id
        and guess_entry.player_id=v_player.id
        and guess_entry.entry_key='guess';

      select v_points + coalesce(sum(round_guesses.correct_count),0)::integer
      into v_points
      from (
        select artist_entry.round_no, count(guess_entry.id)::integer as correct_count
        from public.game_entries artist_entry
        left join public.game_entries guess_entry
          on guess_entry.match_game_id=artist_entry.match_game_id
         and guess_entry.round_no=artist_entry.round_no
         and guess_entry.entry_key='guess'
         and coalesce((guess_entry.payload ->> 'is_correct')::boolean,false)
        where artist_entry.match_game_id=p_match_game_id
          and artist_entry.player_id=v_player.id
          and artist_entry.entry_key='secret-word'
        group by artist_entry.round_no
      ) round_guesses;

    elsif v_game_key='bluff-master' then
      for v_round in
        select role_entry.round_no
        from public.game_entries role_entry
        where role_entry.match_game_id=p_match_game_id
          and role_entry.entry_key='private-role'
      loop
        select role_entry.payload ->> 'role', role_entry.player_id
        into v_role, v_storyteller_id
        from public.game_entries role_entry
        where role_entry.match_game_id=p_match_game_id
          and role_entry.round_no=v_round
          and role_entry.entry_key='private-role'
        limit 1;

        if v_player.id=v_storyteller_id then
          select count(*)::integer into v_count
          from public.game_entries ballot_entry
          where ballot_entry.match_game_id=p_match_game_id
            and ballot_entry.round_no=v_round
            and ballot_entry.entry_key='ballot'
            and ballot_entry.payload ->> 'choice' = v_role;
          v_points := v_points + coalesce(v_count,0);
        else
          select count(*)*2 into v_count
          from public.game_entries ballot_entry
          where ballot_entry.match_game_id=p_match_game_id
            and ballot_entry.round_no=v_round
            and ballot_entry.player_id=v_player.id
            and ballot_entry.entry_key='ballot'
            and ballot_entry.payload ->> 'choice'=v_role;
          v_points := v_points + coalesce(v_count,0);
        end if;
      end loop;

    elsif v_game_key='quiz-chaos' then
      with correct_answers as (
        select
          quiz_entry.id,
          quiz_entry.round_no,
          quiz_entry.player_id,
          quiz_entry.submitted_at,
          coalesce((quiz_entry.payload ->> 'is_tiebreak')::boolean,false) as is_tiebreak,
          row_number() over (
            partition by quiz_entry.round_no
            order by quiz_entry.submitted_at,quiz_entry.id
          ) as correct_place
        from public.game_entries quiz_entry
        where quiz_entry.match_game_id=p_match_game_id
          and quiz_entry.entry_key='quiz-answer'
          and coalesce((quiz_entry.payload ->> 'is_correct')::boolean,false)
      )
      select coalesce(sum(
        case
          when answer.is_tiebreak and answer.correct_place=1 then 1
          when answer.is_tiebreak then 0
          when answer.round_no % 5=0 then 200
          else 100
        end
      ),0)::integer into v_points
      from correct_answers answer
      where answer.player_id=v_player.id;

    elsif v_game_key='what-would-you-do' then
      for v_round in
        select hero_entry.round_no
        from public.game_entries hero_entry
        where hero_entry.match_game_id=p_match_game_id
          and hero_entry.entry_key='hero-choice'
      loop
        select hero_entry.player_id,hero_entry.payload ->> 'choice'
        into v_hero_id,v_hero_choice
        from public.game_entries hero_entry
        where hero_entry.match_game_id=p_match_game_id
          and hero_entry.round_no=v_round
          and hero_entry.entry_key='hero-choice'
        limit 1;

        if v_player.id=v_hero_id then
          select count(*)::integer into v_count
          from public.game_entries prediction_entry
          where prediction_entry.match_game_id=p_match_game_id
            and prediction_entry.round_no=v_round
            and prediction_entry.entry_key='prediction'
            and prediction_entry.payload ->> 'choice'=v_hero_choice;
          v_points := v_points + coalesce(v_count,0);
        else
          select count(*)*2 into v_count
          from public.game_entries prediction_entry
          where prediction_entry.match_game_id=p_match_game_id
            and prediction_entry.round_no=v_round
            and prediction_entry.player_id=v_player.id
            and prediction_entry.entry_key='prediction'
            and prediction_entry.payload ->> 'choice'=v_hero_choice;
          v_points := v_points + coalesce(v_count,0);
        end if;
      end loop;

    elsif v_game_key='reaction-battle' then
      with ranked_reactions as (
        select
          reaction_entry.player_id,
          reaction_entry.round_no,
          dense_rank() over (
            partition by reaction_entry.round_no
            order by (reaction_entry.payload ->> 'reaction_ms')::integer
          ) as place
        from public.game_entries reaction_entry
        where reaction_entry.match_game_id=p_match_game_id
          and reaction_entry.entry_key='reaction-result'
          and not coalesce((reaction_entry.payload ->> 'false_start')::boolean,false)
          and reaction_entry.payload ->> 'reaction_ms' is not null
      )
      select coalesce(sum(
        case place when 1 then 3 when 2 then 2 when 3 then 1 else 0 end
      ),0)::integer into v_points
      from ranked_reactions
      where player_id=v_player.id;
    end if;

    v_results := v_results || jsonb_build_array(jsonb_build_object(
      'player_id',v_player.id,
      'points',v_points,
      'result_data',jsonb_build_object(
        'game_key',v_game_key,
        'rounds_played',v_rounds,
        'scored_server_side',true
      )
    ));
  end loop;

  with parsed as (
    select
      (value ->> 'player_id')::uuid as player_id,
      (value ->> 'points')::integer as points,
      coalesce(value -> 'result_data','{}'::jsonb) as result_data
    from jsonb_array_elements(v_results)
  ),
  ranked as (
    select
      player_id,
      points,
      result_data,
      rank() over (order by points desc) as place,
      count(*) over (partition by points) as tied_count
    from parsed
  ),
  awards as (
    select
      ranked.player_id,
      ranked.points,
      ranked.result_data,
      round(avg(case ranked.place + slots.offset_no
        when 1 then 10.0
        when 2 then 7.0
        when 3 then 5.0
        when 4 then 3.0
        else 0.0
      end),1) as match_points
    from ranked
    cross join lateral generate_series(0,ranked.tied_count-1) as slots(offset_no)
    group by ranked.player_id,ranked.points,ranked.result_data,ranked.place,ranked.tied_count
  )
  insert into public.player_game_results(
    match_game_id,player_id,points,match_points,result_data
  )
  select p_match_game_id,player_id,points,match_points,result_data
  from awards
  on conflict(match_game_id,player_id)
  do update set
    points=excluded.points,
    match_points=excluded.match_points,
    result_data=excluded.result_data;

  update public.match_games
  set status='finished',
      phase_key='game-results',
      phase_started_at=null,
      phase_duration_seconds=null,
      phase_paused_at=null,
      paused_remaining_seconds=null,
      finished_at=now()
  where id=p_match_game_id;

  return jsonb_build_object(
    'match_game_id',p_match_game_id,
    'player_count',v_player_count,
    'match_points_awarded',true,
    'server_scored',true
  );
end;
$$;

create or replace function public.host_advance_match_game(p_match_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_position smallint;
  v_total integer;
  v_next_game public.match_games%rowtype;
begin
  select room_id, current_game_position
  into v_room_id, v_position
  from public.matches
  where id = p_match_id
    and status = 'in_progress'
  for update;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can advance the match';
  end if;

  if not exists (
    select 1 from public.match_games
    where match_id = p_match_id
      and position = v_position
      and status = 'finished'
  ) then
    raise exception 'Finish the current mini-game before advancing';
  end if;

  select count(*) into v_total
  from public.match_games
  where match_id = p_match_id;

  if v_position < v_total then
    update public.matches
    set current_game_position = v_position + 1
    where id = p_match_id;

    select * into v_next_game
    from public.match_games
    where match_id = p_match_id
      and position = v_position + 1;

    return jsonb_build_object(
      'match_finished', false,
      'next_game_id', v_next_game.id,
      'next_game_key', v_next_game.game_key,
      'next_position', v_next_game.position
    );
  end if;

  update public.matches
  set status = 'finished',
      finished_at = now()
  where id = p_match_id;

  update public.rooms
  set status = 'finished'
  where id = v_room_id;

  return jsonb_build_object('match_finished', true);
end;
$$;

revoke all on function public.host_set_room_game_options(uuid, text, jsonb) from public, anon;
revoke all on function public.host_start_match_game(uuid) from public, anon;
revoke all on function public.host_set_game_phase(uuid, text, integer, jsonb, text) from public, anon;
revoke all on function public.host_pause_match_game(uuid, boolean) from public, anon;
revoke all on function public.submit_game_entry(uuid, integer, text, jsonb) from public, anon;
revoke all on function public.host_set_game_secret(uuid, integer, text, jsonb) from public, anon;
revoke all on function public.get_funny_vote_cards(uuid) from public, anon;
grant execute on function public.get_funny_vote_cards(uuid) to authenticated;
revoke all on function public.host_prepare_funny_cards(uuid, integer, text[]) from public, anon;
revoke all on function public.host_reveal_game_round(uuid, integer) from public, anon;
revoke all on function public.host_finish_match_game(uuid, jsonb) from public, anon;
revoke all on function public.host_advance_match_game(uuid) from public, anon;

grant execute on function public.host_set_room_game_options(uuid, text, jsonb) to authenticated;
grant execute on function public.host_start_match_game(uuid) to authenticated;
grant execute on function public.host_set_game_phase(uuid, text, integer, jsonb, text) to authenticated;
grant execute on function public.host_pause_match_game(uuid, boolean) to authenticated;
grant execute on function public.submit_game_entry(uuid, integer, text, jsonb) to authenticated;
grant execute on function public.host_set_game_secret(uuid, integer, text, jsonb) to authenticated;
grant execute on function public.host_prepare_funny_cards(uuid, integer, text[]) to authenticated;
grant execute on function public.host_reveal_game_round(uuid, integer) to authenticated;
grant execute on function public.host_finish_match_game(uuid, jsonb) to authenticated;
grant execute on function public.host_advance_match_game(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'game_entries'
  ) then
    alter publication supabase_realtime add table public.game_entries;
  end if;
end;
$$;


-- ---------------------------------------------------------------------------
-- Private content banks. These tables are not directly readable by clients.
-- Only checked SECURITY DEFINER functions can expose the specific round data.
-- ---------------------------------------------------------------------------

create table if not exists public.draw_word_bank (
  id text primary key,
  answer text not null,
  accepted_answers text[] not null default '{}',
  category text not null,
  difficulty text not null check (difficulty in ('easy','medium','hard')),
  hint text not null
);

create table if not exists public.bluff_fact_bank (
  id text primary key,
  category text not null,
  difficulty text not null check (difficulty in ('easy','medium','hard')),
  question text not null,
  truth text not null,
  explanation text not null
);

create table if not exists public.quiz_answer_bank (
  question_id text primary key,
  correct_option integer not null check (correct_option between 0 and 3),
  explanation text not null
);

alter table public.draw_word_bank enable row level security;
alter table public.bluff_fact_bank enable row level security;
alter table public.quiz_answer_bank enable row level security;
revoke all on public.draw_word_bank, public.bluff_fact_bank, public.quiz_answer_bank from anon, authenticated;

insert into public.draw_word_bank(id,answer,accepted_answers,category,difficulty,hint) values
('DW-001','Кот',array['кот','кошка','котик'],'animals','easy','Домашнее животное'),
('DW-002','Арбуз',array['арбуз'],'food','easy','Летняя ягода'),
('DW-003','Самолёт',array['самолет','самолёт','аэроплан'],'transport','easy','Летает по небу'),
('DW-004','Жираф',array['жираф'],'animals','easy','Животное с длинной шеей'),
('DW-005','Пицца',array['пицца'],'food','easy','Круглое блюдо из теста'),
('DW-006','Зубная фея',array['зубная фея','фея зубов'],'fantasy','medium','Сказочный персонаж'),
('DW-007','Космический корабль',array['космический корабль','ракета','звездолет','звездолёт'],'transport','medium','Летит за пределы Земли'),
('DW-008','Пожарный вертолёт',array['пожарный вертолет','пожарный вертолёт','вертолет пожарный'],'transport','medium','Помогает тушить огонь сверху'),
('DW-009','Парикмахер',array['парикмахер','стилист'],'professions','medium','Работает с причёсками'),
('DW-010','Маяк',array['маяк'],'places','medium','Помогает кораблям у берега'),
('DW-011','Машина времени',array['машина времени'],'fantasy','hard','Позволяет попасть в прошлое или будущее'),
('DW-012','Невидимый человек',array['невидимый человек','человек невидимка','человек-невидимка'],'fantasy','hard','Его нельзя увидеть'),
('DW-013','Путешествие во времени',array['путешествие во времени','путешественник во времени'],'fantasy','hard','Перемещение между эпохами'),
('DW-014','Стиральная машина',array['стиральная машина','стиралка'],'objects','medium','Помогает ухаживать за одеждой'),
('DW-015','Карусель',array['карусель'],'objects','easy','Крутится в парке развлечений'),
('DW-016','Дирижёр',array['дирижер','дирижёр'],'professions','medium','Управляет оркестром'),
('DW-017','Подводная лодка',array['подводная лодка','субмарина'],'transport','medium','Плавает под водой'),
('DW-018','Тень',array['тень'],'concepts','hard','Появляется при свете и преграде'),
('DW-019','Пингвин',array['пингвин'],'animals','easy','Нелетающая птица'),
('DW-020','Фотограф',array['фотограф'],'professions','easy','Запечатлевает моменты'),
('DW-021','Воздушный шар',array['воздушный шар','шарик'],'objects','easy','Может подниматься в воздух'),
('DW-022','Гравитация',array['гравитация','сила тяжести'],'concepts','hard','Притягивает предметы к планете'),
('DW-023','Робот-пылесос',array['робот пылесос','робот-пылесос','пылесос робот'],'objects','medium','Убирает пол самостоятельно'),
('DW-024','Цунами',array['цунами','гигантская волна'],'concepts','hard','Огромная волна у побережья'),
('DW-025','Слон',array['слон'],'animals','easy','Большое животное с хоботом'),
('DW-026','Мороженое',array['мороженое','эскимо'],'food','easy','Холодный десерт'),
('DW-027','Лифт',array['лифт'],'objects','medium','Перевозит людей между этажами'),
('DW-028','Полярное сияние',array['полярное сияние','северное сияние'],'concepts','hard','Цветное свечение в небе'),
('DW-029','Свадебный торт',array['свадебный торт','торт на свадьбу'],'food','medium','Главный десерт торжества'),
('DW-030','Детектив',array['детектив','сыщик'],'professions','medium','Раскрывает загадочные дела')
on conflict (id) do update set
 answer=excluded.answer, accepted_answers=excluded.accepted_answers,
 category=excluded.category, difficulty=excluded.difficulty, hint=excluded.hint;

insert into public.bluff_fact_bank(id,category,difficulty,question,truth,explanation) values
('BF-001','nature','easy','Почему у осьминога три сердца?','Два сердца перекачивают кровь к жабрам, а третье — к остальным органам.','Кровообращение осьминога устроено необычно: два жаберных сердца и одно системное.'),
('BF-002','space','medium','Почему на Венере день длиннее года?','Венера очень медленно вращается вокруг своей оси: один оборот занимает больше времени, чем оборот вокруг Солнца.','Солнечный год Венеры короче её звёздных суток.'),
('BF-003','animals','medium','Почему помёт вомбата имеет форму кубиков?','Форма возникает из-за неодинаковой эластичности разных участков кишечника.','Кишечник формирует плотные кубические фрагменты, которые не скатываются с камней и брёвен.'),
('BF-004','animals','easy','Откуда фламинго получают розовый цвет?','Из пигментов каротиноидов, которые содержатся в их пище.','Красящие вещества из рачков и водорослей накапливаются в перьях.'),
('BF-005','animals','medium','Почему вороны узнают людей, которые однажды их потревожили?','Они способны запоминать человеческие лица и связывать их с опасностью.','Эксперименты показали, что вороны могут распознавать и помнить лица.'),
('BF-006','plants','easy','Почему банан с точки зрения ботаники считается ягодой?','Потому что он развивается из одной завязи цветка и имеет мякоть с семенами.','В ботанике ягода определяется строением плода, а не бытовым размером.'),
('BF-007','animals','medium','Почему выдры иногда держатся за лапы во сне?','Так они могут не уплыть друг от друга во время отдыха на воде.','Некоторые морские выдры держатся лапами или заворачиваются в водоросли.'),
('BF-008','space','hard','Почему следы астронавтов на Луне могут сохраняться очень долго?','На Луне почти нет ветра и жидкой воды, которые могли бы быстро размыть следы.','Без земной погоды следы могут оставаться нетронутыми очень долго, хотя микрометеориты постепенно меняют поверхность.'),
('BF-009','nature','medium','Почему молния иногда кажется зигзагообразной?','Электрический разряд проходит по разветвлённым каналам с наименьшим сопротивлением воздуха.','Путь разряда ветвится и состоит из множества коротких участков.'),
('BF-010','animals','hard','Как акулы находят электрические сигналы других животных?','У них есть специальные чувствительные органы — ампулы Лоренцини.','Эти органы воспринимают слабые электрические поля в воде.'),
('BF-011','space','medium','Почему на Марсе закаты могут быть голубоватыми около Солнца?','Пыль в атмосфере Марса рассеивает свет иначе, чем земная атмосфера.','Мелкая марсианская пыль создаёт необычное рассеяние света.'),
('BF-012','human-body','easy','Почему пальцы сморщиваются после долгого пребывания в воде?','Это активная реакция нервной системы, которая меняет тонус сосудов кожи.','Сморщивание связано с работой вегетативной нервной системы и может улучшать хватание мокрых предметов.')
on conflict (id) do update set
 category=excluded.category, difficulty=excluded.difficulty, question=excluded.question,
 truth=excluded.truth, explanation=excluded.explanation;

insert into public.quiz_answer_bank(question_id,correct_option,explanation) values
('QZ-001',1,'Плотная атмосфера Венеры удерживает тепло благодаря сильному парниковому эффекту.'),
('QZ-002',1,'У осьминога два сердца обслуживают жабры, а третье снабжает остальные органы.'),
('QZ-003',2,'Au происходит от латинского названия золота — aurum.'),
('QZ-004',3,'Тихий океан занимает крупнейшую площадь среди океанов Земли.'),
('QZ-005',0,'При фотосинтезе растения преобразуют энергию света в химическую энергию.'),
('QZ-006',1,'Полуостров Италия имеет характерные очертания сапога.'),
('QZ-007',2,'Клавиши фортепиано приводят в движение молоточки, ударяющие по струнам.'),
('QZ-008',1,'Ось вращения Урана сильно наклонена относительно плоскости его орбиты.'),
('QZ-009',2,'На доске 8 рядов и 8 столбцов: всего 64 клетки.'),
('QZ-010',2,'Константинополь был столицей Восточной Римской, позднее Византийской империи.'),
('QZ-011',1,'Ртуть остаётся жидкой при обычной комнатной температуре.'),
('QZ-012',1,'Роман Михаила Булгакова создавался в 1928–1940 годах.'),
('QZ-013',0,'Микология изучает грибы.'),
('QZ-014',1,'Прямой угол равен 90 градусам.'),
('QZ-015',1,'Озеро Байкал — самое глубокое пресноводное озеро.'),
('QZ-016',2,'Бедренная кость — самая длинная и одна из самых прочных костей человека.'),
('QZ-017',1,'Солнечная система находится в галактике Млечный Путь.'),
('QZ-018',1,'«Звёздная ночь» написана Винсентом ван Гогом в 1889 году.'),
('QZ-019',2,'Электрическое сопротивление измеряется в омах.'),
('QZ-020',2,'Около 78% сухого воздуха составляет азот.'),
('QZ-021',0,'Канал молнии может нагреваться примерно до 30 000 °C — значительно горячее видимой поверхности Солнца.'),
('QZ-022',1,'У акул хрящевой скелет, а не костный.'),
('QZ-023',0,'Венера вращается ретроградно — в противоположном направлении относительно большинства планет.'),
('QZ-024',0,'Пчела собирает нектар с цветов.'),
('QZ-025',2,'Под действием тепла лёд переходит из твёрдого состояния в жидкое — тает.'),
('QZ-026',0,'Последовательность повторяет два красных кружка и один синий: следующим будет красный.'),
('QZ-027',2,'Африканский слон — самое крупное наземное млекопитающее.'),
('QZ-028',1,'12 × 12 = 144, поэтому квадратный корень равен 12.'),
('QZ-029',0,'Кленовый лист — центральный символ флага Канады.'),
('QZ-030',2,'Основная часть озонового слоя расположена в стратосфере.'),
('QZ-031',3,'Под действием ультрафиолета в коже синтезируется витамин D.'),
('QZ-032',1,'Сена протекает через Париж.'),
('QZ-033',1,'Утконос относится к яйцекладущим млекопитающим — однопроходным.'),
('QZ-034',0,'Формула воды — H₂O: две части водорода и одна часть кислорода.'),
('QZ-035',2,'Столица Японии — Токио.'),
('QZ-036',1,'В стандартном футбольном матче на поле у каждой команды по 11 игроков.'),
('QZ-037',0,'Юпитер — крупнейшая планета Солнечной системы.'),
('QZ-038',2,'Луна — естественный спутник Земли.'),
('QZ-039',3,'Сумма внутренних углов треугольника на плоскости равна 180 градусам.'),
('QZ-040',1,'Сатурн знаменит своей заметной системой колец.'),
('QZ-041',0,'У Луны есть крайне разреженная экзосфера, но нет плотной атмосферы как у Земли.'),
('QZ-042',1,'Белый цвет молока связан главным образом с рассеянием света жировыми каплями и белками, а не с растворённым сахаром.'),
('QZ-043',1,'Утконосы и ехидны — млекопитающие, которые откладывают яйца.'),
('QZ-044',2,'Радуга часто появляется, когда солнечный свет преломляется и отражается в каплях дождя.'),
('QZ-045',0,'Цвета чередуются синий, зелёный, синий, зелёный — следующим снова будет синий.'),
('QZ-046',1,'Из хлеба, сыра и нагрева можно приготовить горячий бутерброд с сыром.')
on conflict (question_id) do update set
 correct_option=excluded.correct_option, explanation=excluded.explanation;

create table if not exists public.adult_funny_prompts (
  id text primary key,
  category text not null,
  difficulty text not null check (difficulty in ('easy','medium','hard')),
  question text not null,
  decoys text[] not null check (cardinality(decoys) between 4 and 5)
);

create table if not exists public.adult_what_scenarios (
  id text primary key,
  category text not null,
  situation text not null,
  options text[] not null check (cardinality(options) = 4)
);

alter table public.adult_funny_prompts enable row level security;
alter table public.adult_what_scenarios enable row level security;
revoke all on public.adult_funny_prompts, public.adult_what_scenarios from anon, authenticated;

insert into public.adult_funny_prompts(id,category,difficulty,question,decoys) values
('FA-009','relationships','hard','Что самое неловкое можно услышать после романтического вечера?',array['Ты хорошо целуешься, как для человека с таким плейлистом.','Кажется, мы забыли выключить режим демонстрации экрана.','Моя мама уже выбрала нам шторы.','Давай обсудим это на семейном собрании.']),
('FA-011','friends-party','medium','Самая подозрительная фраза в групповом чате в три часа ночи?',array['Я всё объясню, но сначала удалите переписку.','Кто-нибудь знает, где теперь живёт наш знакомый?','Это была не моя идея, но я поддержал.','У меня есть план, и он почти законный.']),
('FA-017','adult-life','medium','Какой самый честный статус можно поставить в приложении для знакомств?',array['Ищу человека, который тоже не знает, что делает.','Могу приготовить ужин, но не обещаю, что он съедобный.','Внешне взрослый, внутри обновление не установилось.','Сначала кофе, потом совместная ипотека. Шучу. Почти.']),
('FA-023','embarrassing','medium','Что хуже всего услышать от соседа за тонкой стеной?',array['Мы тоже слышали, как ты репетировал разговор с курьером.','У вас там всё хорошо? Стены слегка волнуются.','Передайте, пожалуйста, соль. И чуть-чуть тишины.','Ваш будильник теперь и наш будильник.'])
on conflict (id) do update set category=excluded.category,difficulty=excluded.difficulty,question=excluded.question,decoys=excluded.decoys;

insert into public.adult_what_scenarios(id,category,situation,options) values
('WW-006','friends','Компания предлагает спонтанно отправиться в поездку ночью. Твой выбор?',array['Собираю вещи за пять минут','Сначала проверю маршрут и бюджет','Соглашусь, но буду жаловаться всю дорогу','Предложу ехать утром, но всё равно поеду']),
('WW-013','adult-life','За неделю до зарплаты пришли сразу три счета. Что делаешь?',array['Открываю банковское приложение одним глазом','Пересматриваю бюджет и режу лишнее','Пишу друзьям: «у кого есть промокод на жизнь?»','Делаю вид, что уведомление мне приснилось']),
('WW-014','work','Начальник пишет в общий чат: «Нужно срочно созвониться». Твои действия?',array['Спокойно уточняю тему и повестку','Молча закрываю все лишние вкладки','Готовлюсь к худшему и завариваю чай','Проверяю, не отправил ли я что-нибудь странное']),
('WW-015','relationships','На свидании вы оба одновременно говорите: «Кажется, мы не ищем серьёзных отношений». Что дальше?',array['Смеюсь и предлагаю просто хорошо провести вечер','Честно обсуждаю ожидания','Предлагаю заказать десерт и не торопиться','Начинаю рассказывать историю про своего кота']),
('WW-016','friends','Друг просит одолжить денег и обещает вернуть «точно до понедельника», но это уже третий понедельник. Что ответишь?',array['Спрошу конкретную дату и договорюсь о плане','Скажу, что больше не одалживаю','Пошучу, что теперь беру проценты кофе','Сначала проверю, не должен ли я ему сам']),
('WW-017','adult-life','Ты случайно увидел итоговую сумму за доставку еды за месяц. Твоя реакция?',array['Удаляю приложение на сутки','Считаю, сколько продуктов мог бы купить','Называю это инвестициями в спокойствие','Ставлю лимит и начинаю готовить дома']),
('WW-018','work','На корпоративе коллега предлагает обсудить рабочий вопрос прямо во время танца. Что делаешь?',array['Говорю, что вернусь к этому завтра','Объясняю задачу прямо под музыку','Передаю вопрос диджею','Ухожу танцевать в другую часть зала']),
('WW-019','relationships','В два часа ночи приходит сообщение: «Не спишь?». Как поступишь?',array['Отвечу утром, когда проснусь','Спрошу, всё ли в порядке','Отключу уведомления и продолжу спать','Сначала посмотрю, кто именно написал']),
('WW-020','adult-life','Тебе предлагают отпуск мечты, но нужно закончить несколько дел до вылета. Что выберешь?',array['Составлю список и закрою всё заранее','Возьму часть работы с собой','Попрошу перенести отпуск','Соберу вещи и буду решать по пути'])
on conflict (id) do update set category=excluded.category,situation=excluded.situation,options=excluded.options;

create or replace function public.game_text_is_clean(p_text text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $text_filter$
  select coalesce(p_text,'') !~* (
    '(^|[^а-яёa-z0-9])' ||
    '(бля(д[ьи]?|т[ьи]?)?|сука|сучк[аеиу]|хуй|хуя|хуе|хуи|хую|' ||
    'пизд[а-яёa-z0-9]*|[её]б[а-яёa-z0-9]*|уеб[а-яёa-z0-9]*|' ||
    'долбо[а-яёa-z0-9]*|мудил[а-яёa-z0-9]*|нахуй|нахуя|нахер|похуй|' ||
    'хер[а-яёa-z0-9]*|fuck[а-яёa-z0-9]*|shit[а-яёa-z0-9]*|' ||
    'bitch[а-яёa-z0-9]*|asshole[а-яёa-z0-9]*|motherfucker[а-яёa-z0-9]*)' ||
    '([^а-яёa-z0-9]|$)'
  )
$text_filter$;

revoke all on function public.game_text_is_clean(text) from public, anon;
grant execute on function public.game_text_is_clean(text) to authenticated;

create or replace function public.host_prepare_draw_word_options(
  p_match_game_id uuid,
  p_round_no integer,
  p_difficulty text
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_ids text[];
  v_used_ids text[];
begin
  select m.room_id,
         array(
           select jsonb_array_elements_text(
             coalesce(mg.public_state -> 'used_content_ids','[]'::jsonb)
           )
         )
  into v_room_id,v_used_ids
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='draw-guess'
    and mg.phase_key in ('setup','word-selection')
    and mg.status in ('active','waiting');
  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only HOST can prepare drawing prompts';
  end if;
  select array_agg(id) into v_ids
  from (
    select id from public.draw_word_bank
    where difficulty=p_difficulty
      and not (id=any(coalesce(v_used_ids,'{}'::text[])))
    order by random() limit 3
  ) selected;

  -- If this difficulty has fewer than three unused words, fill from the
  -- remaining bank without repeating anything already played in this match.
  if coalesce(array_length(v_ids,1),0) < 3 then
    select array_agg(id) into v_ids
    from (
      select id from public.draw_word_bank
      where not (id=any(coalesce(v_used_ids,'{}'::text[])))
      order by random() limit 3
    ) selected;
  end if;
  if coalesce(array_length(v_ids,1),0) < 3 then
    raise exception 'Not enough unused drawing prompts remain for this match';
  end if;
  update public.match_games
  set public_state=jsonb_set(public_state,'{word_option_ids}',to_jsonb(v_ids),true)
  where id=p_match_game_id;
  return jsonb_build_object('word_option_ids',to_jsonb(v_ids));
end;
$$;

create or replace function public.host_auto_select_artist_word(
  p_match_game_id uuid,
  p_round_no integer,
  p_allow_early boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room uuid;
  v_artist uuid;
  v_word_id text;
  v_word jsonb;
  v_phase_started_at timestamptz;
  v_phase_duration integer;
  v_phase_paused_at timestamptz;
begin
  select m.room_id,(mg.public_state ->> 'artist_player_id')::uuid,
         mg.phase_started_at,mg.phase_duration_seconds,mg.phase_paused_at,
         case
           when jsonb_typeof(mg.public_state -> 'word_option_ids')='array'
             and jsonb_array_length(mg.public_state -> 'word_option_ids') > 0
           then mg.public_state -> 'word_option_ids' ->>
             floor(random() * jsonb_array_length(mg.public_state -> 'word_option_ids'))::integer
           else null
         end
  into v_room,v_artist,v_phase_started_at,v_phase_duration,v_phase_paused_at,v_word_id
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='draw-guess'
    and mg.phase_key='word-selection'
    and mg.status='active'
  for update of mg;
  if not found or not public.is_room_host(v_room) then
    raise exception 'Only HOST can auto-select the drawing prompt';
  end if;

  if v_phase_paused_at is not null then
    raise exception 'Cannot skip drawing word selection while the game is paused';
  end if;
  if not coalesce(p_allow_early,false)
     and (
       v_phase_started_at is null
       or v_phase_duration is null
       or clock_timestamp() < v_phase_started_at + make_interval(secs => v_phase_duration)
     ) then
    raise exception 'Drawing word selection has not timed out';
  end if;

  if exists (
    select 1 from public.game_entries
    where match_game_id=p_match_game_id and round_no=p_round_no
      and player_id=v_artist and entry_key='secret-word'
  ) then
    return jsonb_build_object('already_selected',true);
  end if;

  select jsonb_build_object(
    'answer',answer,
    'accepted_answers',to_jsonb(accepted_answers),
    'hint',hint,
    'word_id',id
  ) into v_word
  from public.draw_word_bank where id=v_word_id;
  if v_word is null then raise exception 'No drawing prompt available'; end if;

  insert into public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
  values(p_match_game_id,p_round_no,v_artist,'secret-word',v_word);

  update public.match_games
  set public_state=public_state || jsonb_build_object(
    'word_ready',true,
    'word_auto_selected',true,
    'used_content_ids',coalesce(public_state -> 'used_content_ids','[]'::jsonb)
      || jsonb_build_array(v_word_id)
  )
  where id=p_match_game_id;

  return jsonb_build_object('selected',true);
end;
$$;

create or replace function public.host_auto_select_hero_choice(
  p_match_game_id uuid,
  p_round_no integer,
  p_allow_early boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $auto_hero$
declare
  v_room uuid;
  v_hero uuid;
  v_options jsonb;
  v_choice integer;
  v_phase_started_at timestamptz;
  v_phase_duration integer;
  v_phase_paused_at timestamptz;
begin
  select m.room_id,
         (mg.public_state ->> 'hero_player_id')::uuid,
         mg.public_state -> 'options',
         mg.phase_started_at,
         mg.phase_duration_seconds,
         mg.phase_paused_at
  into v_room,v_hero,v_options,v_phase_started_at,v_phase_duration,v_phase_paused_at
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='what-would-you-do'
    and mg.phase_key='hero-choice'
    and mg.status='active'
  for update of mg;

  if not found or not public.is_room_host(v_room) then
    raise exception 'Only HOST can auto-select the hero answer';
  end if;

  if v_phase_paused_at is not null then
    raise exception 'Cannot skip hero choice while the game is paused';
  end if;
  if not coalesce(p_allow_early,false)
     and (
       v_phase_started_at is null
       or v_phase_duration is null
       or clock_timestamp() < v_phase_started_at + make_interval(secs => v_phase_duration)
     ) then
    raise exception 'Hero selection has not timed out';
  end if;

  if exists (
    select 1 from public.game_entries
    where match_game_id=p_match_game_id
      and round_no=p_round_no
      and player_id=v_hero
      and entry_key='hero-choice'
  ) then
    return jsonb_build_object('already_selected',true);
  end if;

  if v_hero is null or coalesce(jsonb_typeof(v_options),'')<>'array'
     or coalesce(jsonb_array_length(v_options),0)<1 then
    raise exception 'Hero choices are unavailable';
  end if;

  v_choice := floor(random()*jsonb_array_length(v_options))::integer;

  insert into public.game_entries(
    match_game_id,round_no,player_id,entry_key,payload
  )
  values(
    p_match_game_id,p_round_no,v_hero,'hero-choice',
    jsonb_build_object('choice',v_choice,'auto_selected',true)
  )
  on conflict(match_game_id,round_no,player_id,entry_key) do nothing;

  update public.match_games
  set public_state=public_state || jsonb_build_object(
    'hero_choice_submitted',true,
    'hero_choice_auto_selected',true
  )
  where id=p_match_game_id;

  return jsonb_build_object('selected',true,'auto_selected',true);
end;
$auto_hero$;

create or replace function public.get_artist_draw_word_options(p_match_game_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_artist uuid;
  v_room uuid;
  v_ids text[];
  v_result jsonb;
begin
  select m.room_id,(mg.public_state ->> 'artist_player_id')::uuid,
         array(select jsonb_array_elements_text(mg.public_state -> 'word_option_ids'))
  into v_room,v_artist,v_ids
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='draw-guess' and mg.phase_key='word-selection';
  if not found then raise exception 'Drawing word selection is unavailable'; end if;
  if not exists(select 1 from public.players p where p.room_id=v_room and p.id=v_artist and p.user_id=auth.uid()) then
    raise exception 'Only the current artist can view word options';
  end if;
  select jsonb_agg(jsonb_build_object('id',id,'answer',answer,'difficulty',difficulty))
  into v_result
  from public.draw_word_bank where id=any(v_ids);
  return coalesce(v_result,'[]'::jsonb);
end;
$$;

create or replace function public.host_prepare_bluff_fact(
  p_match_game_id uuid,
  p_round_no integer,
  p_fact_id text
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room uuid;
  v_secret jsonb;
begin
  select m.room_id into v_room from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='bluff-master';
  if not found or not public.is_room_host(v_room) then raise exception 'Only HOST can prepare the fact'; end if;
  select jsonb_build_object('truth',truth,'explanation',explanation)
  into v_secret from public.bluff_fact_bank where id=p_fact_id;
  if v_secret is null then raise exception 'Unknown bluff fact'; end if;
  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'bluff-fact',v_secret)
  on conflict(match_game_id,round_no,secret_key) do update set payload=excluded.payload;
end;
$$;

create or replace function public.host_reveal_bluff_story(
  p_match_game_id uuid,
  p_round_no integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room_id uuid;
  v_storyteller_id uuid;
  v_story text;
begin
  select m.room_id,(mg.public_state ->> 'storyteller_player_id')::uuid
  into v_room_id,v_storyteller_id
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='bluff-master'
    and mg.phase_key='story'
    and mg.status='active';

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only HOST can reveal the storyteller entry';
  end if;

  select payload ->> 'text' into v_story
  from public.game_entries
  where match_game_id=p_match_game_id
    and round_no=p_round_no
    and player_id=v_storyteller_id
    and entry_key='story';

  if v_story is null then
    raise exception 'The storyteller has not submitted a story';
  end if;

  update public.game_entries
  set is_revealed=true,updated_at=now()
  where match_game_id=p_match_game_id
    and round_no=p_round_no
    and player_id=v_storyteller_id
    and entry_key='story';

  update public.match_games
  set public_state=public_state || jsonb_build_object('story_text',v_story)
  where id=p_match_game_id;

  return jsonb_build_object('story_revealed',true);
end;
$$;

create or replace function public.host_prepare_quiz_secret(
  p_match_game_id uuid,
  p_round_no integer,
  p_question_id text
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room uuid;
  v_secret jsonb;
begin
  select m.room_id into v_room from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='quiz-chaos';
  if not found or not public.is_room_host(v_room) then raise exception 'Only HOST can prepare the quiz answer'; end if;
  select jsonb_build_object('correct_option',correct_option,'explanation',explanation)
  into v_secret from public.quiz_answer_bank where question_id=p_question_id;
  if v_secret is null then raise exception 'Unknown quiz question'; end if;
  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'quiz-answer',v_secret)
  on conflict(match_game_id,round_no,secret_key) do update set payload=excluded.payload;
end;
$$;

create or replace function public.host_show_draw_hint(p_match_game_id uuid, p_round_no integer)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_room uuid;
  v_settings jsonb;
  v_started timestamptz;
  v_duration integer;
  v_paused timestamptz;
  v_artist uuid;
  v_hint text;
begin
  select m.room_id,r.settings,mg.phase_started_at,mg.phase_duration_seconds,mg.phase_paused_at,
         (mg.public_state ->> 'artist_player_id')::uuid
  into v_room,v_settings,v_started,v_duration,v_paused,v_artist
  from public.match_games mg join public.matches m on m.id=mg.match_id
  join public.rooms r on r.id=m.room_id
  where mg.id=p_match_game_id and mg.game_key='draw-guess' and mg.phase_key='drawing-guessing'
    and mg.status='active';
  if not found or not public.is_room_host(v_room) then raise exception 'Only HOST can reveal a hint'; end if;
  if coalesce((v_settings -> 'game_options' ->> 'draw_hints')::boolean,false)=false then
    raise exception 'Hints are disabled for this match';
  end if;
  if v_paused is not null then return jsonb_build_object('shown',false,'paused',true); end if;
  if v_started is null or v_duration is null or clock_timestamp() < v_started + make_interval(secs => v_duration / 2.0) then
    return jsonb_build_object('shown',false,'too_early',true);
  end if;
  select payload ->> 'hint' into v_hint from public.game_entries
  where match_game_id=p_match_game_id and round_no=p_round_no and player_id=v_artist and entry_key='secret-word';
  if v_hint is null then raise exception 'Drawing hint is unavailable'; end if;
  update public.match_games
  set public_state=public_state || jsonb_build_object('hint_shown',true,'hint_text',v_hint)
  where id=p_match_game_id;
  return jsonb_build_object('shown',true,'hint',v_hint);
end;
$$;

create or replace function public.host_pick_adult_funny_prompt(
  p_match_game_id uuid,
  p_round_no integer,
  p_category text,
  p_used_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $adult_funny$
declare
  v_room uuid;
  v_prompt public.adult_funny_prompts%rowtype;
  v_payload jsonb;
begin
  select m.room_id into v_room
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  join public.rooms r on r.id=m.room_id
  where mg.id=p_match_game_id
    and mg.game_key='funny-answers'
    and mg.phase_key='category-selection'
    and mg.status='active'
    and r.settings ->> 'content_mode'='18plus';

  if not found or not public.is_room_host(v_room) then
    raise exception 'Adult prompts are available only to HOST in an 18+ room';
  end if;

  select * into v_prompt
  from public.adult_funny_prompts
  where category=p_category
    and not (id=any(coalesce(p_used_ids,'{}'::text[])))
  order by random() limit 1;

  if not found then
    select * into v_prompt
    from public.adult_funny_prompts
    where not (id=any(coalesce(p_used_ids,'{}'::text[])))
    order by random() limit 1;
  end if;

  if not found then return jsonb_build_object('available',false); end if;

  v_payload := jsonb_build_object(
    'id',v_prompt.id,'category',v_prompt.category,'difficulty',v_prompt.difficulty,
    'question',v_prompt.question,'decoys',to_jsonb(v_prompt.decoys)
  );

  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'funny-prompt',v_payload)
  on conflict(match_game_id,round_no,secret_key) do update set payload=excluded.payload;

  return v_payload - 'decoys';
end;
$adult_funny$;

create or replace function public.host_pick_adult_what_scenario(
  p_match_game_id uuid,
  p_used_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $adult_what$
declare
  v_room uuid;
  v_scenario public.adult_what_scenarios%rowtype;
begin
  select m.room_id into v_room
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  join public.rooms r on r.id=m.room_id
  where mg.id=p_match_game_id
    and mg.game_key='what-would-you-do'
    and mg.phase_key in ('setup','round-results')
    and mg.status in ('active','revealing')
    and r.settings ->> 'content_mode'='18plus';

  if not found or not public.is_room_host(v_room) then
    raise exception 'Adult scenarios are available only to HOST in an 18+ room';
  end if;

  select * into v_scenario
  from public.adult_what_scenarios
  where not (id=any(coalesce(p_used_ids,'{}'::text[])))
  order by random() limit 1;

  if not found then return jsonb_build_object('available',false); end if;

  return jsonb_build_object(
    'id',v_scenario.id,'category',v_scenario.category,
    'situation',v_scenario.situation,'options',to_jsonb(v_scenario.options)
  );
end;
$adult_what$;

create or replace function public.host_pick_funny_prompt(
  p_match_game_id uuid, p_round_no integer, p_category text, p_used_ids text[] default '{}'
)
returns jsonb language plpgsql security definer
set search_path = public, auth, pg_temp
as $funny_prompt$
declare
  v_room uuid;
  v_prompt public.funny_prompt_bank%rowtype;
  v_payload jsonb;
begin
  if p_round_no is null or p_round_no not between 1 and 100 then raise exception 'Invalid round number'; end if;
  select m.room_id into v_room
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='funny-answers'
    and mg.phase_key='category-selection' and mg.status='active';
  if not found or not public.is_room_host(v_room) then
    raise exception 'Only HOST can pick a Funny Answers prompt';
  end if;

  select * into v_prompt from public.funny_prompt_bank
  where category=p_category and not (id=any(coalesce(p_used_ids,'{}'::text[])))
  order by random() limit 1;
  if not found then
    select * into v_prompt from public.funny_prompt_bank
    where not (id=any(coalesce(p_used_ids,'{}'::text[])))
    order by random() limit 1;
  end if;
  if not found then
    select * into v_prompt from public.funny_prompt_bank order by random() limit 1;
  end if;
  if not found then raise exception 'Funny Answers prompt bank is empty'; end if;

  v_payload := jsonb_build_object(
    'id',v_prompt.id,'category',v_prompt.category,'difficulty',v_prompt.difficulty,
    'question',v_prompt.question,'decoys',to_jsonb(v_prompt.decoys)
  );
  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'funny-prompt',v_payload)
  on conflict(match_game_id,round_no,secret_key) do update set payload=excluded.payload;
  return v_payload - 'decoys';
end;
$funny_prompt$;



-- All participants receive one shared reaction schedule for each round.
-- It is stored privately and returned only through this membership-checked RPC.
create or replace function public.get_reaction_schedule(
  p_match_game_id uuid,
  p_round_no integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $reaction_schedule$
declare
  v_room uuid;
  v_started_at timestamptz;
  v_schedule jsonb;
  v_delay_ms integer;
  v_false_delay_ms integer;
  v_signal_at timestamptz;
  v_false_at timestamptz;
begin
  if p_round_no is null or p_round_no not between 1 and 100 then
    raise exception 'Invalid reaction round';
  end if;

  select m.room_id, mg.phase_started_at
  into v_room, v_started_at
  from public.match_games mg
  join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='reaction-battle'
    and mg.phase_key='signal'
    and mg.status='active'
    and m.status='in_progress'
    and (mg.public_state ->> 'round_no')::integer=p_round_no
    and mg.phase_paused_at is null
  for update of mg;

  if not found or v_started_at is null then
    raise exception 'Reaction round is not active';
  end if;

  if not exists (
    select 1 from public.players
    where room_id=v_room
      and user_id=auth.uid()
      and is_connected
  ) then
    raise exception 'Only connected players can receive the reaction schedule';
  end if;

  select payload into v_schedule
  from public.game_secrets
  where match_game_id=p_match_game_id
    and round_no=p_round_no
    and secret_key='reaction-schedule';

  if v_schedule is null
     or (v_schedule ->> 'phase_started_at')::timestamptz <> v_started_at then
    v_delay_ms := 1600 + floor(random()*2400)::integer;
    v_false_delay_ms := null;
    if random() < 0.28 then
      v_false_delay_ms := 400 + floor(random()*greatest(1,v_delay_ms-900))::integer;
    end if;

    v_signal_at := v_started_at + make_interval(secs => v_delay_ms::numeric / 1000);
    v_false_at := case
      when v_false_delay_ms is null then null
      else v_started_at + make_interval(secs => v_false_delay_ms::numeric / 1000)
    end;

    v_schedule := jsonb_build_object(
      'phase_started_at',v_started_at,
      'signal_at',v_signal_at,
      'false_cue_at',v_false_at
    );

    insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
    values(p_match_game_id,p_round_no,'reaction-schedule',v_schedule)
    on conflict(match_game_id,round_no,secret_key)
    do update set payload=excluded.payload;
  end if;

  return v_schedule || jsonb_build_object('server_now',clock_timestamp());
end;
$reaction_schedule$;

revoke all on function public.get_reaction_schedule(uuid,integer) from public,anon;
grant execute on function public.get_reaction_schedule(uuid,integer) to authenticated;

revoke all on function public.host_prepare_draw_word_options(uuid,integer,text) from public,anon;
revoke all on function public.host_auto_select_artist_word(uuid,integer,boolean) from public,anon;
grant execute on function public.host_auto_select_artist_word(uuid,integer,boolean) to authenticated;
revoke all on function public.host_auto_select_hero_choice(uuid,integer,boolean) from public,anon;
grant execute on function public.host_auto_select_hero_choice(uuid,integer,boolean) to authenticated;
revoke all on function public.get_artist_draw_word_options(uuid) from public,anon;
revoke all on function public.host_prepare_bluff_fact(uuid,integer,text) from public,anon;
revoke all on function public.host_reveal_bluff_story(uuid,integer) from public,anon;
revoke all on function public.host_prepare_quiz_secret(uuid,integer,text) from public,anon;
revoke all on function public.host_show_draw_hint(uuid,integer) from public,anon;
grant execute on function public.host_prepare_draw_word_options(uuid,integer,text) to authenticated;
grant execute on function public.get_artist_draw_word_options(uuid) to authenticated;
grant execute on function public.host_prepare_bluff_fact(uuid,integer,text) to authenticated;
grant execute on function public.host_reveal_bluff_story(uuid,integer) to authenticated;
grant execute on function public.host_prepare_quiz_secret(uuid,integer,text) to authenticated;
grant execute on function public.host_show_draw_hint(uuid,integer) to authenticated;
revoke all on function public.host_pick_funny_prompt(uuid,integer,text,text[]) from public,anon;
grant execute on function public.host_pick_funny_prompt(uuid,integer,text,text[]) to authenticated;
revoke all on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) from public,anon;
revoke all on function public.host_pick_adult_what_scenario(uuid,text[]) from public,anon;
grant execute on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) to authenticated;
grant execute on function public.host_pick_adult_what_scenario(uuid,text[]) to authenticated;


-- ==================== 202612120006_reliable_player_presence.sql ====================

-- KOPAY GAMES — reliable stale-player presence
-- Apply after 202612120005_game_runtime.sql.
-- A closed browser tab cannot reliably complete an HTTP request, so pagehide
-- sends a best-effort leave_room call and this heartbeat expires missed exits.

create or replace function public.heartbeat_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_updated boolean := false;
begin
  -- Authorize the caller before touching presence for any other participant.
  if not exists (
    select 1
    from public.rooms
    where id = p_room_id and host_user_id = auth.uid()
  ) and not exists (
    select 1
    from public.players
    where room_id = p_room_id and user_id = auth.uid()
  ) then
    raise exception 'You are not connected to this room';
  end if;

  -- A heartbeat from either the HOST or an active player also expires players
  -- whose last heartbeat is older than 90 seconds.
  update public.players
  set is_connected = false,
      is_ready = false
  where room_id = p_room_id
    and user_id <> auth.uid()
    and is_connected = true
    and last_seen_at < now() - interval '90 seconds';

  update public.rooms
  set host_last_seen_at = now()
  where id = p_room_id
    and host_user_id = auth.uid();
  v_updated := found;

  update public.players
  set is_connected = true,
      last_seen_at = now()
  where room_id = p_room_id
    and user_id = auth.uid();

  if found then
    v_updated := true;
  end if;

  if not v_updated then
    raise exception 'You are not connected to this room';
  end if;
end;
$$;

revoke all on function public.heartbeat_room(uuid) from public, anon;
grant execute on function public.heartbeat_room(uuid) to authenticated;


-- Closing a room also clears the visible presence flags for its players.
-- Player rows and all historical match/vote/result data remain untouched.
create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and host_user_id = auth.uid()
    and status <> 'closed';

  if not found then
    raise exception 'Only the host can close this room or it is already closed';
  end if;

  update public.players
  set is_connected = false,
      is_ready = false
  where room_id = p_room_id;
end;
$$;

revoke all on function public.close_room(uuid) from public, anon;
grant execute on function public.close_room(uuid) to authenticated;

-- Repair stale online flags left behind in rooms that were already closed.
-- This only changes presence/readiness flags; no player, match, vote, or result
-- rows are deleted or rewritten.
update public.players p
set is_connected = false,
    is_ready = false
from public.rooms r
where r.id = p.room_id
  and r.status = 'closed'
  and (p.is_connected = true or p.is_ready = true);

