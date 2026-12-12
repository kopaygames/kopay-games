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

-- Preserve independent age-mode and hint options when HOST saves game timings.
create or replace function public.update_room_settings(
  p_room_id uuid,
  p_settings jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $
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
    select 1 from public.rooms
    where id=p_room_id and host_user_id=auth.uid() and status='lobby'
  ) then
    raise exception 'Only the host can edit settings before the match';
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
      if v_value !~ '^[0-9]+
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
       or (p_payload ->> 'choice')::integer >= jsonb_array_length(coalesce(v_public_state -> 'options','[]'::jsonb)) then
      raise exception 'Choose one of the available options';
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

    if coalesce((p_payload ->> 'false_start')::boolean,false) then
      if p_payload ->> 'reaction_ms' is not null then
        raise exception 'A false start cannot have a reaction time';
      end if;
    else
      if coalesce((p_payload ->> 'reaction_ms')::integer,-1) not between 0 and 300000 then
        raise exception 'Invalid reaction time';
      end if;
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

    if coalesce(p_payload ->> 'choice','') !~ '^[0-3]$'
       or (p_payload ->> 'choice')::integer >= jsonb_array_length(coalesce(v_public_state -> 'options','[]'::jsonb)) then
      raise exception 'Choose one of the available quiz answers';
    end if;

    v_correct := (p_payload ->> 'choice')::integer =
      (v_secret ->> 'correct_option')::integer;
    p_payload := p_payload || jsonb_build_object('is_correct',v_correct);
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
    set public_state = public_state || jsonb_build_object('word_ready', true)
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
  end if;

  return jsonb_build_object(
    'entry_id', v_entry_id,
    'received_at', v_now,
    'is_correct', v_correct
  );
end;
$$;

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
    select array_agg(decoy.value)
    into v_decoys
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
      'text', v_entry.answer_text,
      'kind', 'player'
    ));
  end loop;

  v_needed := greatest(1, v_player_count - jsonb_array_length(v_cards));
  for v_index in 1..v_needed loop
    v_decoy := v_decoys[1 + floor(random() * array_length(v_decoys,1))::integer];
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'token', gen_random_uuid(),
      'text', v_decoy,
      'kind', 'decoy'
    ));
  end loop;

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

  select payload -> 'cards' into v_cards
  from public.game_secrets
  where match_game_id=p_match_game_id
    and round_no = (select (public_state ->> 'round_no')::integer from public.match_games where id=p_match_game_id)
    and secret_key='funny-cards';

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
  v_hero_id uuid;
  v_option_count integer;
begin
  select mg.game_key, m.room_id, (mg.public_state ->> 'judge_player_id')::uuid
  into v_game_key, v_room_id, v_judge_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can reveal a game round';
  end if;

  if v_game_key = 'what-would-you-do' then
    select (public_state ->> 'hero_player_id')::uuid,
           jsonb_array_length(coalesce(public_state -> 'options','[]'::jsonb))
    into v_hero_id,v_option_count
    from public.match_games
    where id=p_match_game_id;

    if v_hero_id is not null and v_option_count > 0 and not exists (
      select 1 from public.game_entries
      where match_game_id=p_match_game_id and round_no=p_round_no
        and player_id=v_hero_id and entry_key='hero-choice'
    ) then
      insert into public.game_entries(match_game_id,round_no,player_id,entry_key,payload,is_revealed)
      values (
        p_match_game_id,p_round_no,v_hero_id,'hero-choice',
        jsonb_build_object('choice',floor(random()*v_option_count)::integer,'auto_selected',true),
        false
      )
      on conflict (match_game_id,round_no,player_id,entry_key) do nothing;

      update public.match_games
      set public_state=public_state || jsonb_build_object(
        'hero_choice_submitted',true,
        'hero_choice_auto_selected',true
      )
      where id=p_match_game_id;
    end if;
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
            and ballot_entry.payload ->> 'choice' = 'truth';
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
      select coalesce(sum(
        case
          when coalesce((quiz_entry.payload ->> 'is_correct')::boolean,false) then
            case when quiz_entry.round_no % 5=0 then 200 else 100 end
          else 0
        end
      ),0)::integer into v_points
      from public.game_entries quiz_entry
      where quiz_entry.match_game_id=p_match_game_id
        and quiz_entry.player_id=v_player.id
        and quiz_entry.entry_key='quiz-answer';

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
('QZ-020',2,'Около 78% сухого воздуха составляет азот.')
on conflict (question_id) do update set
 correct_option=excluded.correct_option, explanation=excluded.explanation;



