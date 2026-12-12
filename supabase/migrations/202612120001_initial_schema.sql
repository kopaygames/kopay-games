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
