import './styles.css'
import {
  createRoom,
  joinRoom,
  getRoomSnapshot,
  setPlayerReady,
  confirmRoomAge,
  updateRoomSettings,
  startMatchVoting,
  submitGameVotes,
  finalizeGameSelection,
  heartbeatRoom,
  leaveRoom,
  closeRoom,
  watchRoom,
  hostSetRoomGameOptions
} from './core/room-api.js'
import { signInAsGuest } from './lib/supabase.js'
import { renderGameHost, renderGamePlayer, bindGameRuntime, runHostGameAction } from './games/runtime.js'

const games = [
  { key: 'funny-answers', n: '01', title: 'Смешные ответы', type: 'КОМЕДИЯ', desc: 'Придумай самый неожиданный ответ.', color: 'violet', icon: '✳' },
  { key: 'draw-guess', n: '02', title: 'Нарисуй и угадай', type: 'ТВОРЧЕСТВО', desc: 'Рисуй на телефоне — пусть остальные поймут.', color: 'cyan', icon: '✎' },
  { key: 'bluff-master', n: '03', title: 'Блеф-мастер', type: 'ПСИХОЛОГИЯ', desc: 'Найди того, кто врёт. Или обмани всех.', color: 'pink', icon: '◈' },
  { key: 'quiz-chaos', n: '04', title: 'Квиз-хаос', type: 'ВИКТОРИНА', desc: 'Знания, скорость и неожиданные повороты.', color: 'orange', icon: '？' },
  { key: 'what-would-you-do', n: '05', title: 'Что бы ты сделал?', type: 'ВЫБОР', desc: 'Узнай, насколько хорошо ты знаешь друзей.', color: 'blue', icon: '⇄' },
  { key: 'reaction-battle', n: '06', title: 'Битва реакции', type: 'АРКАДА', desc: 'Не моргай. Не торопись. Жми первым.', color: 'gold', icon: 'ϟ' }
]

const DEFAULT_SETTINGS = {
  game_durations: {
    'funny-answers': { answer_seconds: 60, vote_seconds: 20 },
    'draw-guess': { draw_seconds: 60, guess_seconds: 45 },
    'bluff-master': { answer_seconds: 45, vote_seconds: 20 },
    'quiz-chaos': { question_seconds: 15, question_count: 10 },
    'what-would-you-do': { choice_seconds: 20, prediction_seconds: 20 },
    'reaction-battle': { rounds: 5 }
  }
}

const timingFields = [
  { game: 'funny-answers', label: 'Время на ответ', key: 'answer_seconds', options: [30, 45, 60, 90], unit: 'сек' },
  { game: 'funny-answers', label: 'Голосование', key: 'vote_seconds', options: [15, 20, 30], unit: 'сек' },
  { game: 'draw-guess', label: 'Рисование и угадывание', key: 'draw_seconds', options: [30, 45, 60, 90], unit: 'сек' },
  { game: 'bluff-master', label: 'Ответы игроков', key: 'answer_seconds', options: [30, 45, 60, 90], unit: 'сек' },
  { game: 'bluff-master', label: 'Голосование', key: 'vote_seconds', options: [15, 20, 30], unit: 'сек' },
  { game: 'quiz-chaos', label: 'На вопрос', key: 'question_seconds', options: [10, 15, 20, 30], unit: 'сек' },
  { game: 'quiz-chaos', label: 'Количество вопросов', key: 'question_count', options: [5, 10, 15], unit: 'шт.' },
  { game: 'what-would-you-do', label: 'Выбор варианта', key: 'choice_seconds', options: [15, 20, 30], unit: 'сек' },
  { game: 'what-would-you-do', label: 'Предсказание', key: 'prediction_seconds', options: [15, 20, 30], unit: 'сек' },
  { game: 'reaction-battle', label: 'Количество раундов', key: 'rounds', options: [3, 5, 7], unit: 'раундов' }
]

const STORAGE_KEY = 'kopay-games-room-v1'
const app = document.querySelector('#app')

let roomSession = null
let roomSnapshot = null
let selectedVoteGames = []
let stopWatchingRoom = null
let heartbeatTimer = null
let clockTimer = null
let isBusy = false
let autoPhaseTransitionToken = null

function escapeHtml(value) {
  return String(value == null ? '' : value).replace(/[&<>"']/g, function (char) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]
  })
}

function settingsForRoom() {
  const saved = roomSnapshot && roomSnapshot.room && roomSnapshot.room.settings
  return saved && saved.game_durations
    ? saved
    : JSON.parse(JSON.stringify(DEFAULT_SETTINGS))
}

function showToast(message, type) {
  const oldToast = document.querySelector('.toast')
  if (oldToast) oldToast.remove()
  const toast = document.createElement('div')
  toast.className = 'toast ' + (type || '')
  toast.textContent = message
  document.body.appendChild(toast)
  window.setTimeout(function () { toast.remove() }, 4200)
}

