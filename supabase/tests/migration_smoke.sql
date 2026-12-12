DO $$
DECLARE
  v_function text;
  v_policy_count integer;
BEGIN
  IF public.default_game_settings() -> 'game_durations' IS NULL
     OR NOT (public.default_game_settings() -> 'game_durations' ?& ARRAY[
       'funny-answers','draw-guess','bluff-master',
       'quiz-chaos','what-would-you-do','reaction-battle'
     ])
     OR public.default_game_settings() #>> '{game_durations,draw-guess,guess_seconds}' <> '45' THEN
    RAISE EXCEPTION 'Default game timing settings do not match the runtime game-key format';
  END IF;

  IF strpos(
    pg_get_functiondef('public.update_room_settings(uuid,jsonb)'::regprocedure),
    'v_field=''guess_seconds'''
  ) = 0 THEN
    RAISE EXCEPTION 'HOST room settings RPC does not validate draw-guess guess_seconds';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='rooms' AND column_name='host_age_confirmed'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema='public' AND table_name='players' AND column_name='age_confirmed'
  ) THEN
    RAISE EXCEPTION 'Server-backed age consent columns are missing';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname='confirm_room_age'
  ) THEN
    RAISE EXCEPTION 'Server-backed age confirmation RPC is missing';
  END IF;

  IF to_regclass('public.game_entries') IS NULL THEN
    RAISE EXCEPTION 'game_entries table was not created';
  END IF;

  IF to_regclass('public.game_secrets') IS NULL THEN
    RAISE EXCEPTION 'game_secrets table was not created';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid='public.game_secrets'::regclass
      AND conname='game_secrets_secret_key_check'
      AND pg_get_constraintdef(oid) LIKE '%funny-cards%'
      AND pg_get_constraintdef(oid) LIKE '%funny-prompt%'
      AND pg_get_constraintdef(oid) LIKE '%bluff-fact%'
      AND pg_get_constraintdef(oid) LIKE '%quiz-answer%'
      AND pg_get_constraintdef(oid) LIKE '%reaction-schedule%'
  ) THEN
    RAISE EXCEPTION 'game_secrets does not allow every runtime secret type';
  END IF;

  IF to_regclass('public.funny_prompt_bank') IS NULL THEN
    RAISE EXCEPTION 'Funny Answers server prompt bank is missing';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.funny_prompt_bank'::regclass)
     OR has_table_privilege('authenticated','public.funny_prompt_bank','SELECT') THEN
    RAISE EXCEPTION 'Funny Answers prompt bank is readable by clients';
  END IF;
  IF (SELECT count(*) FROM public.funny_prompt_bank) < 18 THEN
    RAISE EXCEPTION 'Funny Answers server prompt bank contains fewer than 18 prompts';
  END IF;

  IF to_regclass('public.draw_word_bank') IS NULL
     OR to_regclass('public.bluff_fact_bank') IS NULL
     OR to_regclass('public.quiz_answer_bank') IS NULL
     OR to_regclass('public.adult_funny_prompts') IS NULL
     OR to_regclass('public.adult_what_scenarios') IS NULL THEN
    RAISE EXCEPTION 'One or more private game content banks are missing';
  END IF;

  IF (SELECT count(*) FROM public.quiz_answer_bank) < 46 THEN
    RAISE EXCEPTION 'Quiz answer bank must contain at least 46 private answer keys';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.adult_funny_prompts'::regclass)
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.adult_what_scenarios'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled on adult content banks';
  END IF;

  IF has_table_privilege('authenticated','public.adult_funny_prompts','SELECT')
     OR has_table_privilege('authenticated','public.adult_what_scenarios','SELECT') THEN
    RAISE EXCEPTION 'Authenticated clients can directly read private 18+ prompt banks';
  END IF;

  IF (SELECT count(*) FROM public.adult_funny_prompts) < 4
     OR (SELECT count(*) FROM public.adult_what_scenarios) < 8 THEN
    RAISE EXCEPTION '18+ content banks need at least four Funny Answers prompts and eight What Would You Do scenarios';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.game_entries'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled on game_entries';
  END IF;

  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid='public.game_secrets'::regclass) THEN
    RAISE EXCEPTION 'RLS is not enabled on game_secrets';
  END IF;

  FOREACH v_function IN ARRAY ARRAY[
    'host_start_match_game',
    'host_set_game_phase',
    'host_pause_match_game',
    'submit_game_entry',
    'host_prepare_funny_cards',
    'get_funny_vote_cards',
    'host_reveal_game_round',
    'host_finish_match_game',
    'host_advance_match_game',
    'host_prepare_draw_word_options',
    'host_auto_select_artist_word',
    'host_auto_select_hero_choice',
    'get_artist_draw_word_options',
    'host_prepare_bluff_fact',
    'host_reveal_bluff_story',
    'host_prepare_quiz_secret',
    'host_show_draw_hint',
    'get_reaction_schedule',
    'host_pick_funny_prompt',
    'host_pick_adult_funny_prompt',
    'host_pick_adult_what_scenario'
  ]
  LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_proc p
      JOIN pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='public' AND p.proname=v_function
    ) THEN
      RAISE EXCEPTION 'Required RPC function is missing: %', v_function;
    END IF;
  END LOOP;

  IF coalesce((
    SELECT strpos(coalesce(qual,''),'quiz-answer')
    FROM pg_policies
    WHERE schemaname='public'
      AND tablename='game_entries'
      AND policyname='players read own or revealed game entries'
  ),0) = 0 THEN
    RAISE EXCEPTION 'Quiz answer entries must stay hidden until reveal';
  END IF;

  SELECT count(*) INTO v_policy_count
  FROM pg_policies
  WHERE schemaname='public'
    AND tablename IN ('game_entries','game_secrets');

  IF v_policy_count < 2 THEN
    RAISE EXCEPTION 'Expected private game-data RLS policies were not created';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname='public'
      AND tablename='game_entries'
      AND policyname='players read own or revealed game entries'
      AND coalesce(qual,'') LIKE '%is_own_player%'
      AND coalesce(qual,'') LIKE '%is_revealed%'
      AND coalesce(qual,'') LIKE '%drawing%'
      AND coalesce(qual,'') LIKE '%host_user_id%'
  ) THEN
    RAISE EXCEPTION 'Game entries must be private until reveal and live drawings must be HOST-only';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname='public'
      AND tablename='game_secrets'
      AND policyname='only host reads game secrets'
      AND coalesce(qual,'') LIKE '%host_user_id%'
  ) THEN
    RAISE EXCEPTION 'Private game secrets must be readable by HOST only';
  END IF;

  IF strpos(
    pg_get_functiondef('public.host_finish_match_game(uuid,jsonb)'::regprocedure),
    'match_points'
  ) = 0 THEN
    RAISE EXCEPTION 'The final score RPC is not using the server-side scoring implementation';
  END IF;

  IF strpos(
    pg_get_functiondef('public.start_game_phase(uuid,text,integer)'::regprocedure),
    'between 3 and 300'
  ) = 0 THEN
    RAISE EXCEPTION 'Legacy and runtime phase timers must use the same 3–300 second range';
  END IF;
END;
$$;

SELECT
  'KOPAY GAMES migration smoke test passed' AS result,
  (SELECT count(*) FROM draw_word_bank) AS draw_words,
  (SELECT count(*) FROM bluff_fact_bank) AS bluff_facts,
  (SELECT count(*) FROM quiz_answer_bank) AS quiz_answers,
  (SELECT count(*) FROM adult_funny_prompts) AS adult_funny_prompts,
  (SELECT count(*) FROM adult_what_scenarios) AS adult_what_scenarios;


-- Integration smoke: score one minimal round in each mini-game. The host is
-- authenticated but deliberately has no players row. p_results is intentionally
-- empty to prove the database computes scores from game_entries itself.
DO $$
DECLARE
  v_host uuid := gen_random_uuid();
  v_p1_user uuid := gen_random_uuid();
  v_p2_user uuid := gen_random_uuid();
  v_p1 uuid;
  v_p2 uuid;
  v_room uuid;
  v_match uuid;
  v_match_game uuid;
  v_token uuid;
  v_game record;
  v_p1_points integer;
  v_p2_points integer;
  v_p1_mp numeric;
  v_p2_mp numeric;