-- ---------------------------------------------------------------------------
-- Adult-only prompt banks. These records are never shipped in the browser bundle.
-- HOST-only RPCs can select from them only for rooms configured as 18+.
-- ---------------------------------------------------------------------------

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
('FA-009','relationships','hard',
 'Что самое неловкое можно услышать после романтического вечера?',
 array[
  'Ты хорошо целуешься, как для человека с таким плейлистом.',
  'Кажется, мы забыли выключить режим демонстрации экрана.',
  'Моя мама уже выбрала нам шторы.',
  'Давай обсудим это на семейном собрании.'
 ]),
('FA-011','friends-party','medium',
 'Самая подозрительная фраза в групповом чате в три часа ночи?',
 array[
  'Я всё объясню, но сначала удалите переписку.',
  'Кто-нибудь знает, где теперь живёт наш знакомый?',
  'Это была не моя идея, но я поддержал.',
  'У меня есть план, и он почти законный.'
 ]),
('FA-017','adult-life','medium',
 'Какой самый честный статус можно поставить в приложении для знакомств?',
 array[
  'Ищу человека, который тоже не знает, что делает.',
  'Могу приготовить ужин, но не обещаю, что он съедобный.',
  'Внешне взрослый, внутри обновление не установилось.',
  'Сначала кофе, потом совместная ипотека. Шучу. Почти.'
 ]),
('FA-023','embarrassing','medium',
 'Что хуже всего услышать от соседа за тонкой стеной?',
 array[
  'Мы тоже слышали, как ты репетировал разговор с курьером.',
  'У вас там всё хорошо? Стены слегка волнуются.',
  'Передайте, пожалуйста, соль. И чуть-чуть тишины.',
  'Ваш будильник теперь и наш будильник.'
 ])
on conflict (id) do update set
 category=excluded.category,
 difficulty=excluded.difficulty,
 question=excluded.question,
 decoys=excluded.decoys;

insert into public.adult_what_scenarios(id,category,situation,options) values
('WW-006','friends',
 'Компания предлагает спонтанно отправиться в поездку ночью. Твой выбор?',
 array[
  'Собираю вещи за пять минут',
  'Сначала проверю маршрут и бюджет',
  'Соглашусь, но буду жаловаться всю дорогу',
  'Предложу ехать утром, но всё равно поеду'
 ])
on conflict (id) do update set
 category=excluded.category,
 situation=excluded.situation,
 options=excluded.options;