function renderHome() {
  const cards = games.map(function (game) {
    return '<article class="game-card ' + game.color + '">' +
      '<div class="card-top"><span>' + game.n + ' / ' + game.type + '</span><span class="game-icon">' + game.icon + '</span></div>' +
      '<h3>' + game.title + '</h3><p>' + game.desc + '</p>' +
      '<div class="card-bottom"><span>ВХОДИТ В KOPAY GAMES</span><span>↗</span></div></article>'
  }).join('')

  app.innerHTML =
    '<div class="noise"></div>' +
    '<header class="topbar"><a class="brand" href="#" aria-label="KOPAY GAMES"><span class="brand-mark">K</span><span>KOPAY <i>GAMES</i></span></a>' +
    '<div class="top-meta"><span class="live-dot"></span> PARTY PLATFORM <span class="version">V0.3</span></div></header>' +
    '<main><section class="hero"><div class="eyebrow"><span></span> YOUR GAME NIGHT STARTS HERE</div>' +
    '<h1>ИГРАЙ<br/><span>ВМЕСТЕ.</span></h1>' +
    '<p class="hero-copy">Один большой экран. До четырёх игроков. Шесть способов<br class="desktop"/> проверить вашу дружбу.</p>' +
    '<div class="hero-actions"><button class="primary" id="create-room">Стать HOST <span>↗</span></button>' +
    '<button class="secondary" id="join-room">Войти как игрок</button></div>' +
    '<div class="hero-foot"><span>01 HOST SCREEN</span><span>02 — 04 PLAYERS</span><span>6 ORIGINAL GAMES</span></div>' +
    '<div class="orb orb-one"></div><div class="orb orb-two"></div></section>' +
    '<section class="games-section"><div class="section-head"><div><div class="eyebrow">THE PLAYGROUND</div><h2>ВЫБИРАЙ СВОЙ <span>ХАОС.</span></h2></div>' +
    '<div class="section-count">01—06 <span>/ GAMES</span></div></div><div class="game-grid">' + cards + '</div></section>' +
    '<footer><span class="brand-mini">KOPAY <i>GAMES</i></span><span>MADE FOR GAME NIGHTS.</span><span>© 2026 KOPAY STUDIO</span></footer></main>'

  document.querySelector('#create-room').addEventListener('click', function () { openRoomModal('host') })
  document.querySelector('#join-room').addEventListener('click', function () { openRoomModal('player') })
}

function openRoomModal(mode) {
  const isHost = mode === 'host'
  const extraField = isHost
    ? '<label class="field-label">МАКСИМУМ ИГРОКОВ<select name="maxPlayers" class="field-input"><option value="4">4 игрока</option><option value="3">3 игрока</option><option value="2">2 игрока</option></select></label>' +
      '<label class="field-label">ВОЗРАСТНОЙ КОНТЕНТ<select name="contentMode" id="content-mode" class="field-input"><option value="all">Без 18+ — подходит для смешанной компании</option><option value="18plus">18+ — взрослые шутки и провокационные темы</option></select><small class="field-help">(Содержит взрослые шутки, сексуальные намёки и провокационные темы без графических описаний.)</small></label>' +
      '<label class="checkbox-field"><input type="checkbox" name="drawHints" checked /><span>Подсказки в «Нарисуй и угадай»</span></label>' +
      '<label class="checkbox-field" id="host-age-confirm-wrap" hidden><input type="checkbox" name="hostAgeConfirm" /><span>Мне исполнилось 18 лет</span></label>'
    : '<label class="field-label">КОД КОМНАТЫ<input name="code" id="room-code-input" class="field-input code-input" inputmode="numeric" autocomplete="one-time-code" maxlength="6" pattern="[0-9]{6}" placeholder="000000" required /></label>'

  app.insertAdjacentHTML('beforeend',
    '<div class="modal" id="room-modal" role="dialog" aria-modal="true" aria-labelledby="modal-title">' +
    '<form class="modal-box room-form" id="room-form"><button class="close" type="button" id="close-modal" aria-label="Закрыть">×</button>' +
    '<div class="eyebrow">' + (isHost ? 'HOST SCREEN' : 'PLAYER CONTROLLER') + '</div>' +
    '<h2 id="modal-title">' + (isHost ? 'СОЗДАТЬ КОМНАТУ' : 'ВОЙТИ В КОМНАТУ') + '</h2>' +
    '<p>' + (isHost ? 'Ты будешь ведущим. Игровые места останутся друзьям.' : 'Введи код комнаты, который показывает HOST.') + '</p>' +
    '<label class="field-label">' + (isHost ? 'ИМЯ ВЕДУЩЕГО' : 'ТВОЙ НИКНЕЙМ') +
    '<input name="nickname" class="field-input" maxlength="20" autocomplete="nickname" placeholder="' + (isHost ? 'Например, KOPAY HOST' : 'Например, KOPAY') + '" required /></label>' +
    extraField + '<div class="form-error" id="form-error" role="alert"></div>' +
    '<button class="primary form-submit" type="submit">' + (isHost ? 'Создать комнату' : 'Подключиться') + '<span>↗</span></button></form></div>'
  )

  const modal = document.querySelector('#room-modal')
  const form = document.querySelector('#room-form')
  document.querySelector('#close-modal').addEventListener('click', function () { modal.remove() })
  modal.addEventListener('click', function (event) { if (event.target === modal) modal.remove() })

  const contentModeSelect = document.querySelector('#content-mode')
  const hostAgeConfirmWrap = document.querySelector('#host-age-confirm-wrap')
  if (contentModeSelect && hostAgeConfirmWrap) {
    contentModeSelect.addEventListener('change', function () {
      hostAgeConfirmWrap.hidden = contentModeSelect.value !== '18plus'
    })
  }

  const codeInput = document.querySelector('#room-code-input')
  if (codeInput) {
    codeInput.addEventListener('input', function () {
      codeInput.value = codeInput.value.replace(/\D/g, '').slice(0, 6)
    })
  }

  form.addEventListener('submit', async function (event) {
    event.preventDefault()
    if (isBusy) return

    const formData = new FormData(form)
    const nickname = String(formData.get('nickname') || '').trim()
    const submitButton = form.querySelector('button[type="submit"]')
    const errorBox = document.querySelector('#form-error')

    if (!nickname || nickname.length > 20) {
      errorBox.textContent = 'Имя должно содержать от 1 до 20 символов.'
      return
    }
    if (isHost && formData.get('contentMode') === '18plus' && !formData.get('hostAgeConfirm')) {
      errorBox.textContent = 'Для режима 18+ подтверди, что тебе исполнилось 18 лет.'
      return
    }

    isBusy = true
    submitButton.disabled = true
    submitButton.textContent = isHost ? 'СОЗДАЁМ...' : 'ПОДКЛЮЧАЕМ...'
    errorBox.textContent = ''

    try {
      const result = isHost
        ? await createRoom(nickname, Number(formData.get('maxPlayers') || 4))
        : await joinRoom(String(formData.get('code') || '').trim(), nickname)

      if (isHost) {
        await hostSetRoomGameOptions(
          result.room_id,
          String(formData.get('contentMode') || 'all'),
          { draw_hints: Boolean(formData.get('drawHints')) }
        )
      }

      modal.remove()
      await enterRoom(result, nickname, isHost ? 'host' : 'player')
    } catch (error) {
      errorBox.textContent = error.message || 'Не удалось выполнить действие. Попробуй ещё раз.'
      submitButton.disabled = false
      submitButton.textContent = isHost ? 'Создать комнату ↗' : 'Подключиться ↗'
    } finally {
      isBusy = false
    }
  })
}