BEGIN
  INSERT INTO auth.users(id) VALUES (v_host),(v_p1_user),(v_p2_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  FOR v_game IN
    SELECT *
    FROM (VALUES
      ('funny-answers','920001',2,0,10.0,7.0),
      ('draw-guess','920002',1,3,7.0,10.0),
      ('bluff-master','920003',1,2,7.0,10.0),
      ('quiz-chaos','920004',200,0,10.0,7.0),
      ('what-would-you-do','920005',1,2,7.0,10.0),
      ('reaction-battle','920006',3,2,10.0,7.0)
    ) AS expected(game_key,room_code,p1_points,p2_points,p1_mp,p2_mp)
  LOOP
    INSERT INTO public.rooms(code,host_user_id,status,max_players)
    VALUES(v_game.room_code,v_host,'in_match',2)
    RETURNING id INTO v_room;

    INSERT INTO public.players(room_id,user_id,nickname)
    VALUES(v_room,v_p1_user,'Player One')
    RETURNING id INTO v_p1;

    INSERT INTO public.players(room_id,user_id,nickname)
    VALUES(v_room,v_p2_user,'Player Two')
    RETURNING id INTO v_p2;

    INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
    VALUES(v_room,'in_progress',ARRAY[v_game.game_key],1)
    RETURNING id INTO v_match;

    INSERT INTO public.match_games(match_id,game_key,position,status,public_state)
    VALUES(v_match,v_game.game_key,1,'active','{"round_no":5}'::jsonb)
    RETURNING id INTO v_match_game;

    v_token := gen_random_uuid();

    IF v_game.game_key='funny-answers' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload,card_token)
      VALUES(v_match_game,1,v_p1,'answer','{"text":"A funny answer"}'::jsonb,v_token);
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p2,'judge-vote',jsonb_build_object('card_token',v_token));

    ELSIF v_game.game_key='draw-guess' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p1,'secret-word','{"answer":"Кот"}'::jsonb);
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p2,'guess','{"is_correct":true,"place":1}'::jsonb);

    ELSIF v_game.game_key='bluff-master' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p1,'private-role','{"role":"bluff"}'::jsonb);
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p2,'ballot','{"choice":"bluff"}'::jsonb);

    ELSIF v_game.game_key='quiz-chaos' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,5,v_p1,'quiz-answer','{"is_correct":true,"choice":"1"}'::jsonb);

    ELSIF v_game.game_key='what-would-you-do' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p1,'hero-choice','{"choice":"1"}'::jsonb);
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p2,'prediction','{"choice":"1"}'::jsonb);

    ELSIF v_game.game_key='reaction-battle' THEN
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p1,'reaction-result','{"false_start":false,"reaction_ms":100}'::jsonb);
      INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
      VALUES(v_match_game,1,v_p2,'reaction-result','{"false_start":false,"reaction_ms":200}'::jsonb);
    END IF;

    PERFORM public.host_finish_match_game(v_match_game,'[]'::jsonb);

    SELECT points,match_points INTO v_p1_points,v_p1_mp
    FROM public.player_game_results
    WHERE match_game_id=v_match_game AND player_id=v_p1;

    SELECT points,match_points INTO v_p2_points,v_p2_mp
    FROM public.player_game_results
    WHERE match_game_id=v_match_game AND player_id=v_p2;

    IF v_p1_points <> v_game.p1_points
       OR v_p2_points <> v_game.p2_points
       OR v_p1_mp <> v_game.p1_mp
       OR v_p2_mp <> v_game.p2_mp THEN
      RAISE EXCEPTION
        'Score mismatch for %: actual P1 % points/% MP, P2 % points/% MP; expected P1 % points/% MP, P2 % points/% MP; checks %/%/%/%',
        v_game.game_key,
        v_p1_points,v_p1_mp,v_p2_points,v_p2_mp,
        v_game.p1_points,v_game.p1_mp,v_game.p2_points,v_game.p2_mp,
        v_p1_points = v_game.p1_points,
        v_p1_mp = v_game.p1_mp,
        v_p2_points = v_game.p2_points,
        v_p2_mp = v_game.p2_mp;
    END IF;

    IF EXISTS (
      SELECT 1 FROM public.player_game_results
      WHERE match_game_id=v_match_game AND player_id=v_host
    ) THEN
      RAISE EXCEPTION 'HOST was incorrectly included in % game results',v_game.game_key;
    END IF;
  END LOOP;
END;
$$;


-- Adult content can only be picked for an 18+ room. The HOST receives the
-- active prompt, but its decoy answer bank stays in game_secrets until use.
DO $$
DECLARE
  v_host uuid := gen_random_uuid();
  v_p1_user uuid := gen_random_uuid();
  v_p2_user uuid := gen_random_uuid();
  v_p1 uuid;
  v_p2 uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_adult jsonb;
  v_cards jsonb;
  v_what_game uuid;
  v_scenario jsonb;
  v_used_scenario_ids text[] := ARRAY[]::text[];
  v_scenario_index integer;
  v_denied boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_p1_user),(v_p2_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players,settings,host_age_confirmed)
  VALUES('930001',v_host,'in_match',2,'{"content_mode":"18plus"}'::jsonb,true)
  RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname,age_confirmed)
  VALUES(v_room,v_p1_user,'Player One',true) RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname,age_confirmed)
  VALUES(v_room,v_p2_user,'Player Two',true) RETURNING id INTO v_p2;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['funny-answers'],1) RETURNING id INTO v_match;

  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'funny-answers',1,'active','category-selection','{"round_no":1,"category":"relationships","judge_player_id":"00000000-0000-0000-0000-000000000001"}'::jsonb)
  RETURNING id INTO v_game;

  v_adult := public.host_pick_adult_funny_prompt(v_game,1,'relationships',ARRAY[]::text[]);
  IF NOT coalesce((v_adult ->> 'id') LIKE 'FA-%',false) OR v_adult ? 'decoys' THEN
    RAISE EXCEPTION 'HOST adult prompt selection did not keep decoys private: %',v_adult;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.game_secrets
    WHERE match_game_id=v_game AND round_no=1 AND secret_key='funny-prompt'
      AND jsonb_array_length(payload -> 'decoys')=4
  ) THEN
    RAISE EXCEPTION 'Adult decoys were not written to the private game secret';
  END IF;

  INSERT INTO public.game_entries(match_game_id,round_no,player_id,entry_key,payload)
  VALUES(v_game,1,v_p1,'answer','{"text":"Невинный семейный ответ"}'::jsonb);

  v_cards := public.host_prepare_funny_cards(v_game,1,ARRAY[]::text[]);
  IF (v_cards ->> 'card_count')::integer <> 2 THEN
    RAISE EXCEPTION 'HOST did not use private adult decoys to prepare the answer cards';
  END IF;

  -- An 18+ What Would You Do match must have enough unique situations for a
  -- full four-player match, not just the first round.
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['what-would-you-do'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'what-would-you-do',1,'active','setup','{}'::jsonb)
  RETURNING id INTO v_what_game;

  FOR v_scenario_index IN 1..4 LOOP
    v_scenario := public.host_pick_adult_what_scenario(v_what_game,v_used_scenario_ids);
    IF coalesce((v_scenario ->> 'available')::boolean,false)
       OR v_scenario ->> 'id' IS NULL
       OR jsonb_array_length(v_scenario -> 'options') <> 4 THEN
      RAISE EXCEPTION '18+ What Would You Do scenario % is unavailable or malformed',v_scenario_index;
    END IF;
    IF v_scenario ->> 'id'=ANY(v_used_scenario_ids) THEN
      RAISE EXCEPTION '18+ What Would You Do returned a repeated scenario';
    END IF;
    v_used_scenario_ids := array_append(v_used_scenario_ids,v_scenario ->> 'id');
  END LOOP;

  INSERT INTO public.rooms(code,host_user_id,status,max_players,settings)
  VALUES('930002',v_host,'in_match',2,'{"content_mode":"all"}'::jsonb)
  RETURNING id INTO v_room;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['funny-answers'],1) RETURNING id INTO v_match;

  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'funny-answers',1,'active','category-selection','{"round_no":1,"category":"relationships"}'::jsonb)
  RETURNING id INTO v_game;

  BEGIN
    PERFORM public.host_pick_adult_funny_prompt(v_game,1,'relationships',ARRAY[]::text[]);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;

  IF NOT v_denied THEN
    RAISE EXCEPTION 'Family rooms must not be able to request adult prompts';
  END IF;
END;
$$;