create or replace function public.game_text_is_clean(p_text text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select lower(regexp_replace(coalesce(p_text,''), '[^а-яёa-z0-9]', '', 'g'))
    !~ '(бля|сука|хуй|пизд|еба|ебл|нах|уеб|долбо|мудил)'
$$;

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
begin
  select m.room_id into v_room_id
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='draw-guess'
    and mg.phase_key='word-selection';
  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only HOST can prepare drawing prompts';
  end if;
  select array_agg(id) into v_ids
  from (
    select id from public.draw_word_bank
    where difficulty=p_difficulty
    order by random() limit 3
  ) selected;
  if coalesce(array_length(v_ids,1),0) < 3 then
    raise exception 'Not enough drawing prompts for this difficulty';
  end if;
  update public.match_games
  set public_state=jsonb_set(public_state,'{word_option_ids}',to_jsonb(v_ids),true)
  where id=p_match_game_id;
  return jsonb_build_object('word_option_ids',to_jsonb(v_ids));
end;
$$;

create or replace function public.host_auto_select_artist_word(
  p_match_game_id uuid,
  p_round_no integer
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
begin
  select m.room_id,(mg.public_state ->> 'artist_player_id')::uuid,
         (select option.value
          from jsonb_array_elements_text(mg.public_state -> 'word_option_ids') as option(value)
          order by random() limit 1)
  into v_room,v_artist,v_word_id
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='draw-guess'
    and mg.phase_key='word-selection'
    and mg.status='active';
  if not found or not public.is_room_host(v_room) then
    raise exception 'Only HOST can auto-select the drawing prompt';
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
  set public_state=public_state || jsonb_build_object('word_ready',true,'word_auto_selected',true)
  where id=p_match_game_id;

  return jsonb_build_object('selected',true);
end;
$$;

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
as $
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
  order by random()
  limit 1;

  if not found then
    select * into v_prompt
    from public.adult_funny_prompts
    where not (id=any(coalesce(p_used_ids,'{}'::text[])))
    order by random()
    limit 1;
  end if;

  if not found then
    return jsonb_build_object('available',false);
  end if;

  v_payload := jsonb_build_object(
    'id',v_prompt.id,
    'category',v_prompt.category,
    'difficulty',v_prompt.difficulty,
    'question',v_prompt.question,
    'decoys',to_jsonb(v_prompt.decoys)
  );

  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'funny-prompt',v_payload)
  on conflict(match_game_id,round_no,secret_key)
  do update set payload=excluded.payload;

  return v_payload - 'decoys';
end;
$;

create or replace function public.host_pick_adult_what_scenario(
  p_match_game_id uuid,
  p_used_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $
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
    and mg.status='active'
    and r.settings ->> 'content_mode'='18plus';

  if not found or not public.is_room_host(v_room) then
    raise exception 'Adult scenarios are available only to HOST in an 18+ room';
  end if;

  select * into v_scenario
  from public.adult_what_scenarios
  where not (id=any(coalesce(p_used_ids,'{}'::text[])))
  order by random()
  limit 1;

  if not found then
    return jsonb_build_object('available',false);
  end if;

  return jsonb_build_object(
    'id',v_scenario.id,
    'category',v_scenario.category,
    'situation',v_scenario.situation,
    'options',to_jsonb(v_scenario.options)
  );
end;
$;

revoke all on function public.host_prepare_draw_word_options(uuid,integer,text) from public,anon;
revoke all on function public.host_auto_select_artist_word(uuid,integer) from public,anon;
grant execute on function public.host_auto_select_artist_word(uuid,integer) to authenticated;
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
revoke all on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) from public,anon;
revoke all on function public.host_pick_adult_what_scenario(uuid,text[]) from public,anon;
grant execute on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) to authenticated;
grant execute on function public.host_pick_adult_what_scenario(uuid,text[]) to authenticated;
 then
        raise exception 'Timing values must be whole numbers';
      end if;
      if v_key='funny-answers' and v_field='answer_seconds' then v_allowed:=array[30,45,60,90];
      elsif v_key='funny-answers' and v_field='vote_seconds' then v_allowed:=array[15,20,30];
      elsif v_key='draw-guess' and v_field='draw_seconds' then v_allowed:=array[30,45,60,90];
      elsif v_key='draw-guess' and v_field='guess_seconds' then v_allowed:=array[15,30,45,60];
      elsif v_key='bluff-master' and v_field='answer_seconds' then v_allowed:=array[30,45,60,90];
      elsif v_key='bluff-master' and v_field='vote_seconds' then v_allowed:=array[15,20,30];
      elsif v_key='quiz-chaos' and v_field='question_seconds' then v_allowed:=array[10,15,20,30];
      elsif v_key='quiz-chaos' and v_field='question_count' then v_allowed:=array[5,10,15];
      elsif v_key='what-would-you-do' and v_field='choice_seconds' then v_allowed:=array[15,20,30];
      elsif v_key='what-would-you-do' and v_field='prediction_seconds' then v_allowed:=array[15,20,30];
      elsif v_key='reaction-battle' and v_field='rounds' then v_allowed:=array[3,5,7];
      else raise exception 'Unknown timing option % for game %',v_field,v_key;
      end if;
      if not (v_value::integer = any(v_allowed)) then
        raise exception 'Unsupported value % for %.%',v_value,v_key,v_field;
      end if;
    end loop;
  end loop;

  update public.rooms
  set settings = coalesce(settings,'{}'::jsonb) || jsonb_build_object('game_durations',v_games)
  where id=p_room_id
  returning settings into v_result;

  return v_result;
