import { supabase, signInAsGuest } from '../lib/supabase.js'

function ensureSupabase() {
  if (!supabase) {
    throw new Error('Supabase ещё не настроен. Проверь настройки проекта.')
  }
}

export async function createRoom(nickname, maxPlayers) {
  ensureSupabase()
  await signInAsGuest()

  const { data, error } = await supabase.rpc('create_room', {
    p_nickname: nickname,
    p_avatar_id: 'spark',
    p_max_players: maxPlayers
  })

  if (error) throw error
  return data
}

export async function joinRoom(code, nickname) {
  ensureSupabase()
  await signInAsGuest()

  const { data, error } = await supabase.rpc('join_room', {
    p_code: code,
    p_nickname: nickname,
    p_avatar_id: 'spark'
  })

  if (error) throw error
  return data
}

export async function getRoomSnapshot(roomId, playerId, isHost = false) {
  ensureSupabase()

  const roomResult = await supabase
    .from('rooms')
    .select('id, code, host_nickname, host_last_seen_at, status, max_players, settings, created_at')
    .eq('id', roomId)
    .single()

  if (roomResult.error) throw roomResult.error

  const playersResult = await supabase
    .from('players')
    .select('id, user_id, nickname, avatar_id, is_ready, is_connected, age_confirmed, total_score, joined_at')
    .eq('room_id', roomId)
    .order('joined_at', { ascending: true })

  if (playersResult.error) throw playersResult.error

  const matchesResult = await supabase
    .from('matches')
    .select('id, status, selected_game_keys, current_game_position, settings, created_at')
    .eq('room_id', roomId)
    .order('created_at', { ascending: false })
    .limit(1)

  if (matchesResult.error) throw matchesResult.error

  const match = matchesResult.data?.[0] || null
  let myVotes = []
  let allVotes = []
  let selectedGames = []
  let currentGame = null
  let gameEntries = []
  let gameResults = []
  let drawWordOptions = []
  let funnyVoteCards = []

  if (match?.status === 'voting') {
    let votesQuery = supabase
      .from('match_game_votes')
      .select(isHost ? 'player_id, game_key' : 'game_key')
      .eq('match_id', match.id)

    if (!isHost) votesQuery = votesQuery.eq('player_id', playerId)

    const votesResult = await votesQuery
    if (votesResult.error) throw votesResult.error

    if (isHost) {
      allVotes = votesResult.data || []
    } else {
      myVotes = (votesResult.data || []).map((vote) => vote.game_key)
    }
  }

  if (match?.status === 'in_progress' || match?.status === 'finished') {
    const gamesResult = await supabase
      .from('match_games')
      .select('id, game_key, position, status, settings, phase_key, phase_started_at, phase_duration_seconds, phase_paused_at, paused_remaining_seconds, public_state, started_at, finished_at')
      .eq('match_id', match.id)
      .order('position', { ascending: true })

    if (gamesResult.error) throw gamesResult.error
    selectedGames = gamesResult.data || []
    currentGame = selectedGames.find((game) => game.position === match.current_game_position) || selectedGames[0] || null

    if (selectedGames.length) {
      const matchGameIds = selectedGames.map((game) => game.id)
      const resultsResult = await supabase
        .from('player_game_results')
        .select('match_game_id, player_id, points, match_points, result_data')
        .in('match_game_id', matchGameIds)
      if (resultsResult.error) throw resultsResult.error
      gameResults = resultsResult.data || []
    }

    if (currentGame) {
      const entriesResult = await supabase
        .from('game_entries')
        .select('id, match_game_id, round_no, player_id, entry_key, payload, card_token, is_revealed, submitted_at, updated_at')
        .eq('match_game_id', currentGame.id)
        .order('round_no', { ascending: true })
        .order('submitted_at', { ascending: true })
      if (entriesResult.error) throw entriesResult.error
      gameEntries = entriesResult.data || []

      if (
        !isHost &&
        currentGame.game_key === 'draw-guess' &&
        currentGame.phase_key === 'word-selection' &&
        currentGame.public_state?.artist_player_id === playerId
      ) {
        const wordsResult = await supabase.rpc('get_artist_draw_word_options', {
          p_match_game_id: currentGame.id
        })
        if (wordsResult.error) throw wordsResult.error
        drawWordOptions = wordsResult.data || []
      }

      if (
        currentGame.game_key === 'funny-answers' &&
        currentGame.phase_key === 'vote' &&
        (isHost || currentGame.public_state?.judge_player_id === playerId)
      ) {
        const cardsResult = await supabase.rpc('get_funny_vote_cards', {
          p_match_game_id: currentGame.id
        })
        if (cardsResult.error) throw cardsResult.error
        funnyVoteCards = cardsResult.data || []
      }
    }
  }

  return {
    room: roomResult.data,
    players: playersResult.data || [],
    match,
    myVotes,
    allVotes,
    selectedGames,
    currentGame,
    gameEntries,
    gameResults,
    drawWordOptions,
    funnyVoteCards
  }
}