async function enterRoom(result, nickname, role) {
  roomSession = {
    roomId: result.room_id,
    playerId: role === 'player' ? result.player_id : null,
    role,
    nickname,
    roomCode: result.room_code || null,
    ageConfirmed: role === 'host'
  }
  selectedVoteGames = []
  await refreshRoom()
  roomSession.roomCode = roomSnapshot.room.code
  if (role === 'player') {
    const currentPlayer = roomSnapshot.players.find((player) => player.id === roomSession.playerId)
    roomSession.ageConfirmed = Boolean(currentPlayer && currentPlayer.age_confirmed)
  }
  localStorage.setItem(STORAGE_KEY, JSON.stringify(roomSession))
  renderRoom()
  startRoomServices()
}

async function refreshRoom() {
  if (!roomSession) return
  roomSnapshot = await getRoomSnapshot(
    roomSession.roomId,
    roomSession.playerId,
    roomSession.role === 'host'
  )
  if (roomSnapshot.match && roomSnapshot.match.status === 'voting') {
    selectedVoteGames = roomSnapshot.myVotes.slice()
  }
}

function startRoomServices() {
  if (stopWatchingRoom) stopWatchingRoom()
  if (heartbeatTimer) window.clearInterval(heartbeatTimer)
  if (clockTimer) window.clearInterval(clockTimer)

  stopWatchingRoom = watchRoom(roomSession.roomId, async function (event) {
    // During drawing, don't replace a player's phone UI on every canvas
    // stroke or another player's guess. The HOST still receives every drawing
    // update so the large screen stays live; a guesser refreshes after their
    // own guess, and every player refreshes on phase/pause changes.
    const activeGame = roomSnapshot && roomSnapshot.currentGame
    const drawingPhase = roomSession && roomSession.role === 'player' &&
      activeGame && activeGame.game_key === 'draw-guess' &&
      activeGame.phase_key === 'drawing-guessing'
    const drawingArtist = drawingPhase &&
      activeGame.public_state?.artist_player_id === roomSession.playerId

    if (drawingPhase && event) {
      if (event.table === 'game_entries') {
        const changedEntry = event.new || event.old || {}
        if (
          drawingArtist ||
          changedEntry.entry_key === 'drawing' ||
          (changedEntry.entry_key === 'guess' && changedEntry.player_id !== roomSession.playerId)
        ) return
      }
      if (event.table === 'players') return
      if (
        event.table === 'rooms' &&
        event.new?.status === roomSnapshot.room.status &&
        JSON.stringify(event.new?.settings || {}) === JSON.stringify(roomSnapshot.room.settings || {})
      ) return
      if (
        event.table === 'match_games' &&
        event.new?.phase_key === activeGame.phase_key &&
        event.new?.status === activeGame.status &&
        (event.new?.phase_paused_at || null) === (activeGame.phase_paused_at || null) &&
        (event.new?.public_state?.hint_shown || false) === (activeGame.public_state?.hint_shown || false) &&
        (event.new?.public_state?.hint_text || null) === (activeGame.public_state?.hint_text || null)
      ) return
    }

    try {
      await refreshRoom()
      renderRoom()
    } catch (error) {
      showToast(error.message || 'Не удалось обновить комнату.', 'error')
    }
  }, function (status) {
    const indicator = document.querySelector('.connection-state')
    if (!indicator) return
    indicator.textContent = status === 'SUBSCRIBED' ? 'СИНХРОНИЗАЦИЯ АКТИВНА' : 'ПОДКЛЮЧЕНИЕ...'
    indicator.classList.toggle('is-online', status === 'SUBSCRIBED')
  })

  heartbeatTimer = window.setInterval(function () {
    if (roomSession) heartbeatRoom(roomSession.roomId).catch(function () {})
  }, 30000)

  clockTimer = window.setInterval(updateVisibleClock, 250)
}

function stopRoomServices() {
  if (stopWatchingRoom) { stopWatchingRoom(); stopWatchingRoom = null }
  if (heartbeatTimer) { window.clearInterval(heartbeatTimer); heartbeatTimer = null }
  if (clockTimer) { window.clearInterval(clockTimer); clockTimer = null }
}

