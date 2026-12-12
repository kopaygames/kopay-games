-- KOPAY GAMES v0.3 — shared runtime for all six mini-games.
-- Apply after migrations 001, 002 and 003.
-- All player writes go through SECURITY DEFINER RPCs. Private entries stay
-- private until the HOST reveals the corresponding round.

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
  secret_key text not null check (secret_key in ('quiz-answer')),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  unique (match_game_id, round_no, secret_key)
);

create index if not exists game_secrets_match_round_idx
  on public.game_secrets(match_game_id, round_no);

alter table public.game_secrets
  drop constraint if exists game_secrets_secret_key_check;
alter table public.game_secrets
  add constraint game_secrets_secret_key_check
  check (secret_key in ('quiz-answer','bluff-fact','funny-cards','funny-prompt'));

alter table public.game_entries enable row level security;
alter table public.game_secrets enable row level security;

drop policy if exists "players read own or revealed game entries" on public.game_entries;
create policy "players read own or revealed game entries"
on public.game_entries for select to authenticated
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
  )
  where id = p_room_id;

  return jsonb_build_object('content_mode', v_mode, 'game_options', v_options);
end;
$$;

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
as $$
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
begin
  if p_round_no is null or p_round_no not between 1 and 100 then
    raise exception 'Invalid round number';
  end if;

  if p_payload is null or jsonb_typeof(p_payload) <> 'object'
     or octet_length(p_payload::text) > 50000 then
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

  if p_entry_key in ('answer','story','guess') then
    v_text := btrim(coalesce(p_payload ->> 'text',''));
    if p_entry_key='answer' and char_length(v_text) not between 1 and 160 then
      raise exception 'Ответ должен содержать от 1 до 160 символов';
    elsif p_entry_key='story' and char_length(v_text) not between 1 and 280 then
      raise exception 'История должна содержать от 1 до 280 символов';
    end if;
    if not public.game_text_is_clean(v_text) then
      raise exception 'Нецензурная лексика запрещена. Попробуй другую формулировку.';
    end if;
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
        'is_correct', v_correct,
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