-- The match trigger must refuse an 18+ match when any connected participant has not confirmed.
DO $age_smoke$
DECLARE
  v_host uuid := gen_random_uuid();
  v_player_user uuid := gen_random_uuid();
  v_room uuid;
  v_blocked boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_player_user);
  INSERT INTO public.rooms(code,host_user_id,status,max_players,settings,host_age_confirmed)
  VALUES('930003',v_host,'lobby',2,'{"content_mode":"18plus"}'::jsonb,false)
  RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname,is_ready,is_connected,age_confirmed)
  VALUES(v_room,v_player_user,'Not Confirmed',true,true,false);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  BEGIN
    INSERT INTO public.matches(room_id,status) VALUES(v_room,'voting');
  EXCEPTION WHEN raise_exception THEN
    v_blocked := position('confirm' in lower(sqlerrm)) > 0;
  END;
  IF NOT v_blocked THEN
    RAISE EXCEPTION '18+ match must be blocked before all age confirmations';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,false);
  PERFORM public.confirm_room_age(v_room);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_set_room_game_options(v_room,'18plus','{"draw_hints":true}'::jsonb);

  INSERT INTO public.matches(room_id,status) VALUES(v_room,'voting');
END;
$age_smoke$;


-- A timed-out hero still gets a private, valid server-selected option, then
-- the HOST can start predictions without exposing the selected choice.
DO $$
DECLARE
  v_host uuid := gen_random_uuid();
  v_hero_user uuid := gen_random_uuid();
  v_other_user uuid := gen_random_uuid();
  v_hero uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_result jsonb;
  v_entry jsonb;
  v_public jsonb;
  v_choice integer;
  v_denied boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_hero_user),(v_other_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('940001',v_host,'in_match',2) RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_hero_user,'Hero') RETURNING id INTO v_hero;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_other_user,'Predictor');

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['what-would-you-do'],1) RETURNING id INTO v_match;

  INSERT INTO public.match_games(
    match_id,game_key,position,status,phase_key,phase_started_at,phase_duration_seconds,public_state
  )
  VALUES(
    v_match,'what-would-you-do',1,'active','hero-choice',
    clock_timestamp(),30,
    jsonb_build_object(
      'round_no',1,
      'hero_player_id',v_hero,
      'options',jsonb_build_array('A','B','C','D')
    )
  ) RETURNING id INTO v_game;

  -- The default automatic path must wait for the timer, while an explicit
  -- HOST skip may opt in to an early random choice.
  UPDATE public.match_games
  SET phase_started_at=clock_timestamp(),
      phase_duration_seconds=30
  WHERE id=v_game;
  BEGIN
    PERFORM public.host_auto_select_hero_choice(v_game,1);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'Hero timeout fallback was allowed before the phase timer ended';
  END IF;
  UPDATE public.match_games
  SET phase_started_at=clock_timestamp()-interval '60 seconds'
  WHERE id=v_game;
  v_result := public.host_auto_select_hero_choice(v_game,1);
  SELECT payload INTO v_entry FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1 AND player_id=v_hero AND entry_key='hero-choice';
  SELECT public_state INTO v_public FROM public.match_games WHERE id=v_game;
  v_choice := (v_entry ->> 'choice')::integer;

  IF NOT coalesce((v_result ->> 'auto_selected')::boolean,false)
     OR v_choice NOT BETWEEN 0 AND 3
     OR NOT coalesce((v_public ->> 'hero_choice_submitted')::boolean,false)
     OR v_public ? 'hero_choice' THEN
    RAISE EXCEPTION 'Hero timeout fallback failed or exposed the secret choice';
  END IF;
END;
$$;


-- Funny Answers server validation: empty and oversized entries are rejected,
-- valid answers are trimmed and stored, and empty rounds are skipped safely.
DO $$
DECLARE
  v_host uuid := gen_random_uuid();
  v_judge_user uuid := gen_random_uuid();
  v_answer_user uuid := gen_random_uuid();
  v_judge uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_result jsonb;
  v_cards jsonb;
  v_rejected boolean;
  v_stored_text text;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_judge_user),(v_answer_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('950001',v_host,'in_match',2)
  RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_judge_user,'Judge') RETURNING id INTO v_judge;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_answer_user,'Answerer');

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['funny-answers'],1)
  RETURNING id INTO v_match;

  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(
    v_match,'funny-answers',1,'active','answer-writing',
    jsonb_build_object('round_no',1,'judge_player_id',v_judge)
  )
  RETURNING id INTO v_game;

  PERFORM set_config('request.jwt.claim.sub',v_answer_user::text,false);

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'answer',jsonb_build_object('text',repeat('x',161))
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Funny Answers accepted an answer longer than 160 characters';
  END IF;

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'answer',jsonb_build_object('text','   ')
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Funny Answers accepted an empty answer';
  END IF;

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'answer',jsonb_build_object('text','хуй')
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Funny Answers accepted prohibited language';
  END IF;

  IF NOT public.game_text_is_clean('Находка оказалась рядом с домом.')
     OR NOT public.game_text_is_clean('Нахожу выход из сложной ситуации.') THEN
    RAISE EXCEPTION 'The profanity filter rejected ordinary Russian words';
  END IF;
  IF public.game_text_is_clean('Это просто FUCK!')
     OR public.game_text_is_clean('Ну бля, опять опоздал.') THEN
    RAISE EXCEPTION 'The profanity filter missed common prohibited language';
  END IF;

  v_result := public.submit_game_entry(
    v_game,1,'answer',jsonb_build_object('text','  ' || repeat('x',160) || '  ')
  );
  IF v_result ->> 'entry_id' IS NULL THEN
    RAISE EXCEPTION 'Funny Answers did not save a valid 160-character answer';
  END IF;

  SELECT payload ->> 'text' INTO v_stored_text
  FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1
    AND player_id=(SELECT id FROM public.players WHERE room_id=v_room AND user_id=v_answer_user)
    AND entry_key='answer';
  IF char_length(v_stored_text) <> 160 THEN
    RAISE EXCEPTION 'Funny Answers did not trim and store the answer correctly';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_judge_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'answer',jsonb_build_object('text','Judge cannot answer')
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Funny Answers allowed the judge to submit a player answer';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  v_cards := public.host_prepare_funny_cards(v_game,2,ARRAY['Test decoy']);
  IF NOT coalesce((v_cards ->> 'no_answers')::boolean,false) THEN
    RAISE EXCEPTION 'Funny Answers did not skip a round with no submitted answers';
  END IF;
END;
$$;

-- Quiz correctness must remain private until HOST reveals the question.
DO $quiz_privacy$
DECLARE
  v_host uuid := gen_random_uuid();
  v_player_user uuid := gen_random_uuid();
  v_player uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_submit jsonb;
  v_entry jsonb;
  v_public jsonb;
  v_denied boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_player_user);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('960001',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_player_user,'Quiz Player') RETURNING id INTO v_player;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['quiz-chaos'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'quiz-chaos',1,'active','question',
    '{"round_no":1,"options":["A","B","C","D"],"is_bonus":false}'::jsonb
  ) RETURNING id INTO v_game;
  INSERT INTO public.game_secrets(match_game_id,round_no,secret_key,payload)
  VALUES(v_game,1,'quiz-answer','{"correct_option":1,"explanation":"Server-only explanation"}'::jsonb);

  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,false);
  v_submit := public.submit_game_entry(v_game,1,'quiz-answer','{"choice":"1"}'::jsonb);
  SELECT payload INTO v_entry FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1 AND player_id=v_player AND entry_key='quiz-answer';
  IF v_submit ? 'is_correct' AND v_submit -> 'is_correct' <> 'null'::jsonb THEN
    RAISE EXCEPTION 'Quiz submit RPC leaked correctness before reveal';
  END IF;
  IF NOT coalesce((v_entry ->> 'is_correct')::boolean,false) THEN
    RAISE EXCEPTION 'Quiz server did not store the correct result';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_game_round(v_game,1);
  SELECT public_state INTO v_public FROM public.match_games WHERE id=v_game;
  IF (v_public ->> 'correct_option')::integer <> 1
     OR v_public ->> 'revealed_explanation' <> 'Server-only explanation' THEN
    RAISE EXCEPTION 'Quiz answer was not published after HOST reveal';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,false);
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'quiz-answer','{"choice":"0"}'::jsonb);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'Quiz accepted a new answer after the round was revealed';
  END IF;
END;
$quiz_privacy$;


