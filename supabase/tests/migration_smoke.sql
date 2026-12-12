DO $$
DECLARE
  v_function text;
  v_policy_count integer;
BEGIN
  IF to_regclass('public.game_entries') IS NULL THEN
    RAISE EXCEPTION 'game_entries table was not created';
  END IF;

  IF to_regclass('public.game_secrets') IS NULL THEN
    RAISE EXCEPTION 'game_secrets table was not created';
  END IF;

  IF to_regclass('public.draw_word_bank') IS NULL
     OR to_regclass('public.bluff_fact_bank') IS NULL
     OR to_regclass('public.quiz_answer_bank') IS NULL THEN
    RAISE EXCEPTION 'One or more private game content banks are missing';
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
    'get_artist_draw_word_options',
    'host_prepare_bluff_fact',
    'host_reveal_bluff_story',
    'host_prepare_quiz_secret',
    'host_show_draw_hint'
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

  SELECT count(*) INTO v_policy_count
  FROM pg_policies
  WHERE schemaname='public'
    AND tablename IN ('game_entries','game_secrets');

  IF v_policy_count < 2 THEN
    RAISE EXCEPTION 'Expected private game-data RLS policies were not created';
  END IF;

  IF position(
    'scored_server_side',
    pg_get_functiondef('public.host_finish_match_game(uuid,jsonb)'::regprocedure)
  ) = 0 THEN
    RAISE EXCEPTION 'The final score RPC is not using the server-side scoring implementation';
  END IF;
END;
$$;

SELECT
  'KOPAY GAMES migration smoke test passed' AS result,
  (SELECT count(*) FROM draw_word_bank) AS draw_words,
  (SELECT count(*) FROM bluff_fact_bank) AS bluff_facts,
  (SELECT count(*) FROM quiz_answer_bank) AS quiz_answers;