function updateVisibleClock() {
  if (!roomSnapshot) return
  const worldClock = document.querySelector('[data-game-clock]')
  const currentGame = roomSnapshot.currentGame
  if (worldClock && currentGame) {
    if (currentGame.phase_paused_at) worldClock.textContent = 'ПАУЗА'
    else if (currentGame.phase_started_at && currentGame.phase_duration_seconds) {
      const remaining = Math.max(0, Math.ceil((
        new Date(currentGame.phase_started_at).getTime() +
        Number(currentGame.phase_duration_seconds) * 1000 -
        Date.now()
      ) / 1000))
      worldClock.textContent = String(Math.floor(remaining / 60)).padStart(2, '0') + ':' + String(remaining % 60).padStart(2, '0')

      const timedPhases = new Set([
        'category-selection','answer-writing','vote',
        'word-selection','drawing-guessing','story',
        'question','hero-choice','predictions','signal'
      ])
      if (
        roomSession &&
        roomSession.role === 'host' &&
        currentGame.status === 'active' &&
        !currentGame.phase_paused_at &&
        timedPhases.has(currentGame.phase_key) &&
        remaining === 0
      ) {
        const roundNo = Number((currentGame.public_state || {}).round_no || 0)
        const token = [currentGame.id,currentGame.phase_key,roundNo].join(':')
        if (autoPhaseTransitionToken !== token) {
          autoPhaseTransitionToken = token
          runHostGameAction('timeout-stage', roomSnapshot, roomSession, async function () {
            await refreshRoom()
            renderRoom()
            return roomSnapshot
          }, showToast).catch(function (error) {
            autoPhaseTransitionToken = null
            showToast(error.message || 'Не удалось автоматически завершить этап.', 'error')
          })
        }
      }
    }
  }
  const node = document.querySelector('[data-phase-clock]')
  if (!node) return
  const active = roomSnapshot.selectedGames.find(function (game) {
    return game.phase_started_at && game.phase_duration_seconds
  })
  if (!active) return
  const end = new Date(active.phase_started_at).getTime() + active.phase_duration_seconds * 1000
  const remaining = Math.max(0, Math.ceil((end - Date.now()) / 1000))
  node.textContent = String(Math.floor(remaining / 60)).padStart(2, '0') + ':' + String(remaining % 60).padStart(2, '0')
  node.classList.toggle('timer-ended', remaining === 0)
}

function renderRoom() {
  if (!roomSnapshot || !roomSession) return
  if (roomSession.role === 'host') renderHostRoom()
  else renderPlayerRoom()
}

function renderPlayerCards(players, currentPlayerId) {
  if (!players.length) return '<div class="empty-players">Пока никто не подключился.</div>'

  return players.map(function (player, index) {
    const flags = (player.id === currentPlayerId ? '<span class="you-label">ЭТО ТЫ</span>' : '')
    const state = player.is_connected
      ? (player.is_ready ? '<span class="player-state ready">ГОТОВ</span>' : '<span class="player-state">ОЖИДАЕТ</span>')
      : '<span class="player-state offline">НЕ В СЕТИ</span>'

    return '<article class="player-card"><div class="player-avatar">' + (index + 1) + '</div>' +
      '<div class="player-info"><div class="player-name">' + escapeHtml(player.nickname) + '</div>' +
      '<div class="player-flags">' + flags + '</div></div>' + state + '</article>'
  }).join('')
}

function buildTimingEditor(settings) {
  const durations = settings.game_durations || DEFAULT_SETTINGS.game_durations
  return '<section class="host-panel timing-panel"><div class="panel-heading"><div><div class="eyebrow">MATCH CONTROL</div><h2>ДЛИТЕЛЬНОСТЬ ИГР</h2></div><span class="settings-mark">⚙</span></div>' +
    '<p class="panel-description">Настрой время каждого этапа до начала матча. Выбранные значения сохранятся для всех игроков.</p>' +
    '<div class="timing-grid">' + games.map(function (game) {
      const fields = timingFields.filter(function (field) { return field.game === game.key })
      return '<div class="timing-game"><div class="timing-game-title"><span class="timing-game-icon">' + game.icon + '</span><strong>' + game.title + '</strong></div>' +
        fields.map(function (field) {
          const value = Number(durations[game.key] && durations[game.key][field.key] || DEFAULT_SETTINGS.game_durations[game.key][field.key])
          return '<label class="timing-field"><span>' + field.label + '</span><select class="field-input timing-select" data-game="' + field.game + '" data-field="' + field.key + '">' +
            field.options.map(function (option) {
              return '<option value="' + option + '"' + (option === value ? ' selected' : '') + '>' + option + ' ' + field.unit + '</option>'
            }).join('') + '</select></label>'
        }).join('') + '</div>'
    }).join('') + '</div><div class="timing-footer"><span>ИЗМЕНЕНИЯ СОХРАНЯЮТСЯ В КОМНАТЕ</span><button class="primary" id="save-settings">Сохранить настройки</button></div></section>'
}

function collectTimingSettings() {
  const settings = { game_durations: {} }
  document.querySelectorAll('.timing-select').forEach(function (select) {
    const game = select.getAttribute('data-game')
    const field = select.getAttribute('data-field')
    if (!settings.game_durations[game]) settings.game_durations[game] = {}
    settings.game_durations[game][field] = Number(select.value)
  })
  return settings
}

function renderVoteSummary() {
  const votes = roomSnapshot.allVotes || []
  const voterCount = new Set(votes.map(function (vote) { return vote.player_id })).size
  const connected = roomSnapshot.players.filter(function (player) { return player.is_connected }).length
  const counts = games.map(function (game) {
    return { game, count: votes.filter(function (vote) { return vote.game_key === game.key }).length }
  }).sort(function (a, b) { return b.count - a.count })

  return '<div class="vote-summary"><div class="vote-progress"><strong>' + voterCount + ' / ' + connected + '</strong><span>ИГРОКОВ ПРОГОЛОСОВАЛО</span></div>' +
    counts.map(function (item) {
      const width = votes.length ? Math.round(item.count / votes.length * 100) : 0
      return '<div class="vote-result"><div class="vote-result-top"><span>' + item.game.title + '</span><strong>' + item.count + '</strong></div>' +
        '<div class="vote-bar"><span style="width:' + width + '%"></span></div></div>'
    }).join('') + '</div>'
}