end;
$;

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
       or (p_payload ->> 'choice')::integer >= jsonb_array_length(coalesce(v_public_state -> 'options','[]'::jsonb)) then
      raise exception 'Choose one of the available options';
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

    if coalesce((p_payload ->> 'false_start')::boolean,false) then
      if p_payload ->> 'reaction_ms' is not null then
        raise exception 'A false start cannot have a reaction time';
      end if;
    else
      if coalesce((p_payload ->> 'reaction_ms')::integer,-1) not between 0 and 300000 then
        raise exception 'Invalid reaction time';
      end if;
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

    if coalesce(p_payload ->> 'choice','') !~ '^[0-3]$'
       or (p_payload ->> 'choice')::integer >= jsonb_array_length(coalesce(v_public_state -> 'options','[]'::jsonb)) then
      raise exception 'Choose one of the available quiz answers';
    end if;

    v_correct := (p_payload ->> 'choice')::integer =
      (v_secret ->> 'correct_option')::integer;
    p_payload := p_payload || jsonb_build_object('is_correct',v_correct);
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
    set public_state = public_state || jsonb_build_object('word_ready', true)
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
  end if;

  return jsonb_build_object(
    'entry_id', v_entry_id,
    'received_at', v_now,
    'is_correct', v_correct
  );
end;
$$;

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
    select array_agg(decoy.value)
    into v_decoys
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
      'text', v_entry.answer_text,
      'kind', 'player'
    ));
  end loop;

  v_needed := greatest(1, v_player_count - jsonb_array_length(v_cards));
  for v_index in 1..v_needed loop
    v_decoy := v_decoys[1 + floor(random() * array_length(v_decoys,1))::integer];
    v_cards := v_cards || jsonb_build_array(jsonb_build_object(
      'token', gen_random_uuid(),
      'text', v_decoy,
      'kind', 'decoy'
    ));
  end loop;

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

  select payload -> 'cards' into v_cards
  from public.game_secrets
  where match_game_id=p_match_game_id
    and round_no = (select (public_state ->> 'round_no')::integer from public.match_games where id=p_match_game_id)
    and secret_key='funny-cards';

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
  v_hero_id uuid;
  v_option_count integer;