-- Full Funny Answers round: anonymous cards, judge-only voting, reveal and score.
DO $funny_flow$
DECLARE
  v_host uuid := gen_random_uuid();
  v_judge_user uuid := gen_random_uuid();
  v_p1_user uuid := gen_random_uuid();
  v_p2_user uuid := gen_random_uuid();
  v_judge uuid;
  v_p1 uuid;
  v_p2 uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_cards jsonb;
  v_player_cards integer;
  v_card_token uuid;
  v_denied boolean := false;
  v_revealed integer;
  v_points integer;
  v_match_points numeric;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_judge_user),(v_p1_user),(v_p2_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('970001',v_host,'in_match',3)
  RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_judge_user,'Judge') RETURNING id INTO v_judge;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Player One') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'Player Two') RETURNING id INTO v_p2;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['funny-answers'],1)
  RETURNING id INTO v_match;

  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(
    v_match,'funny-answers',1,'active','answer-writing',
    jsonb_build_object('round_no',1,'judge_player_id',v_judge,'stage','answer-writing')
  )
  RETURNING id INTO v_game;

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'answer',jsonb_build_object('text','Ответ первого игрока'));

  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'answer',jsonb_build_object('text','Ответ второго игрока'));

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  v_cards := public.host_prepare_funny_cards(v_game,1,ARRAY['Тестовая карточка-обманка']);
  IF (v_cards ->> 'card_count')::integer <> 3 THEN
    RAISE EXCEPTION 'Funny Answers should create one card per participant';
  END IF;

  PERFORM public.host_set_game_phase(
    v_game,'vote',20,
    jsonb_build_object('round_no',1,'judge_player_id',v_judge,'stage','vote')
  );

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  BEGIN
    PERFORM public.get_funny_vote_cards(v_game);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'A non-judge player was allowed to read anonymous vote cards';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_judge_user::text,false);
  v_cards := public.get_funny_vote_cards(v_game);
  IF jsonb_array_length(v_cards) <> 3 THEN
    RAISE EXCEPTION 'The judge did not receive all anonymous cards';
  END IF;

  SELECT count(*)::integer INTO v_player_cards
  FROM jsonb_array_elements(v_cards) AS card
  WHERE card ? 'kind' OR card ? 'player_id' OR card ? 'author_id';
  IF v_player_cards <> 0 THEN
    RAISE EXCEPTION 'Anonymous vote cards expose answer origin or player identity';
  END IF;

  SELECT card_token INTO v_card_token
  FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1
    AND player_id=v_p1 AND entry_key='answer';

  IF v_card_token IS NULL THEN
    RAISE EXCEPTION 'Player answer did not receive a voting card token';
  END IF;

  PERFORM public.submit_game_entry(
    v_game,1,'judge-vote',jsonb_build_object('card_token',v_card_token)
  );

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  v_revealed := public.host_reveal_game_round(v_game,1);
  IF v_revealed <> 3 THEN
    RAISE EXCEPTION 'Round reveal should publish both answers and the judge vote';
  END IF;

  SELECT count(*)::integer INTO v_player_cards
  FROM public.match_games mg
  CROSS JOIN LATERAL jsonb_array_elements(mg.public_state -> 'vote_cards') AS cards(card)
  CROSS JOIN public.game_entries ge
  WHERE mg.id=v_game
    AND ge.match_game_id=mg.id
    AND ge.round_no=1
    AND ge.entry_key='answer'
    AND ge.card_token::text=card ->> 'token';
  IF v_player_cards <> 2 THEN
    RAISE EXCEPTION 'Round reveal did not retain the hidden token mapping for both player answers';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.game_entries
    WHERE match_game_id=v_game AND round_no=1 AND NOT is_revealed
  ) THEN
    RAISE EXCEPTION 'Round entries were not all revealed';
  END IF;

  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);

  SELECT points,match_points INTO v_points,v_match_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 2 OR v_match_points <> 10 THEN
    RAISE EXCEPTION 'The chosen answer did not receive the expected score';
  END IF;

  SELECT points,match_points INTO v_points,v_match_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_judge;
  IF v_points <> 0 OR v_match_points <> 6 THEN
    RAISE EXCEPTION 'The judge should receive no game points and a tied lower placement';
  END IF;

  SELECT points INTO v_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 0 THEN
    RAISE EXCEPTION 'The unselected answer received points';
  END IF;
END;
$funny_flow$;

-- Drawing prompts are visible only to the artist; timeout selection remains private.
DO $draw_word_smoke$
DECLARE
  v_host uuid := gen_random_uuid();
  v_artist_user uuid := gen_random_uuid();
  v_other_user uuid := gen_random_uuid();
  v_artist uuid;
  v_other uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_options jsonb;
  v_result jsonb;
  v_word jsonb;
  v_public jsonb;
  v_denied boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_artist_user),(v_other_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('980001',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_artist_user,'Artist') RETURNING id INTO v_artist;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_other_user,'Guesser') RETURNING id INTO v_other;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['draw-guess'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(
    match_id,game_key,position,status,phase_key,phase_started_at,phase_duration_seconds,public_state
  )
  VALUES(v_match,'draw-guess',1,'active','word-selection',clock_timestamp(),30,
    jsonb_build_object('round_no',1,'artist_player_id',v_artist,'difficulty','easy')
  ) RETURNING id INTO v_game;

  PERFORM public.host_prepare_draw_word_options(v_game,1,'easy');
  PERFORM set_config('request.jwt.claim.sub',v_other_user::text,false);
  BEGIN
    PERFORM public.get_artist_draw_word_options(v_game);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'A non-artist player was allowed to read secret drawing word options';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_artist_user::text,false);
  v_options := public.get_artist_draw_word_options(v_game);
  IF jsonb_array_length(v_options) <> 3 THEN
    RAISE EXCEPTION 'Artist did not receive exactly three drawing prompts';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  v_denied := false;
  BEGIN
    PERFORM public.host_auto_select_artist_word(v_game,1);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'Drawing timeout fallback was allowed before the phase timer ended';
  END IF;
  UPDATE public.match_games
  SET phase_started_at=clock_timestamp()-interval '60 seconds'
  WHERE id=v_game;
  v_result := public.host_auto_select_artist_word(v_game,1);
  SELECT payload INTO v_word FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1 AND player_id=v_artist AND entry_key='secret-word';
  SELECT public_state INTO v_public FROM public.match_games WHERE id=v_game;
  IF NOT coalesce((v_result ->> 'selected')::boolean,false)
     OR NOT EXISTS (
       SELECT 1 FROM jsonb_array_elements(v_options) AS option
       WHERE option ->> 'id'=v_word ->> 'word_id'
     )
     OR NOT EXISTS (
       SELECT 1
       FROM jsonb_array_elements_text(coalesce(v_public -> 'used_content_ids','[]'::jsonb)) used_id(value)
       WHERE used_id.value=v_word ->> 'word_id'
     )
     OR v_public ? 'answer' OR v_public ? 'word_id' THEN
    RAISE EXCEPTION 'Drawing timeout fallback failed or exposed the secret word';
  END IF;
END;
$draw_word_smoke$;