export async function confirmRoomAge(roomId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('confirm_room_age', {
    p_room_id: roomId
  })
  if (error) throw error
  return data
}

export async function setPlayerReady(roomId, isReady) {
  ensureSupabase()
  const { error } = await supabase.rpc('set_player_ready', {
    p_room_id: roomId,
    p_is_ready: isReady
  })
  if (error) throw error
}

export async function updateRoomSettings(roomId, settings) {
  ensureSupabase()
  const existingResult = await supabase
    .from('rooms')
    .select('settings')
    .eq('id', roomId)
    .single()
  if (existingResult.error) throw existingResult.error
  const existingSettings = existingResult.data?.settings || {}

  const { data, error } = await supabase.rpc('update_room_settings', {
    p_room_id: roomId,
    p_settings: { game_durations: settings.game_durations || settings }
  })
  if (error) throw error

  // The legacy timing RPC replaces the settings object. Restore the independent
  // age mode and drawing-hint option immediately after saving timing values.
  const contentMode = settings.content_mode || existingSettings.content_mode || 'all'
  const gameOptions = settings.game_options || existingSettings.game_options || { draw_hints: true }
  await hostSetRoomGameOptions(roomId, contentMode, gameOptions)
  return data
}

export async function hostSetRoomGameOptions(roomId, contentMode = 'all', gameOptions = {}) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_set_room_game_options', {
    p_room_id: roomId,
    p_content_mode: contentMode,
    p_game_options: gameOptions
  })
  if (error) throw error
  return data
}

export async function hostPrepareDrawWordOptions(matchGameId, roundNo, difficulty) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_prepare_draw_word_options', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_difficulty: difficulty
  })
  if (error) throw error
  return data
}

export async function hostAutoSelectArtistWord(matchGameId, roundNo, allowEarly = false) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_auto_select_artist_word', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_allow_early: allowEarly
  })
  if (error) throw error
  return data
}

export async function hostAutoSelectHeroChoice(matchGameId, roundNo, allowEarly = false) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_auto_select_hero_choice', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_allow_early: allowEarly
  })
  if (error) throw error
  return data
}

export async function hostPickFunnyPrompt(matchGameId, roundNo, category, usedIds = []) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_pick_funny_prompt', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_category: category,
    p_used_ids: usedIds
  })
  if (error) throw error
  return data || { available: false }
}

export async function hostPickAdultFunnyPrompt(matchGameId, roundNo, category, usedIds = []) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_pick_adult_funny_prompt', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_category: category,
    p_used_ids: usedIds
  })
  if (error) throw error
  return data || { available: false }
}

export async function hostPickAdultWhatScenario(matchGameId, usedIds = []) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_pick_adult_what_scenario', {
    p_match_game_id: matchGameId,
    p_used_ids: usedIds
  })
  if (error) throw error
  return data || { available: false }
}

export async function hostPrepareBluffFact(matchGameId, roundNo, factId) {
  ensureSupabase()
  const { error } = await supabase.rpc('host_prepare_bluff_fact', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_fact_id: factId
  })
  if (error) throw error
}

export async function hostPrepareQuizSecret(matchGameId, roundNo, questionId) {
  ensureSupabase()
  const { error } = await supabase.rpc('host_prepare_quiz_secret', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_question_id: questionId
  })
  if (error) throw error
}

export async function getReactionSchedule(matchGameId, roundNo) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('get_reaction_schedule', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo
  })
  if (error) throw error
  return data
}

export async function hostShowDrawHint(matchGameId, roundNo) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_show_draw_hint', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo
  })
  if (error) throw error
  return data
}