function renderSelectedGames() {
  const settings = roomSnapshot.match && roomSnapshot.match.settings && roomSnapshot.match.settings.game_durations
    ? roomSnapshot.match.settings.game_durations
    : DEFAULT_SETTINGS.game_durations

  return roomSnapshot.selectedGames.map(function (item) {
    const game = games.find(function (candidate) { return candidate.key === item.game_key })
    const duration = item.settings || settings[item.game_key] || {}
    const durationText = Object.entries(duration).map(function (entry) {
      return entry[1] + (entry[0].includes('count') || entry[0] === 'rounds' ? ' шт.' : ' сек')
    }).join(' · ')
    const active = item.phase_started_at && item.phase_duration_seconds
    return '<div class="selected-game"><span class="selected-position">' + String(item.position).padStart(2, '0') + '</span>' +
      '<div class="selected-game-details"><strong>' + escapeHtml(game ? game.title : item.game_key) + '</strong><small>' + escapeHtml(durationText) + '</small></div>' +
      (active ? '<span class="host-timer" data-phase-clock>--:--</span>' : '<span class="selected-status">' + (item.status === 'active' ? 'СЕЙЧАС' : 'В МАТЧЕ') + '</span>') +
      '</div>'
  }).join('')
}

function renderHostRoom() {
  const room = roomSnapshot.room
  const players = roomSnapshot.players
  const connected = players.filter(function (player) { return player.is_connected })
  const allReady = players.length >= 2 &&
    players.length <= room.max_players &&
    connected.length === players.length &&
    connected.every(function (player) { return player.is_ready })
  const match = roomSnapshot.match
  const votingFinished = match && match.status === 'voting' &&
    new Set((roomSnapshot.allVotes || []).map(function (vote) { return vote.player_id })).size >= connected.length
  const settings = settingsForRoom()

  let stagePanel = ''
  if (room.status === 'closed') {
    stagePanel = '<section class="host-panel"><div class="eyebrow">ROOM CLOSED</div><h2>КОМНАТА ЗАКРЫТА</h2><p>Комната завершена. Можешь вернуться на главную.</p></section>'
  } else if (match && match.status === 'voting') {
    stagePanel = '<section class="host-panel"><div class="eyebrow">LIVE VOTING</div><h2>ГОЛОСОВАНИЕ ИГРОКОВ</h2><p class="panel-description">Ты не голосуешь — только наблюдаешь за выбором игроков и управляешь переходом дальше.</p>' +
      renderVoteSummary() + '<button class="primary host-main-action" id="finalize-votes" ' + (votingFinished ? '' : 'disabled') + '>Подвести итоги и выбрать 5 игр <span>↗</span></button>' +
      '<div class="ready-hint">' + (votingFinished ? 'Все игроки проголосовали.' : 'Ожидаем голоса всех подключённых игроков.') + '</div></section>'
  } else if (match && match.status === 'finished') {
    const totals = (roomSnapshot.gameResults || []).reduce(function (acc, item) {
      acc[item.player_id] = Number(acc[item.player_id] || 0) + Number(item.match_points || 0)
      return acc
    }, {})
    const ranking = players.slice().sort(function (a,b) {
      return Number(totals[b.id] || 0) - Number(totals[a.id] || 0)
    })
    stagePanel = '<section class="host-panel match-finished-panel"><div class="eyebrow">MATCH COMPLETE</div><h2>МАТЧ ЗАВЕРШЁН!</h2>' +
      '<p class="panel-description">Все пять игр сыграны. Итоговый рейтинг участников по MATCH POINTS:</p>' +
      '<div class="game-final-scores">' + ranking.map(function (player,index) {
        return '<div class="game-score-row"><span class="game-score-rank">' + String(index+1).padStart(2,'0') +
          '</span><strong>' + escapeHtml(player.nickname) + '</strong><b>' + Number(totals[player.id] || 0) + ' MP</b></div>'
      }).join('') + '</div><div class="ready-hint">HOST не участвует в рейтинге игроков.</div></section>'
  } else if (match && match.status === 'in_progress' && roomSnapshot.currentGame) {
    stagePanel = renderGameHost(roomSnapshot)
  } else if (match && match.status === 'in_progress') {
    stagePanel = '<section class="host-panel"><div class="eyebrow">MATCH LINE-UP</div><h2>ПРОГРАММА МАТЧА</h2>' +
      '<p class="panel-description">Игры выбраны. Ожидаем игровую сцену.</p>' +
      '<div class="selected-game-list">' + renderSelectedGames() + '</div></section>'
  } else {
    stagePanel = '<section class="host-panel host-waiting"><div class="eyebrow">HOST CONTROL ROOM</div><h2>ТЫ — ВЕДУЩИЙ</h2>' +
      '<p class="panel-description">Этот экран предназначен для телевизора или компьютера. Игроки подключаются со своих телефонов по коду комнаты.</p>' +
      '<div class="host-stats"><div><strong>' + connected.length + '<small>/' + room.max_players + '</small></strong><span>ИГРОКОВ В СЕТИ</span></div>' +
      '<div><strong>' + players.filter(function (player) { return player.is_ready }).length + '<small>/' + players.length + '</small></strong><span>ГОТОВЫ</span></div></div>' +
      '<button class="primary host-main-action" id="start-voting" ' + (allReady ? '' : 'disabled') + '>Начать матч <span>↗</span></button>' +
      '<div class="ready-hint">' + (players.length < 2 ? 'Ожидаем минимум двух игроков. HOST не занимает игровое место.' : (allReady ? 'Все игроки готовы. Можно запускать голосование.' : 'Попроси всех подключённых игроков нажать «Я готов».')) + '</div></section>'
  }

  const showSettings = room.status === 'lobby'
    ? buildTimingEditor(settings)
    : '<section class="host-panel locked-settings"><div class="eyebrow">MATCH SETTINGS</div><h2>НАСТРОЙКИ ЗАФИКСИРОВАНЫ</h2><p class="panel-description">Продолжительность игр сохранена в текущем матче. Изменения будут доступны перед следующей игрой.</p></section>'

  app.innerHTML =
    '<div class="noise"></div><header class="topbar"><a class="brand" href="#" id="home-brand"><span class="brand-mark">K</span><span>KOPAY <i>GAMES</i></span></a>' +
    '<div class="top-meta"><span class="live-dot"></span><span class="connection-state">ПОДКЛЮЧЕНИЕ...</span><span class="version">HOST SCREEN</span></div></header>' +
    '<main class="host-main"><div class="host-heading"><div><div class="eyebrow">THE BIG SCREEN · HOST MODE</div><h1>ИГРАЙТЕ. <span>Я ВЕДУ.</span></h1></div>' +
    '<button class="text-button" id="close-room">ЗАКРЫТЬ КОМНАТУ</button></div>' +
    '<section class="host-room-code"><div><div class="eyebrow">КОД ДЛЯ ПОДКЛЮЧЕНИЯ</div><div class="host-code">' + escapeHtml(room.code) + '</div>' +
    '<div class="host-room-caption">Ведущий: ' + escapeHtml(room.host_nickname || roomSession.nickname || 'HOST') + ' · Поделись кодом с друзьями</div></div>' +
    '<div class="host-capacity"><strong>' + players.length + '<small> / ' + room.max_players + '</small></strong><span>ИГРОКОВ</span><button class="secondary copy-code" id="copy-code">Копировать код</button></div></section>' +
    '<div class="host-layout"><section class="host-panel players-panel"><div class="panel-heading"><div><div class="eyebrow">PLAYER POD</div><h2>УЧАСТНИКИ</h2></div><span>' + connected.length + ' В СЕТИ</span></div>' +
    '<div class="player-list">' + renderPlayerCards(players, null) + '</div><div class="host-identity"><span class="host-avatar">K</span><div><strong>' + escapeHtml(room.host_nickname || roomSession.nickname || 'HOST') + '</strong><small>HOST · БОЛЬШОЙ ЭКРАН · НЕ ИГРОК</small></div><badge class="host-online">ВЕДУЩИЙ</badge></div></section>' +
    '<div class="host-stage-column">' + stagePanel + showSettings + '</div></div>' +
    '<div class="room-bottom"><span>KOPAY GAMES · HOST SCREEN</span><span>ДО 4 ИГРОКОВ + HOST</span><span>V0.3</span></div></main>'

  document.querySelector('#home-brand').addEventListener('click', function (event) {
    event.preventDefault()
    handleLeaveRoom()
  })
  document.querySelector('#close-room').addEventListener('click', handleLeaveRoom)
  document.querySelector('#copy-code').addEventListener('click', copyRoomCode)

  const saveButton = document.querySelector('#save-settings')
  if (saveButton) {
    saveButton.addEventListener('click', async function () {
      saveButton.disabled = true
      try {
        await updateRoomSettings(roomSession.roomId, collectTimingSettings())
        await refreshRoom()
        renderRoom()
        showToast('Настройки времени сохранены.', 'success')
      } catch (error) {
        showToast(error.message || 'Не удалось сохранить настройки.', 'error')
        saveButton.disabled = false
      }
    })
  }

  const startButton = document.querySelector('#start-voting')
  if (startButton) {
    startButton.addEventListener('click', async function () {
      startButton.disabled = true
      try {
        await startMatchVoting(roomSession.roomId)
        await refreshRoom()
        renderRoom()
      } catch (error) {
        showToast(error.message || 'Не удалось начать голосование.', 'error')
        startButton.disabled = false
      }
    })
  }

  const finalizeButton = document.querySelector('#finalize-votes')
  if (finalizeButton) {
    finalizeButton.addEventListener('click', async function () {
      finalizeButton.disabled = true
      try {
        await finalizeGameSelection(match.id)
        await refreshRoom()
        renderRoom()
        showToast('Пять игр выбраны для матча!', 'success')
      } catch (error) {
        showToast(error.message || 'Не удалось завершить голосование.', 'error')
        finalizeButton.disabled = false
      }
    })
  }

  if (match && match.status === 'in_progress' && roomSnapshot.currentGame) {
    bindGameRuntime(app, {
      snapshot: roomSnapshot,
      session: roomSession,
      onRefresh: async function () {
        await refreshRoom()
        renderRoom()
        return roomSnapshot
      },
      onToast: showToast
    })
  }

  updateVisibleClock()
}