begin
  select mg.game_key, m.room_id, (mg.public_state ->> 'judge_player_id')::uuid
  into v_game_key, v_room_id, v_judge_id
  from public.match_games mg
  join public.matches m on m.id = mg.match_id
  where mg.id = p_match_game_id;

  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only the HOST can reveal a game round';
  end if;

  if v_game_key = 'what-would-you-do' then
    select (public_state ->> 'hero_player_id')::uuid,
           jsonb_array_length(coalesce(public_state -> 'options','[]'::jsonb))
    into v_hero_id,v_option_count
    from public.match_games
    where id=p_match_game_id;

    if v_hero_id is not null and v_option_count > 0 and not exists (
      select 1 from public.game_entries
      where match_game_id=p_match_game_id and round_no=p_round_no
        and player_id=v_hero_id and entry_key='hero-choice'
    ) then
      insert into public.game_entries(match_game_id,round_no,player_id,entry_key,payload,is_revealed)
      values (
        p_match_game_id,p_round_no,v_hero_id,'hero-choice',
        jsonb_build_object('choice',floor(random()*v_option_count)::integer,'auto_selected',true),
        false
      )
      on conflict (match_game_id,round_no,player_id,entry_key) do nothing;

      update public.match_games
      set public_state=public_state || jsonb_build_object(
        'hero_choice_submitted',true,
        'hero_choice_auto_selected',true
      )
      where id=p_match_game_id;
    end if;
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
            and ballot_entry.payload ->> 'choice' = 'truth';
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
      select coalesce(sum(
        case
          when coalesce((quiz_entry.payload ->> 'is_correct')::boolean,false) then
            case when quiz_entry.round_no % 5=0 then 200 else 100 end
          else 0
        end
      ),0)::integer into v_points
      from public.game_entries quiz_entry
      where quiz_entry.match_game_id=p_match_game_id
        and quiz_entry.player_id=v_player.id
        and quiz_entry.entry_key='quiz-answer';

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
('QZ-020',2,'Около 78% сухого воздуха составляет азот.')
on conflict (question_id) do update set
 correct_option=excluded.correct_option, explanation=excluded.explanation;



-- ---------------------------------------------------------------------------
-- Adult-only prompt banks. These records are never shipped in the browser bundle.
-- HOST-only RPCs can select from them only for rooms configured as 18+.
-- ---------------------------------------------------------------------------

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
('FA-009','relationships','hard',
 'Что самое неловкое можно услышать после романтического вечера?',
 array[
  'Ты хорошо целуешься, как для человека с таким плейлистом.',
  'Кажется, мы забыли выключить режим демонстрации экрана.',
  'Моя мама уже выбрала нам шторы.',
  'Давай обсудим это на семейном собрании.'
 ]),
('FA-011','friends-party','medium',
 'Самая подозрительная фраза в групповом чате в три часа ночи?',
 array[
  'Я всё объясню, но сначала удалите переписку.',
  'Кто-нибудь знает, где теперь живёт наш знакомый?',
  'Это была не моя идея, но я поддержал.',
  'У меня есть план, и он почти законный.'
 ]),
('FA-017','adult-life','medium',
 'Какой самый честный статус можно поставить в приложении для знакомств?',
 array[
  'Ищу человека, который тоже не знает, что делает.',
  'Могу приготовить ужин, но не обещаю, что он съедобный.',
  'Внешне взрослый, внутри обновление не установилось.',
  'Сначала кофе, потом совместная ипотека. Шучу. Почти.'
 ]),
('FA-023','embarrassing','medium',
 'Что хуже всего услышать от соседа за тонкой стеной?',
 array[
  'Мы тоже слышали, как ты репетировал разговор с курьером.',
  'У вас там всё хорошо? Стены слегка волнуются.',
  'Передайте, пожалуйста, соль. И чуть-чуть тишины.',
  'Ваш будильник теперь и наш будильник.'
 ])
on conflict (id) do update set
 category=excluded.category,
 difficulty=excluded.difficulty,
 question=excluded.question,
 decoys=excluded.decoys;

insert into public.adult_what_scenarios(id,category,situation,options) values
('WW-006','friends',
 'Компания предлагает спонтанно отправиться в поездку ночью. Твой выбор?',
 array[
  'Собираю вещи за пять минут',
  'Сначала проверю маршрут и бюджет',
  'Соглашусь, но буду жаловаться всю дорогу',
  'Предложу ехать утром, но всё равно поеду'
 ])
on conflict (id) do update set
 category=excluded.category,
 situation=excluded.situation,
 options=excluded.options;