export async function hostRevealBluffStory(matchGameId, roundNo) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_reveal_bluff_story', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo
  })
  if (error) throw error
  return data
}

export async function startMatchVoting(roomId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('start_match_voting', {
    p_room_id: roomId
  })
  if (error) throw error
  return data
}

export async function submitGameVotes(matchId, gameKeys) {
  ensureSupabase()
  const { error } = await supabase.rpc('submit_game_votes', {
    p_match_id: matchId,
    p_game_keys: gameKeys
  })
  if (error) throw error
}

export async function finalizeGameSelection(matchId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('finalize_game_selection', {
    p_match_id: matchId
  })
  if (error) throw error
  return data
}

export async function startMatchGamePhase(matchGameId, phaseKey, durationSeconds) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('start_match_game_phase', {
    p_match_game_id: matchGameId,
    p_phase_key: phaseKey,
    p_duration_seconds: durationSeconds
  })
  if (error) throw error
  return data
}

export async function hostStartMatchGame(matchId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_start_match_game', {
    p_match_id: matchId
  })
  if (error) throw error
  return data
}

export async function hostSetGamePhase(matchGameId, phaseKey, durationSeconds, publicState, gameStatus = 'active') {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_set_game_phase', {
    p_match_game_id: matchGameId,
    p_phase_key: phaseKey,
    p_duration_seconds: durationSeconds == null ? null : durationSeconds,
    p_public_state: publicState || {},
    p_game_status: gameStatus
  })
  if (error) throw error
  return data
}

export async function hostPauseMatchGame(matchGameId, paused) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_pause_match_game', {
    p_match_game_id: matchGameId,
    p_paused: paused
  })
  if (error) throw error
  return data
}

export async function submitGameEntry(matchGameId, roundNo, entryKey, payload) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('submit_game_entry', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_entry_key: entryKey,
    p_payload: payload || {}
  })
  if (error) throw error
  return data
}

export async function hostSetGameSecret(matchGameId, roundNo, secretKey, payload) {
  ensureSupabase()
  const { error } = await supabase.rpc('host_set_game_secret', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_secret_key: secretKey,
    p_payload: payload || {}
  })
  if (error) throw error
}

export async function hostPrepareFunnyCards(matchGameId, roundNo, decoys) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_prepare_funny_cards', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo,
    p_decoys: decoys
  })
  if (error) throw error
  return data
}

export async function getFunnyVoteCards(matchGameId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('get_funny_vote_cards', {
    p_match_game_id: matchGameId
  })
  if (error) throw error
  return data || []
}

export async function hostRevealGameRound(matchGameId, roundNo) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_reveal_game_round', {
    p_match_game_id: matchGameId,
    p_round_no: roundNo
  })
  if (error) throw error
  return data
}

export async function hostFinishMatchGame(matchGameId, results) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_finish_match_game', {
    p_match_game_id: matchGameId,
    p_results: results
  })
  if (error) throw error
  return data
}

export async function hostAdvanceMatchGame(matchId) {
  ensureSupabase()
  const { data, error } = await supabase.rpc('host_advance_match_game', {
    p_match_id: matchId
  })
  if (error) throw error
  return data
}

export async function heartbeatRoom(roomId) {
  ensureSupabase()
  const { error } = await supabase.rpc('heartbeat_room', {
    p_room_id: roomId
  })
  if (error) throw error
}

export async function leaveRoom(roomId) {
  ensureSupabase()
  const { error } = await supabase.rpc('leave_room', {
    p_room_id: roomId
  })
  if (error) throw error
}

export async function closeRoom(roomId) {
  ensureSupabase()
  const { error } = await supabase.rpc('close_room', {
    p_room_id: roomId
  })
  if (error) throw error
}

export function watchRoom(roomId, onChange, onStatus) {
  ensureSupabase()

  const channel = supabase
    .channel('kopay-room-' + roomId)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'rooms',
      filter: 'id=eq.' + roomId
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'players',
      filter: 'room_id=eq.' + roomId
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'matches',
      filter: 'room_id=eq.' + roomId
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'match_games'
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'match_game_votes'
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'game_entries'
    }, onChange)
    .on('postgres_changes', {
      event: '*',
      schema: 'public',
      table: 'player_game_results'
    }, onChange)
    .subscribe((status) => {
      if (onStatus) onStatus(status)
    })

  return () => {
    supabase.removeChannel(channel)
  }
}