function renderPlayerRoom() {
  const room = roomSnapshot.room
  const players = roomSnapshot.players
  const me = players.find(function (player) { return player.id === roomSession.playerId })
  if (!me) {
    showToast('Твой игровой слот не найден. Попробуй подключиться заново.', 'error')
    localStorage.removeItem(STORAGE_KEY)
    roomSession = null
    roomSnapshot = null
    renderHome()
    return
  }

  const connected = players.filter(function (player) { return player.is_connected })
  const hostSeen = room.host_last_seen_at && Date.now() - new Date(room.host_last_seen_at).getTime() < 90000
  const match = roomSnapshot.match

  let panel = ''
  const ageBlocked = room.settings?.content_mode === '18plus' && !me.age_confirmed
  if (ageBlocked) {
    panel = '<section class="lobby-panel age-gate-panel"><div class="eyebrow">18+ CONTENT</div><h2>ПОДТВЕРДИ ВОЗРАСТ</h2>' +
      '<p>Эта комната содержит взрослые шутки, сексуальные намёки и провокационные темы. Чтобы продолжить, подтверди, что тебе исполнилось 18 лет.</p>' +
      '<label class="checkbox-field"><input type="checkbox" id="age-gate-confirm" /><span>Мне исполнилось 18 лет</span></label>' +
      '<button class="primary" id="age-gate-continue" disabled>Продолжить</button></section>'
  } else if (room.status === 'closed') {
    panel = '<section class="lobby-panel"><div class="eyebrow">ROOM CLOSED</div><h2>КОМНАТА ЗАКРЫТА</h2><p>Ведущий завершил эту комнату.</p></section>'
  } else if (match && match.status === 'voting') {
    const voteCards = games.map(function (game) {
      const chosen = selectedVoteGames.includes(game.key)
      return '<button type="button" class="vote-card ' + game.color + (chosen ? ' chosen' : '') + '" data-game-key="' + game.key + '" aria-pressed="' + chosen + '">' +
        '<span class="vote-card-number">' + game.n + ' / ' + game.type + '</span><span class="vote-card-icon">' + game.icon + '</span>' +
        '<strong>' + game.title + '</strong><small>' + (chosen ? 'ВЫБРАНО' : 'НАЖМИ, ЧТОБЫ ВЫБРАТЬ') + '</small></button>'
    }).join('')
    panel = '<section class="lobby-panel voting-panel"><div class="eyebrow">PLAYER CONTROLLER</div><h2>ВЫБИРАЙ ИГРЫ</h2>' +
      '<p>Выбери до пяти игр для сегодняшнего матча. HOST наблюдает за голосованием на большом экране.</p>' +
      '<div class="vote-grid">' + voteCards + '</div><div class="vote-actions"><span class="vote-counter">ВЫБРАНО: ' + selectedVoteGames.length + ' / 5</span>' +
      '<button class="primary" id="submit-votes" ' + (selectedVoteGames.length < 1 ? 'disabled' : '') + '>Отправить голос <span>↗</span></button></div>' +
      (roomSnapshot.myVotes.length ? '<div class="vote-note">Твой голос сохранён. Можно изменить выбор и отправить заново.</div>' : '') + '</section>'
  } else if (match && match.status === 'in_progress' && roomSnapshot.currentGame) {
    panel = renderGamePlayer(roomSnapshot, roomSession)
  } else if (match && match.status === 'finished') {
    const totals = (roomSnapshot.gameResults || []).reduce(function (acc, item) {
      acc[item.player_id] = Number(acc[item.player_id] || 0) + Number(item.match_points || 0)
      return acc
    }, {})
    panel = '<section class="lobby-panel"><div class="eyebrow">MATCH COMPLETE</div><h2>МАТЧ ЗАВЕРШЁН!</h2><p>Все мини-игры сыграны. Итоговый рейтинг:</p>' +
      '<div class="game-final-scores">' + players.slice().sort(function (a,b) { return Number(totals[b.id]||0)-Number(totals[a.id]||0) }).map(function (player,index) {
        return '<div class="game-score-row"><span class="game-score-rank">' + (index+1) + '</span><strong>' + escapeHtml(player.nickname) + '</strong><b>' + Number(totals[player.id]||0) + ' MP</b></div>'
      }).join('') + '</div></section>'
  } else {
    panel = '<section class="lobby-panel"><div class="eyebrow">PLAYER CONTROLLER</div><h2>' + (me.is_ready ? 'ТЫ ГОТОВ!' : 'ЖДЁМ СТАРТА') + '</h2>' +
      '<p>Когда все участники будут готовы, ведущий запустит голосование. Игровое место занимает только твой телефон.</p>' +
      '<div class="lobby-actions"><button class="primary" id="toggle-ready">' + (me.is_ready ? 'Снять готовность' : 'Я ГОТОВ') + '<span>↗</span></button></div>' +
      '<div class="ready-hint">' + (players.length < 2 ? 'Нужны другие игроки.' : connected.length + ' / ' + room.max_players + ' игроков подключены.') + '</div></section>'
  }

  app.innerHTML =
    '<div class="noise"></div><header class="topbar"><a class="brand" href="#" id="home-brand"><span class="brand-mark">K</span><span>KOPAY <i>GAMES</i></span></a>' +
    '<div class="top-meta"><span class="live-dot"></span><span class="connection-state">ПОДКЛЮЧЕНИЕ...</span><span class="version">PLAYER</span></div></header>' +
    '<main class="room-main player-main"><div class="room-heading"><div><div class="eyebrow">YOUR PLAYER CONTROLLER</div><h1>ТВОЯ <span>КОМАНДА.</span></h1></div>' +
    '<button class="text-button" id="leave-room">ВЫЙТИ</button></div>' +
    '<section class="host-presence"><div class="host-avatar">K</div><div><strong>HOST · ' + escapeHtml(room.host_nickname || 'Ведущий') + '</strong><small>БОЛЬШОЙ ЭКРАН · ' + (hostSeen ? 'В СЕТИ' : 'ПЕРЕПОДКЛЮЧАЕТСЯ') + '</small></div><span class="host-presence-dot ' + (hostSeen ? 'online' : '') + '"></span></section>' +
    '<section class="room-code-panel player-room-code"><div><div class="eyebrow">КОД КОМНАТЫ</div><div class="room-code">' + escapeHtml(room.code) + '</div></div>' +
    '<div class="player-count-label">' + players.length + ' / ' + room.max_players + ' ИГРОКОВ</div></section>' +
    '<div class="room-layout"><section class="players-panel"><div class="panel-heading"><h2>ИГРОКИ</h2><span>' + players.length + ' / ' + room.max_players + '</span></div>' +
    '<div class="player-list">' + renderPlayerCards(players, roomSession.playerId) + '</div></section>' + panel + '</div>' +
    '<div class="room-bottom"><span>KOPAY GAMES · PLAYER CONTROLLER</span><span>ТВОЁ УСТРОЙСТВО — ПУЛЬТ</span></div></main>'

  document.querySelector('#home-brand').addEventListener('click', function (event) { event.preventDefault(); handleLeaveRoom() })
  document.querySelector('#leave-room').addEventListener('click', handleLeaveRoom)

  const ageGateConfirm = document.querySelector('#age-gate-confirm')
  const ageGateContinue = document.querySelector('#age-gate-continue')
  if (ageGateConfirm && ageGateContinue) {
    ageGateConfirm.addEventListener('change', function () { ageGateContinue.disabled = !ageGateConfirm.checked })
    ageGateContinue.addEventListener('click', async function () {
      ageGateContinue.disabled = true
      try {
        await confirmRoomAge(roomSession.roomId)
        await refreshRoom()
        const currentPlayer = roomSnapshot.players.find((player) => player.id === roomSession.playerId)
        roomSession.ageConfirmed = Boolean(currentPlayer && currentPlayer.age_confirmed)
        localStorage.setItem(STORAGE_KEY, JSON.stringify(roomSession))
        renderRoom()
      } catch (error) {
        ageGateContinue.disabled = false
        showToast(error.message || 'Не удалось сохранить подтверждение возраста.', 'error')
      }
    })
  }

  document.querySelectorAll('[data-game-key]').forEach(function (button) {
    button.addEventListener('click', function () {
      const key = button.getAttribute('data-game-key')
      const index = selectedVoteGames.indexOf(key)
      if (index >= 0) selectedVoteGames.splice(index, 1)
      else if (selectedVoteGames.length < 5) selectedVoteGames.push(key)
      else { showToast('Можно выбрать не больше пяти игр.', 'error'); return }
      renderRoom()
    })
  })

  if (!ageBlocked && match && match.status === 'in_progress' && roomSnapshot.currentGame) {
    bindGameRuntime(app, {
      snapshot: roomSnapshot,
      session: roomSession,
      onRefresh: async function () {
        await refreshRoom()
        renderRoom()
        return roomSnapshot
      },
      onToast: showToast
    })
  }

  const readyButton = document.querySelector('#toggle-ready')
  if (readyButton) {
    readyButton.addEventListener('click', async function () {
      readyButton.disabled = true
      try {
        await setPlayerReady(roomSession.roomId, !me.is_ready)
        await refreshRoom()
        renderRoom()
      } catch (error) {
        showToast(error.message || 'Не удалось изменить готовность.', 'error')
        readyButton.disabled = false
      }
    })
  }

  const submitVotesButton = document.querySelector('#submit-votes')
  if (submitVotesButton) {
    submitVotesButton.addEventListener('click', async function () {
      submitVotesButton.disabled = true
      try {
        await submitGameVotes(match.id, selectedVoteGames)
        await refreshRoom()
        renderRoom()
        showToast('Твой выбор сохранён.', 'success')
      } catch (error) {
        showToast(error.message || 'Не удалось отправить голос.', 'error')
        submitVotesButton.disabled = false
      }
    })
  }
}