create or replace function public.game_text_is_clean(p_text text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select lower(regexp_replace(coalesce(p_text,''), '[^а-яёa-z0-9]', '', 'g'))
    !~ '(бля|сука|хуй|пизд|еба|ебл|нах|уеб|долбо|мудил)'
$$;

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
begin
  select m.room_id into v_room_id
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id and mg.game_key='draw-guess'
    and mg.phase_key='word-selection';
  if not found or not public.is_room_host(v_room_id) then
    raise exception 'Only HOST can prepare drawing prompts';
  end if;
  select array_agg(id) into v_ids
  from (
    select id from public.draw_word_bank
    where difficulty=p_difficulty
    order by random() limit 3
  ) selected;
  if coalesce(array_length(v_ids,1),0) < 3 then
    raise exception 'Not enough drawing prompts for this difficulty';
  end if;
  update public.match_games
  set public_state=jsonb_set(public_state,'{word_option_ids}',to_jsonb(v_ids),true)
  where id=p_match_game_id;
  return jsonb_build_object('word_option_ids',to_jsonb(v_ids));
end;
$$;

create or replace function public.host_auto_select_artist_word(
  p_match_game_id uuid,
  p_round_no integer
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
begin
  select m.room_id,(mg.public_state ->> 'artist_player_id')::uuid,
         (select option.value
          from jsonb_array_elements_text(mg.public_state -> 'word_option_ids') as option(value)
          order by random() limit 1)
  into v_room,v_artist,v_word_id
  from public.match_games mg join public.matches m on m.id=mg.match_id
  where mg.id=p_match_game_id
    and mg.game_key='draw-guess'
    and mg.phase_key='word-selection'
    and mg.status='active';
  if not found or not public.is_room_host(v_room) then
    raise exception 'Only HOST can auto-select the drawing prompt';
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
  set public_state=public_state || jsonb_build_object('word_ready',true,'word_auto_selected',true)
  where id=p_match_game_id;

  return jsonb_build_object('selected',true);
end;
$$;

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
as $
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
  order by random()
  limit 1;

  if not found then
    select * into v_prompt
    from public.adult_funny_prompts
    where not (id=any(coalesce(p_used_ids,'{}'::text[])))
    order by random()
    limit 1;
  end if;

  if not found then
    return jsonb_build_object('available',false);
  end if;

  v_payload := jsonb_build_object(
    'id',v_prompt.id,
    'category',v_prompt.category,
    'difficulty',v_prompt.difficulty,
    'question',v_prompt.question,
    'decoys',to_jsonb(v_prompt.decoys)
  );

  insert into public.game_secrets(match_game_id,round_no,secret_key,payload)
  values(p_match_game_id,p_round_no,'funny-prompt',v_payload)
  on conflict(match_game_id,round_no,secret_key)
  do update set payload=excluded.payload;

  return v_payload - 'decoys';
end;
$;

create or replace function public.host_pick_adult_what_scenario(
  p_match_game_id uuid,
  p_used_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $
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
    and mg.status='active'
    and r.settings ->> 'content_mode'='18plus';

  if not found or not public.is_room_host(v_room) then
    raise exception 'Adult scenarios are available only to HOST in an 18+ room';
  end if;

  select * into v_scenario
  from public.adult_what_scenarios
  where not (id=any(coalesce(p_used_ids,'{}'::text[])))
  order by random()
  limit 1;

  if not found then
    return jsonb_build_object('available',false);
  end if;

  return jsonb_build_object(
    'id',v_scenario.id,
    'category',v_scenario.category,
    'situation',v_scenario.situation,
    'options',to_jsonb(v_scenario.options)
  );
end;
$;

revoke all on function public.host_prepare_draw_word_options(uuid,integer,text) from public,anon;
revoke all on function public.host_auto_select_artist_word(uuid,integer) from public,anon;
grant execute on function public.host_auto_select_artist_word(uuid,integer) to authenticated;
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
revoke all on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) from public,anon;
revoke all on function public.host_pick_adult_what_scenario(uuid,text[]) from public,anon;
grant execute on function public.host_pick_adult_funny_prompt(uuid,integer,text,text[]) to authenticated;
grant execute on function public.host_pick_adult_what_scenario(uuid,text[]) to authenticated;
