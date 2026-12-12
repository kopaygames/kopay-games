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