-- Draw & Guess: word options are artist-only, drawings are bounded, and the
-- server validates guesses and computes artist/guesser scores.
DO $draw_flow$
DECLARE
  v_host uuid := gen_random_uuid();
  v_artist_user uuid := gen_random_uuid();
  v_first_user uuid := gen_random_uuid();
  v_second_user uuid := gen_random_uuid();
  v_artist uuid;
  v_first uuid;
  v_second uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_options jsonb;
  v_word_id text;
  v_unoffered_word_id text;
  v_secret jsonb;
  v_public jsonb;
  v_submit jsonb;
  v_denied boolean := false;
  v_rejected boolean := false;
  v_points integer;
  v_match_points numeric;
  v_valid_drawing jsonb := jsonb_build_object(
    'strokes',jsonb_build_array(
      jsonb_build_object(
        'color','#292B2A',
        'width',7,
        'points',jsonb_build_array(
          jsonb_build_object('x',0.1,'y',0.2),
          jsonb_build_object('x',0.3,'y',0.4)
        )
      )
    )
  );
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_artist_user),(v_first_user),(v_second_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('980006',v_host,'in_match',3)
  RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_artist_user,'Artist') RETURNING id INTO v_artist;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_first_user,'First Guesser') RETURNING id INTO v_first;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_second_user,'Second Guesser') RETURNING id INTO v_second;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['draw-guess'],1)
  RETURNING id INTO v_match;

  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(
    v_match,'draw-guess',1,'active','word-selection',
    jsonb_build_object('round_no',1,'artist_player_id',v_artist,'stage','word-selection')
  )
  RETURNING id INTO v_game;

  v_submit := public.host_prepare_draw_word_options(v_game,1,'easy');
  IF jsonb_array_length(v_submit -> 'word_option_ids') <> 3 THEN
    RAISE EXCEPTION 'HOST did not prepare three secret drawing words';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_artist_user::text,false);
  v_options := public.get_artist_draw_word_options(v_game);
  IF jsonb_array_length(v_options) <> 3 THEN
    RAISE EXCEPTION 'Artist did not receive exactly three word choices';
  END IF;
  v_word_id := v_options -> 0 ->> 'id';
  SELECT public_state INTO v_public FROM public.match_games WHERE id=v_game;
  SELECT id INTO v_unoffered_word_id
  FROM public.draw_word_bank
  WHERE NOT (id=ANY(ARRAY(
    SELECT jsonb_array_elements_text(v_public -> 'word_option_ids')
  )))
  ORDER BY id
  LIMIT 1;
  IF v_unoffered_word_id IS NULL THEN
    RAISE EXCEPTION 'No unoffered drawing word was available for the test';
  END IF;

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'secret-word',jsonb_build_object('word_id',v_unoffered_word_id)
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Artist was allowed to select a word outside the three choices';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_first_user::text,false);
  v_denied := false;
  BEGIN
    PERFORM public.get_artist_draw_word_options(v_game);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'A non-artist player was allowed to read secret drawing word options';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_artist_user::text,false);
  PERFORM public.submit_game_entry(
    v_game,1,'secret-word',jsonb_build_object('word_id',v_word_id)
  );
  v_submit := public.submit_game_entry(
    v_game,1,'secret-word',
    jsonb_build_object('word_id',v_options -> 1 ->> 'id')
  );
  IF NOT coalesce((v_submit ->> 'already_selected')::boolean,false) THEN
    RAISE EXCEPTION 'Artist was allowed to replace a secret word after selecting it';
  END IF;

  SELECT payload INTO v_secret
  FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1
    AND player_id=v_artist AND entry_key='secret-word';
  IF v_secret ->> 'word_id' <> v_word_id
     OR v_secret ->> 'answer' IS NULL THEN
    RAISE EXCEPTION 'Artist secret word was not stored privately by the server';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  SELECT public_state INTO v_public FROM public.match_games WHERE id=v_game;
  IF NOT EXISTS (
    SELECT 1
    FROM jsonb_array_elements_text(coalesce(v_public -> 'used_content_ids','[]'::jsonb)) used_id(value)
    WHERE used_id.value=v_word_id
  ) THEN
    RAISE EXCEPTION 'The selected drawing word was not added to match history';
  END IF;
  v_submit := public.host_prepare_draw_word_options(v_game,2,'easy');
  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements_text(v_submit -> 'word_option_ids') option_id(value)
    WHERE option_id.value=v_word_id
  ) THEN
    RAISE EXCEPTION 'The same drawing word was offered again in the next round';
  END IF;

  PERFORM public.host_set_game_phase(
    v_game,'drawing-guessing',60,
    jsonb_build_object('round_no',1,'artist_player_id',v_artist,'stage','drawing-guessing')
  );

  PERFORM set_config('request.jwt.claim.sub',v_first_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'drawing',v_valid_drawing
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'A non-artist player was allowed to submit a drawing';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_artist_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'drawing',
      jsonb_build_object(
        'strokes',jsonb_build_array(
          jsonb_build_object(
            'color','#000000',
            'width',7,
            'points',jsonb_build_array(jsonb_build_object('x',0.1,'y',0.2))
          )
        )
      )
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Server accepted an unsupported drawing color';
  END IF;

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(
      v_game,1,'drawing',
      jsonb_build_object(
        'strokes',jsonb_build_array(
          jsonb_build_object(
            'color','#292B2A',
            'width',7,
            'points',jsonb_build_array(jsonb_build_object('x',1.2,'y',0.2))
          )
        )
      )
    );
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Server accepted drawing coordinates outside the canvas';
  END IF;

  PERFORM public.submit_game_entry(v_game,1,'drawing',v_valid_drawing);
  IF NOT EXISTS (
    SELECT 1 FROM public.game_entries
    WHERE match_game_id=v_game AND round_no=1
      AND player_id=v_artist AND entry_key='drawing'
      AND jsonb_array_length(payload -> 'strokes')=1
  ) THEN
    RAISE EXCEPTION 'Artist drawing was not persisted';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_first_user::text,false);
  v_submit := public.submit_game_entry(v_game,1,'guess','{"text":"неправильный ответ"}'::jsonb);
  IF coalesce((v_submit ->> 'is_correct')::boolean,true) THEN
    RAISE EXCEPTION 'An incorrect drawing guess was marked as correct';
  END IF;

  v_submit := public.submit_game_entry(
    v_game,1,'guess',jsonb_build_object('text',v_secret ->> 'answer')
  );
  IF NOT coalesce((v_submit ->> 'is_correct')::boolean,false)
     OR (v_submit ->> 'place')::integer <> 1 THEN
    RAISE EXCEPTION 'First correct drawing guess did not receive first place';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_second_user::text,false);
  v_submit := public.submit_game_entry(
    v_game,1,'guess',jsonb_build_object('text',v_secret ->> 'answer')
  );
  IF NOT coalesce((v_submit ->> 'is_correct')::boolean,false)
     OR (v_submit ->> 'place')::integer <> 2 THEN
    RAISE EXCEPTION 'Second correct drawing guess did not receive second place';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_game_round(v_game,1);
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);

  SELECT points,match_points INTO v_points,v_match_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_first;
  IF v_points <> 3 OR v_match_points <> 10 THEN
    RAISE EXCEPTION 'First drawing guess score is incorrect';
  END IF;

  SELECT points,match_points INTO v_points,v_match_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_second;
  IF v_points <> 2 OR v_match_points <> 6 THEN
    RAISE EXCEPTION 'Second drawing guess score or tie conversion is incorrect';
  END IF;

  SELECT points,match_points INTO v_points,v_match_points
  FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_artist;
  IF v_points <> 2 OR v_match_points <> 6 THEN
    RAISE EXCEPTION 'Artist did not receive one point per correct guesser';
  END IF;
END;
$draw_flow$;


