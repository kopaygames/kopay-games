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

export async function getRoomSnapshot(roomId, playerId) {
  ensureSupabase()

  const roomResult = await supabase
    .from('rooms')
    .select('id, code, status, max_players, created_at')
    .eq('id', roomId)
    .single()

  if (roomResult.error) throw roomResult.error

  const playersResult = await supabase
    .from('players')
    .select('id, user_id, nickname, avatar_id, is_host, is_ready, is_connected, total_score, joined_at')
    .eq('room_id', roomId)
    .order('joined_at', { ascending: true })

  if (playersResult.error) throw playersResult.error

  const matchesResult = await supabase
    .from('matches')
    .select('id, status, selected_game_keys, current_game_position, created_at')
    .eq('room_id', roomId)
    .order('created_at', { ascending: false })
    .limit(1)

  if (matchesResult.error) throw matchesResult.error

  const match = matchesResult.data?.[0] || null
  let myVotes = []
  let selectedGames = []

  if (match?.status === 'voting') {
    const votesResult = await supabase
      .from('match_game_votes')
      .select('game_key')
      .eq('match_id', match.id)
      .eq('player_id', playerId)

    if (votesResult.error) throw votesResult.error
    myVotes = (votesResult.data || []).map((vote) => vote.game_key)
  }

  if (match?.status === 'in_progress' || match?.status === 'finished') {
    const gamesResult = await supabase
      .from('match_games')
      .select('game_key, position, status')
      .eq('match_id', match.id)
      .order('position', { ascending: true })

    if (gamesResult.error) throw gamesResult.error
    selectedGames = gamesResult.data || []
  }

  return {
    room: roomResult.data,
    players: playersResult.data || [],
    match,
    myVotes,
    selectedGames
  }
}

export async function setPlayerReady(roomId, isReady) {
  ensureSupabase()
  const { error } = await supabase.rpc('set_player_ready', {
    p_room_id: roomId,
    p_is_ready: isReady
  })
  if (error) throw error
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
    .subscribe((status) => {
      if (onStatus) onStatus(status)
    })

  return () => {
    supabase.removeChannel(channel)
  }
}