async function copyRoomCode() {
  try {
    await navigator.clipboard.writeText(roomSnapshot.room.code)
    showToast('Код комнаты скопирован.', 'success')
  } catch (error) {
    showToast('Не удалось скопировать. Код: ' + roomSnapshot.room.code, 'error')
  }
}

async function handleLeaveRoom() {
  if (!roomSession) { renderHome(); return }
  const session = roomSession
  stopRoomServices()
  try {
    if (session.role === 'host') await closeRoom(session.roomId)
    else await leaveRoom(session.roomId)
  } catch (error) {
    showToast(error.message || 'Не удалось завершить выход из комнаты.', 'error')
    startRoomServices()
    return
  }

  localStorage.removeItem(STORAGE_KEY)
  roomSession = null
  roomSnapshot = null
  selectedVoteGames = []
  renderHome()
}

async function restoreSavedRoom() {
  const saved = localStorage.getItem(STORAGE_KEY)
  if (!saved) { renderHome(); return }

  try {
    await signInAsGuest()
    const parsed = JSON.parse(saved)
    // Migrate old browser sessions where HOST was stored as a player.
    roomSession = {
      roomId: parsed.roomId,
      playerId: parsed.role === 'host' || parsed.isHost ? null : parsed.playerId,
      role: parsed.role === 'host' || parsed.isHost ? 'host' : 'player',
      nickname: parsed.nickname || '',
      ageConfirmed: parsed.role === 'host' || parsed.isHost,
      roomCode: parsed.roomCode || null
    }
    await refreshRoom()
    roomSession.roomCode = roomSnapshot.room.code
    if (roomSession.role === 'player') {
      const currentPlayer = roomSnapshot.players.find((player) => player.id === roomSession.playerId)
      roomSession.ageConfirmed = Boolean(currentPlayer && currentPlayer.age_confirmed)
    }
    localStorage.setItem(STORAGE_KEY, JSON.stringify(roomSession))
    if (roomSnapshot.room.status === 'closed') {
      localStorage.removeItem(STORAGE_KEY)
      roomSession = null
      roomSnapshot = null
      renderHome()
      return
    }
    renderRoom()
    startRoomServices()
  } catch (error) {
    localStorage.removeItem(STORAGE_KEY)
    roomSession = null
    roomSnapshot = null
    renderHome()
    showToast('Не удалось восстановить прошлую комнату. Создай новую.', 'error')
  }
}

// Best-effort disconnect when a player closes or navigates away from the tab.
// The server-side heartbeat timeout remains the fallback if the browser aborts this request.
window.addEventListener('pagehide', function () {
  if (roomSession && roomSession.role === 'player') {
    leaveRoom(roomSession.roomId).catch(function () {})
  }
})

restoreSavedRoom()