-- Exercise player submissions, phase changes, reveal and server scoring in the
-- remaining five games. These flows run against the disposable CI database.
DO $remaining_games$
DECLARE
  v_host uuid := gen_random_uuid();
  v_p1_user uuid := gen_random_uuid();
  v_p2_user uuid := gen_random_uuid();
  v_p1 uuid;
  v_p2 uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_data jsonb;
  v_options jsonb;
  v_word_id text;
  v_answer text;
  v_role text;
  v_state jsonb;
  v_points integer;
  v_match_points numeric;
  v_schedule_one jsonb;
  v_schedule_two jsonb;
  v_secret jsonb;
  v_host_denied boolean := false;
  v_rejected boolean;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_p1_user),(v_p2_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  -- DRAW & GUESS: artist receives three private choices, selects one, and
  -- another player submits a correct answer; artist and guesser both score.
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('981001',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Artist') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'Guesser') RETURNING id INTO v_p2;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['draw-guess'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'draw-guess',1,'active','word-selection',
    jsonb_build_object('round_no',1,'artist_player_id',v_p1,'difficulty','easy'))
  RETURNING id INTO v_game;

  PERFORM public.host_prepare_draw_word_options(v_game,1,'easy');
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.get_artist_draw_word_options(v_game);
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'A non-artist player could read private drawing word options';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_options := public.get_artist_draw_word_options(v_game);
  IF jsonb_array_length(v_options) <> 3 THEN
    RAISE EXCEPTION 'The artist did not receive exactly three private word options';
  END IF;
  v_word_id := v_options -> 0 ->> 'id';
  SELECT answer INTO v_answer FROM public.draw_word_bank WHERE id=v_word_id;
  v_data := public.submit_game_entry(v_game,1,'secret-word',jsonb_build_object('word_id',v_word_id));
  IF v_data ->> 'entry_id' IS NULL THEN
    RAISE EXCEPTION 'The artist word selection was not saved';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_set_game_phase(v_game,'drawing-guessing',60,
    jsonb_build_object('round_no',1,'artist_player_id',v_p1,'stage','drawing-guessing'));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  v_data := public.submit_game_entry(v_game,1,'guess',jsonb_build_object('text',v_answer));
  IF coalesce((v_data ->> 'is_correct')::boolean,false) IS NOT TRUE
     OR (v_data ->> 'place')::integer <> 1 THEN
    RAISE EXCEPTION 'A valid drawing guess was not accepted as first place';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_game_round(v_game,1);
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 1 THEN RAISE EXCEPTION 'The artist did not receive one point per correct guess'; END IF;
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 3 THEN RAISE EXCEPTION 'The first correct guess did not receive three points'; END IF;

  -- BLUFF MASTER: secret role is issued to the storyteller, the story is only
  -- published when HOST moves to voting, and the fact appears after reveal.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('981002',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Storyteller') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'Detector') RETURNING id INTO v_p2;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['bluff-master'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'bluff-master',1,'active','story',
    jsonb_build_object('round_no',1,'storyteller_player_id',v_p1,'question','Почему у осьминога три сердца?'))
  RETURNING id INTO v_game;
  PERFORM public.host_prepare_bluff_fact(v_game,1,'BF-001');

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_data := public.submit_game_entry(
    v_game,1,'private-role',
    jsonb_build_object('role','admin','truth','forged fact')
  );
  SELECT payload ->> 'role' INTO v_role FROM public.game_entries
  WHERE match_game_id=v_game AND round_no=1 AND player_id=v_p1 AND entry_key='private-role';
  IF v_role NOT IN ('truth','bluff') THEN
    RAISE EXCEPTION 'The storyteller did not receive a valid private role';
  END IF;
  IF v_data ? 'role' OR v_data ->> 'already_assigned' IS NOT NULL THEN
    RAISE EXCEPTION 'The client was allowed to choose or read the storyteller role in the RPC response';
  END IF;
  v_data := public.submit_game_entry(
    v_game,1,'private-role',jsonb_build_object('role','truth','truth','second attempt')
  );
  IF NOT coalesce((v_data ->> 'already_assigned')::boolean,false) THEN
    RAISE EXCEPTION 'The storyteller could redraw the secret role';
  END IF;
  -- Make the scoring fixture deterministic and verify persuasion as BLUFF.
  UPDATE public.game_entries
  SET payload = jsonb_build_object('role','bluff')
  WHERE match_game_id=v_game AND round_no=1 AND player_id=v_p1 AND entry_key='private-role';
  v_role := 'bluff';

  -- Only the storyteller can obtain the role, and story length is checked by
  -- the database even when callers bypass the phone form.
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'private-role','{}'::jsonb);
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'A non-storyteller player could draw the secret role';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'story',jsonb_build_object('text','   '));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Bluff Master accepted an empty story';
  END IF;

  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'story',jsonb_build_object('text',repeat('x',281)));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Bluff Master accepted a story longer than 280 characters';
  END IF;

  PERFORM public.submit_game_entry(v_game,1,'story',jsonb_build_object('text','У осьминога два сердца помогают жабрам, а третье снабжает остальные органы.'));
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_bluff_story(v_game,1);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF v_state ->> 'story_text' IS NULL OR v_state ? 'revealed_fact' THEN
    RAISE EXCEPTION 'Bluff story visibility or fact privacy is incorrect before voting';
  END IF;
  PERFORM public.host_set_game_phase(v_game,'vote',20,
    v_state || jsonb_build_object('stage','vote'));
  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'ballot',jsonb_build_object('choice',v_role));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'The storyteller was allowed to vote on their own story';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'ballot',jsonb_build_object('choice',v_role));
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF (v_state ->> 'ballot_count')::integer <> 1
     OR v_state ? 'revealed_fact' THEN
    RAISE EXCEPTION 'HOST ballot progress or unrevealed fact privacy is incorrect';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_game_round(v_game,1);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF v_state -> 'revealed_fact' IS NULL OR v_state ? 'truth' THEN
    RAISE EXCEPTION 'The bluff fact was not safely revealed after voting';
  END IF;
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 1 THEN RAISE EXCEPTION 'The storyteller did not receive one point for convincing one player'; END IF;
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 2 THEN
    RAISE EXCEPTION 'Detective score did not reflect the private storyteller role';
  END IF;

  -- QUIZ CHAOS: answer correctness stays out of the RPC response and public
  -- state until HOST reveals the answer and explanation.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('981003',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Quiz Player One') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'Quiz Player Two') RETURNING id INTO v_p2;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['quiz-chaos'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'quiz-chaos',1,'active','question',
    '{"round_no":1,"question_id":"QZ-001","options":["A","B","C","D"],"is_bonus":false}'::jsonb)
  RETURNING id INTO v_game;
  PERFORM public.host_prepare_quiz_secret(v_game,1,'QZ-001');

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'quiz-answer',jsonb_build_object('choice','9'));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN
    RAISE EXCEPTION 'Quiz accepted an answer option that is not present in the question';
  END IF;

  v_data := public.submit_game_entry(v_game,1,'quiz-answer',jsonb_build_object('choice','1'));
  IF v_data ->> 'is_correct' IS NOT NULL THEN
    RAISE EXCEPTION 'Quiz submission RPC leaked correctness before reveal';
  END IF;
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'quiz-answer',jsonb_build_object('choice','0'));
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF (v_state ->> 'quiz_answer_count')::integer <> 2 THEN
    RAISE EXCEPTION 'HOST answer progress count is incorrect';
  END IF;
  IF v_state ? 'correct_option' OR v_state ? 'revealed_explanation' THEN
    RAISE EXCEPTION 'Quiz answer key was published before reveal';
  END IF;

  -- Question five is the 2x chaos round. Verify its answer is also hidden,
  -- then reveal both rounds and assert the combined 100 + 200 score.
  PERFORM public.host_set_game_phase(
    v_game,'question',15,
    '{"round_no":5,"question_id":"QZ-001","options":["A","B","C","D"],"is_bonus":true}'::jsonb
  );
  PERFORM public.host_prepare_quiz_secret(v_game,5,'QZ-001');
  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  PERFORM public.submit_game_entry(v_game,5,'quiz-answer',jsonb_build_object('choice','1'));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,5,'quiz-answer',jsonb_build_object('choice','0'));

  -- True/false questions use the same guarded answer path with two choices.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_set_game_phase(
    v_game,'question',15,
    '{"round_no":6,"question_id":"QZ-021","question_type":"true-false","options":["Правда","Ложь"],"is_bonus":false}'::jsonb
  );
  PERFORM public.host_prepare_quiz_secret(v_game,6,'QZ-021');
  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  PERFORM public.submit_game_entry(v_game,6,'quiz-answer',jsonb_build_object('choice','0'));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,6,'quiz-answer',jsonb_build_object('choice','1'));

  -- Visual puzzles share the same answer-key privacy and validation.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_set_game_phase(
    v_game,'question',15,
    '{"round_no":7,"question_id":"QZ-024","question_type":"visual","visual_prompt":"🐝 + 🌼 + 🌼","options":["Пчела собирает нектар","Пчела строит улей","Дождь","Ночь"],"is_bonus":false}'::jsonb
  );
  PERFORM public.host_prepare_quiz_secret(v_game,7,'QZ-024');
  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  PERFORM public.submit_game_entry(v_game,7,'quiz-answer',jsonb_build_object('choice','0'));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,7,'quiz-answer',jsonb_build_object('choice','1'));

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_reveal_game_round(v_game,1);
  PERFORM public.host_reveal_game_round(v_game,5);
  PERFORM public.host_reveal_game_round(v_game,6);
  PERFORM public.host_reveal_game_round(v_game,7);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF (v_state ->> 'correct_option')::integer <> 0 OR v_state ->> 'revealed_explanation' IS NULL
     OR v_state ->> 'question_type' <> 'visual' OR v_state ->> 'visual_prompt' IS NULL THEN
    RAISE EXCEPTION 'Visual question or answer explanation was not published correctly';
  END IF;
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 500 THEN RAISE EXCEPTION 'Quiz formats and 2x round did not award the expected 500 points'; END IF;
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 0 THEN RAISE EXCEPTION 'Incorrect quiz answers unexpectedly awarded points'; END IF;

  -- WHAT WOULD YOU DO: hero chooses privately, another player predicts, then
  -- server awards the hero and the correct predictor their separate points.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('981004',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Hero') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'Predictor') RETURNING id INTO v_p2;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['what-would-you-do'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'what-would-you-do',1,'active','hero-choice',
    jsonb_build_object('round_no',1,'hero_player_id',v_p1,'options',jsonb_build_array('A','B','C','D')))
  RETURNING id INTO v_game;
  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'hero-choice',jsonb_build_object('choice','2'));
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.host_set_game_phase(v_game,'predictions',20,
    jsonb_build_object('round_no',1,'hero_player_id',v_p1,'options',jsonb_build_array('A','B','C','D')));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'prediction',jsonb_build_object('choice','2'));
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF (v_state ->> 'prediction_count')::integer <> 1 THEN
    RAISE EXCEPTION 'HOST prediction progress count is incorrect';
  END IF;
  PERFORM public.host_reveal_game_round(v_game,1);
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 1 THEN RAISE EXCEPTION 'Hero did not receive one point for a correct prediction'; END IF;
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 2 THEN RAISE EXCEPTION 'Correct prediction did not award two points'; END IF;

  -- REACTION BATTLE: false starts are recorded with no time, valid local
  -- reaction measurements are ranked, and only valid presses score.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('981005',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p1_user,'Too Early') RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_p2_user,'On Time') RETURNING id INTO v_p2;
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['reaction-battle'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,phase_started_at,phase_duration_seconds,public_state)
  VALUES(v_match,'reaction-battle',1,'active','signal',clock_timestamp(),9,
    '{"round_no":1,"round_total":3}'::jsonb)
  RETURNING id INTO v_game;

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_schedule_one := public.get_reaction_schedule(v_game,1);

  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  v_schedule_two := public.get_reaction_schedule(v_game,1);
  IF v_schedule_one ->> 'signal_at' <> v_schedule_two ->> 'signal_at'
     OR coalesce(v_schedule_one ->> 'false_cue_at','') <> coalesce(v_schedule_two ->> 'false_cue_at','') THEN
    RAISE EXCEPTION 'Players received different reaction cue schedules';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  SELECT payload INTO v_secret
  FROM public.game_secrets
  WHERE match_game_id=v_game AND round_no=1 AND secret_key='reaction-schedule';
  IF v_secret IS NULL
     OR v_secret ->> 'signal_at' IS NULL
     OR (SELECT public_state ? 'reaction_schedule' FROM public.match_games WHERE id=v_game) THEN
    RAISE EXCEPTION 'Reaction schedule was not stored privately';
  END IF;

  BEGIN
    PERFORM public.get_reaction_schedule(v_game,1);
  EXCEPTION WHEN raise_exception THEN
    v_host_denied := true;
  END;
  IF NOT v_host_denied THEN
    RAISE EXCEPTION 'HOST without a player seat was allowed to receive a reaction schedule';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_p1_user::text,false);
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'reaction-result',
      jsonb_build_object('false_start',true,'reaction_ms',25));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN RAISE EXCEPTION 'A false start with a reaction time was accepted'; END IF;
  v_rejected := false;
  BEGIN
    PERFORM public.submit_game_entry(v_game,1,'reaction-result',
      jsonb_build_object('false_start',false,'reaction_ms',6000));
  EXCEPTION WHEN raise_exception THEN
    v_rejected := true;
  END;
  IF NOT v_rejected THEN RAISE EXCEPTION 'An impossible reaction time above five seconds was accepted'; END IF;
  PERFORM public.submit_game_entry(v_game,1,'reaction-result',
    jsonb_build_object('false_start',true,'reaction_ms',null));
  PERFORM set_config('request.jwt.claim.sub',v_p2_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'reaction-result',
    jsonb_build_object('false_start',false,'reaction_ms',125));
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_game;
  IF (v_state ->> 'reaction_count')::integer <> 2 THEN
    RAISE EXCEPTION 'HOST reaction progress count is incorrect';
  END IF;
  PERFORM public.host_reveal_game_round(v_game,1);
  PERFORM public.host_finish_match_game(v_game,'[]'::jsonb);
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p1;
  IF v_points <> 0 THEN RAISE EXCEPTION 'False start should not receive reaction points'; END IF;
  SELECT points INTO v_points FROM public.player_game_results
  WHERE match_game_id=v_game AND player_id=v_p2;
  IF v_points <> 3 THEN RAISE EXCEPTION 'Fastest valid reaction did not receive three points'; END IF;
END;
$remaining_games$;

 
-- Funny Answers prompts stay server-side; the judge sees a shuffled deck
-- without metadata revealing which cards are real and which are decoys.
DO $funny_prompt_smoke$
DECLARE
  v_host uuid := gen_random_uuid();
  v_judge_user uuid := gen_random_uuid();
  v_answer_user uuid := gen_random_uuid();
  v_judge uuid;
  v_room uuid;
  v_match uuid;
  v_game uuid;
  v_prompt jsonb;
  v_secret jsonb;
  v_cards jsonb;
  v_denied boolean := false;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_judge_user),(v_answer_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('950002',v_host,'in_match',2) RETURNING id INTO v_room;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_judge_user,'Judge') RETURNING id INTO v_judge;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_answer_user,'Answerer');
  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['funny-answers'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(match_id,game_key,position,status,phase_key,public_state)
  VALUES(v_match,'funny-answers',1,'active','category-selection',
    jsonb_build_object('round_no',1,'judge_player_id',v_judge))
  RETURNING id INTO v_game;

  v_prompt := public.host_pick_funny_prompt(v_game,1,'relationships',ARRAY[]::text[]);
  IF v_prompt ->> 'id' IS NULL OR v_prompt ->> 'question' IS NULL OR v_prompt ? 'decoys' THEN
    RAISE EXCEPTION 'Funny Answers exposed decoys with the selected prompt';
  END IF;
  SELECT payload INTO v_secret FROM public.game_secrets
  WHERE match_game_id=v_game AND round_no=1 AND secret_key='funny-prompt';
  IF jsonb_array_length(v_secret -> 'decoys') <> 4 THEN
    RAISE EXCEPTION 'Funny Answers decoys were not kept server-side';
  END IF;

  UPDATE public.match_games SET phase_key='answer-writing',
    phase_started_at=clock_timestamp(),phase_duration_seconds=60,
    public_state=public_state || jsonb_build_object('question',v_prompt ->> 'question')
  WHERE id=v_game;
  PERFORM set_config('request.jwt.claim.sub',v_answer_user::text,false);
  PERFORM public.submit_game_entry(v_game,1,'answer',jsonb_build_object('text','Мой настоящий ответ'));

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  UPDATE public.match_games SET phase_key='vote',
    phase_started_at=clock_timestamp(),phase_duration_seconds=20 WHERE id=v_game;
  v_cards := public.host_prepare_funny_cards(v_game,1,ARRAY[]::text[]);
  IF (v_cards ->> 'card_count')::integer <> 2 THEN
    RAISE EXCEPTION 'Funny Answers did not combine a player answer with a decoy';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_judge_user::text,false);
  v_cards := public.get_funny_vote_cards(v_game);
  IF jsonb_array_length(v_cards) <> 2 OR EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_cards) card WHERE card ? 'kind'
  ) THEN
    RAISE EXCEPTION 'Judge could identify real answers versus decoys';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_answer_user::text,false);
  BEGIN
    PERFORM public.get_funny_vote_cards(v_game);
  EXCEPTION WHEN raise_exception THEN
    v_denied := true;
  END;
  IF NOT v_denied THEN
    RAISE EXCEPTION 'Non-judge player can read the anonymous vote deck';
  END IF;
END;
$funny_prompt_smoke$;

 
-- HOST may skip timed player-choice stages early; automatic timeouts use the
-- same guarded, host-only functions after the timer expires.
DO $manual_skip_smoke$
DECLARE
  v_host uuid := gen_random_uuid();
  v_artist_user uuid := gen_random_uuid();
  v_hero_user uuid := gen_random_uuid();
  v_artist uuid;
  v_hero uuid;
  v_room uuid;
  v_match uuid;
  v_draw_game uuid;
  v_what_game uuid;
  v_word_ids text[];
  v_state jsonb;
  v_choice integer;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_artist_user),(v_hero_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('960002',v_host,'in_match',2) RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_artist_user,'Artist') RETURNING id INTO v_artist;
  INSERT INTO public.players(room_id,user_id,nickname)
  VALUES(v_room,v_hero_user,'Hero') RETURNING id INTO v_hero;

  SELECT array_agg(id) INTO v_word_ids
  FROM (
    SELECT id FROM public.draw_word_bank
    WHERE difficulty='easy'
    ORDER BY id
    LIMIT 3
  ) words;
  IF coalesce(array_length(v_word_ids,1),0) <> 3 THEN
    RAISE EXCEPTION 'Three drawing choices were not seeded';
  END IF;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['draw-guess'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(
    match_id,game_key,position,status,phase_key,phase_started_at,
    phase_duration_seconds,public_state
  )
  VALUES(
    v_match,'draw-guess',1,'active','word-selection',clock_timestamp(),
    30,jsonb_build_object(
      'round_no',1,'artist_player_id',v_artist,'word_option_ids',to_jsonb(v_word_ids)
    )
  ) RETURNING id INTO v_draw_game;

  -- Timer is deliberately still running: HOST's explicit skip must work now.
  PERFORM public.host_auto_select_artist_word(v_draw_game,1,true);
  IF NOT EXISTS (
    SELECT 1 FROM public.game_entries
    WHERE match_game_id=v_draw_game AND round_no=1
      AND player_id=v_artist AND entry_key='secret-word'
      AND payload ->> 'word_id'=ANY(v_word_ids)
  ) THEN
    RAISE EXCEPTION 'HOST could not skip drawing-word selection before timeout';
  END IF;
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_draw_game;
  IF NOT coalesce((v_state ->> 'word_ready')::boolean,false) THEN
    RAISE EXCEPTION 'Drawing word auto-selection did not update public progress';
  END IF;

  INSERT INTO public.matches(room_id,status,selected_game_keys,current_game_position)
  VALUES(v_room,'in_progress',ARRAY['what-would-you-do'],1) RETURNING id INTO v_match;
  INSERT INTO public.match_games(
    match_id,game_key,position,status,phase_key,phase_started_at,
    phase_duration_seconds,public_state
  )
  VALUES(
    v_match,'what-would-you-do',1,'active','hero-choice',clock_timestamp(),
    30,jsonb_build_object(
      'round_no',1,'hero_player_id',v_hero,
      'options',jsonb_build_array('A','B','C','D')
    )
  ) RETURNING id INTO v_what_game;

  PERFORM public.host_auto_select_hero_choice(v_what_game,1,true);
  SELECT (payload ->> 'choice')::integer INTO v_choice
  FROM public.game_entries
  WHERE match_game_id=v_what_game AND round_no=1
    AND player_id=v_hero AND entry_key='hero-choice';
  IF v_choice IS NULL OR v_choice NOT BETWEEN 0 AND 3 THEN
    RAISE EXCEPTION 'HOST could not skip hero choice before timeout';
  END IF;
  SELECT public_state INTO v_state FROM public.match_games WHERE id=v_what_game;
  IF NOT coalesce((v_state ->> 'hero_choice_submitted')::boolean,false) THEN
    RAISE EXCEPTION 'Hero auto-selection did not update public progress';
  END IF;
END;
$manual_skip_smoke$;


-- Room timer settings must validate, persist, and reach the selected mini-games.
DO $settings_flow$
DECLARE
  v_host uuid := gen_random_uuid();
  v_p1_user uuid := gen_random_uuid();
  v_p2_user uuid := gen_random_uuid();
  v_room uuid;
  v_match uuid;
  v_p1 uuid;
  v_p2 uuid;
  v_durations jsonb := jsonb_build_object(
    'funny-answers',jsonb_build_object('answer_seconds',60,'vote_seconds',20),
    'draw-guess',jsonb_build_object('draw_seconds',90),
    'bluff-master',jsonb_build_object('answer_seconds',60,'vote_seconds',20),
    'quiz-chaos',jsonb_build_object('question_seconds',30,'question_count',15),
    'what-would-you-do',jsonb_build_object('choice_seconds',30,'prediction_seconds',30),
    'reaction-battle',jsonb_build_object('rounds',7)
  );
  v_game_settings jsonb;
  v_room_settings jsonb;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_p1_user),(v_p2_user);
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);

  INSERT INTO public.rooms(code,host_user_id,status,max_players,settings)
  VALUES('990001',v_host,'lobby',2,public.default_game_settings())
  RETURNING id INTO v_room;

  PERFORM public.update_room_settings(
    v_room,jsonb_build_object('game_durations',v_durations)
  );
  PERFORM public.host_set_room_game_options(
    v_room,'all',jsonb_build_object('draw_hints',true)
  );

  SELECT settings INTO v_room_settings
  FROM public.rooms WHERE id=v_room;
  IF v_room_settings -> 'game_durations' -> 'draw-guess' ->> 'draw_seconds' <> '90'
     OR v_room_settings ->> 'content_mode' <> 'all'
     OR coalesce((v_room_settings -> 'game_options' ->> 'draw_hints')::boolean,false) <> true THEN
    RAISE EXCEPTION 'Room settings were not saved or independent options were lost';
  END IF;

  INSERT INTO public.players(room_id,user_id,nickname,is_ready,is_connected)
  VALUES(v_room,v_p1_user,'Timer Player One',true,true) RETURNING id INTO v_p1;
  INSERT INTO public.players(room_id,user_id,nickname,is_ready,is_connected)
  VALUES(v_room,v_p2_user,'Timer Player Two',true,true) RETURNING id INTO v_p2;

  v_match := public.start_match_voting(v_room);

  INSERT INTO public.match_game_votes(match_id,player_id,game_key)
  SELECT v_match,pid,gkey
  FROM (VALUES (v_p1),(v_p2)) AS players(pid)
  CROSS JOIN (VALUES
    ('funny-answers'),('draw-guess'),('bluff-master'),
    ('quiz-chaos'),('what-would-you-do')
  ) AS games(gkey);

  PERFORM public.finalize_game_selection(v_match);

  SELECT settings INTO v_game_settings
  FROM public.match_games
  WHERE match_id=v_match AND game_key='draw-guess';
  IF v_game_settings ->> 'draw_seconds' <> '90' THEN
    RAISE EXCEPTION 'Saved draw timer did not reach the match game settings: %',v_game_settings;
  END IF;

  SELECT settings INTO v_game_settings
  FROM public.match_games
  WHERE match_id=v_match AND game_key='quiz-chaos';
  IF v_game_settings ->> 'question_seconds' <> '30'
     OR v_game_settings ->> 'question_count' <> '15' THEN
    RAISE EXCEPTION 'Saved quiz settings did not reach the match game settings: %',v_game_settings;
  END IF;
END;
$settings_flow$;

-- Presence recovery: browser exits are best-effort; the next authorized
-- heartbeat must mark players stale for more than 90 seconds as disconnected.
DO $presence_recovery$
DECLARE
  v_host uuid := gen_random_uuid();
  v_player_user uuid := gen_random_uuid();
  v_room uuid;
  v_player uuid;
BEGIN
  INSERT INTO auth.users(id) VALUES(v_host),(v_player_user);
  INSERT INTO public.rooms(code,host_user_id,status,max_players)
  VALUES('990002',v_host,'lobby',2)
  RETURNING id INTO v_room;

  INSERT INTO public.players(room_id,user_id,nickname,is_ready,is_connected,last_seen_at)
  VALUES(v_room,v_player_user,'Stale Player',true,true,now()-interval '2 minutes')
  RETURNING id INTO v_player;

  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.heartbeat_room(v_room);

  IF EXISTS (
    SELECT 1 FROM public.players
    WHERE id=v_player AND (is_connected OR is_ready)
  ) THEN
    RAISE EXCEPTION 'Stale player was not marked disconnected by HOST heartbeat';
  END IF;

  PERFORM set_config('request.jwt.claim.sub',v_player_user::text,false);
  PERFORM public.heartbeat_room(v_room);

  IF NOT EXISTS (
    SELECT 1 FROM public.players
    WHERE id=v_player AND is_connected AND last_seen_at > now()-interval '5 seconds'
  ) THEN
    RAISE EXCEPTION 'Player heartbeat did not restore connected presence';
  END IF;

  -- Closing a room must clear presence without deleting player history.
  PERFORM set_config('request.jwt.claim.sub',v_host::text,false);
  PERFORM public.close_room(v_room);

  IF NOT EXISTS (
    SELECT 1 FROM public.players
    WHERE id=v_player AND NOT is_connected AND NOT is_ready
  ) THEN
    RAISE EXCEPTION 'Closing a room did not clear player presence';
  END IF;
END;
$presence_recovery$;
