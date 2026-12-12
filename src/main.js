import './styles.css'
import {
  createRoom,
  joinRoom,
  getRoomSnapshot,
  setPlayerReady,
  startMatchVoting,
  submitGameVotes,
  finalizeGameSelection,
  heartbeatRoom,
  leaveRoom,
  closeRoom,
  watchRoom
} from './core/room-api.js'
import { signInAsGuest } from './lib/supabase.js'

const games = [
  { key: 'funny-answers', n: '01', title: 'Смешные ответы', type: 'КОМЕДИЯ', desc: 'Придумай самый неожиданный ответ.', color: 'violet', icon: '✳' },
  { key: 'draw-guess', n: '02', title: 'Нарисуй и угадай', type: 'ТВОРЧЕСТВО', desc: 'Рисуй на телефоне — пусть остальные поймут.', color: 'cyan', icon: '✎' },
  { key: 'bluff-master', n: '03', title: 'Блеф-мастер', type: 'ПСИХОЛОГИЯ', desc: 'Найди того, кто врёт. Или обмани всех.', color: 'pink', icon: '◈' },
  { key: 'quiz-chaos', n: '04', title: 'Квиз-хаос', type: 'ВИКТОРИНА', desc: 'Знания, скорость и неожиданные повороты.', color: 'orange', icon: '？' },
  { key: 'what-would-you-do', n: '05', title: 'Что бы ты сделал?', type: 'ВЫБОР', desc: 'Узнай, насколько хорошо ты знаешь друзей.', color: 'blue', icon: '⇄' },
  { key: 'reaction-battle', n: '06', title: 'Битва реакции', type: 'АРКАДА', desc: 'Не моргай. Не торопись. Жми первым.', color: 'gold', icon: 'ϟ' }
]

const STORAGE_KEY = 'kopay-games-room-v1'
const app = document.querySelector('#app')

let roomSession = null
let roomSnapshot = null
let selectedVoteGames = []
let stopWatchingRoom = null
let heartbeatTimer = null
let isBusy = false

function escapeHtml(value) {
  return String(value == null ? '' : value).replace(/[&<>"']/g, function (char) {
    return {
      '&': '&amp;',
      '<': '&lt;',
      '>': '&gt;',
      '"': '&quot;',
      "'": '&#39;'
    }[char]
  })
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
      '<div class="card-bottom"><span>ВХОДИТ В KOPAY GAMES</span><span>↗</span></div>' +
      '</article>'
  }).join('')

  app.innerHTML =
    '<div class="noise"></div>' +
    '<header class="topbar">' +
      '<a class="brand" href="#" aria-label="KOPAY GAMES"><span class="brand-mark">K</span><span>KOPAY <i>GAMES</i></span></a>' +
      '<div class="top-meta"><span class="live-dot"></span> PARTY PLATFORM <span class="version">V0.1</span></div>' +
    '</header>' +
    '<main>' +
      '<section class="hero">' +
        '<div class="eyebrow"><span></span> YOUR GAME NIGHT STARTS HERE</div>' +
        '<h1>ИГРАЙ<br/><span>ВМЕСТЕ.</span></h1>' +
        '<p class="hero-copy">Одна комната. До четырёх игроков. Шесть способов<br class="desktop"/> проверить вашу дружбу.</p>' +
        '<div class="hero-actions">' +
          '<button class="primary" id="create-room">Создать комнату <span>↗</span></button>' +
          '<button class="secondary" id="join-room">Войти по коду</button>' +
        '</div>' +
        '<div class="hero-foot"><span>02 — 04 PLAYERS</span><span>6 ORIGINAL GAMES</span><span>100% CHAOS</span></div>' +
        '<div class="orb orb-one"></div><div class="orb orb-two"></div>' +
      '</section>' +
      '<section class="games-section">' +
        '<div class="section-head"><div><div class="eyebrow">THE PLAYGROUND</div><h2>ВЫБИРАЙ СВОЙ <span>ХАОС.</span></h2></div><div class="section-count">01—06 <span>/ GAMES</span></div></div>' +
        '<div class="game-grid">' + cards + '</div>' +
      '</section>' +
      '<footer><span class="brand-mini">KOPAY <i>GAMES</i></span><span>MADE FOR GAME NIGHTS.</span><span>© 2026 KOPAY STUDIO</span></footer>' +
    '</main>'

  document.querySelector('#create-room').addEventListener('click', function () { openRoomModal('create') })
  document.querySelector('#join-room').addEventListener('click', function () { openRoomModal('join') })
}

function openRoomModal(mode) {
  const isJoin = mode === 'join'
  const extraField = isJoin
    ? '<label class="field-label">КОД КОМНАТЫ<input name="code" id="room-code-input" class="field-input code-input" inputmode="numeric" autocomplete="one-time-code" maxlength="6" pattern="[0-9]{6}" placeholder="000000" required /></label>'
    : '<label class="field-label">МАКСИМУМ ИГРОКОВ<select name="maxPlayers" class="field-input"><option value="4">4 игрока</option><option value="3">3 игрока</option><option value="2">2 игрока</option></select></label>'

  app.insertAdjacentHTML('beforeend',
    '<div class="modal" id="room-modal" role="dialog" aria-modal="true" aria-labelledby="modal-title">' +
      '<form class="modal-box room-form" id="room-form">' +
        '<button class="close" type="button" id="close-modal" aria-label="Закрыть">×</button>' +
        '<div class="eyebrow">LET\\'S PLAY</div>' +
        '<h2 id="modal-title">' + (isJoin ? 'ВОЙТИ В КОМНАТУ' : 'СОЗДАТЬ КОМНАТУ') + '</h2>' +
        '<p>' + (isJoin ? 'Введи код комнаты, который показал HOST.' : 'Придумай никнейм. Друзья подключатся по коду.') + '</p>' +
        '<label class="field-label">ТВОЙ НИКНЕЙМ<input name="nickname" class="field-input" maxlength="20" autocomplete="nickname" placeholder="Например, KOPAY" required /></label>' +
        extraField +
        '<div class="form-error" id="form-error" role="alert"></div>' +
        '<button class="primary form-submit" type="submit">' + (isJoin ? 'Подключиться' : 'Создать комнату') + '<span>↗</span></button>' +
      '</form>' +
    '</div>'
  )

  const modal = document.querySelector('#room-modal')
  const form = document.querySelector('#room-form')
  const closeButton = document.querySelector('#close-modal')
  closeButton.addEventListener('click', function () { modal.remove() })
  modal.addEventListener('click', function (event) {
    if (event.target === modal) modal.remove()
  })

  const codeInput = document.querySelector('#room-code-input')
  if (codeInput) {
    codeInput.addEventListener('input', function () {
      codeInput.value = codeInput.value.replace(/\\D/g, '').slice(0, 6)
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
      errorBox.textContent = 'Никнейм должен содержать от 1 до 20 символов.'
      return
    }

    isBusy = true
    submitButton.disabled = true
    submitButton.textContent = isJoin ? 'ПОДКЛЮЧАЕМ...' : 'СОЗДАЁМ...'
    errorBox.textContent = ''

    try {
      let result
      if (isJoin) {
        const code = String(formData.get('code') || '').trim()
        if (!/^[0-9]{6}$/.test(code)) throw new Error('Код комнаты должен состоять из шести цифр.')
        result = await joinRoom(code, nickname)
      } else {
        result = await createRoom(nickname, Number(formData.get('maxPlayers') || 4))
      }

      modal.remove()
      await enterRoom(result)
    } catch (error) {
      errorBox.textContent = error.message || 'Не удалось выполнить действие. Попробуй ещё раз.'
      submitButton.disabled = false
      submitButton.textContent = isJoin ? 'Подключиться ↗' : 'Создать комнату ↗'
    } finally {
      isBusy = false
    }
  })
}

async function enterRoom(result) {
  roomSession = {
    roomId: result.room_id,
    playerId: result.player_id,
    isHost: Boolean(result.is_host)
  }
  localStorage.setItem(STORAGE_KEY, JSON.stringify(roomSession))
  selectedVoteGames = []
  await refreshRoom()
  renderRoom()
  startRoomServices()
}

async function refreshRoom() {
  if (!roomSession) return
  roomSnapshot = await getRoomSnapshot(roomSession.roomId, roomSession.playerId)
  if (roomSnapshot.match && roomSnapshot.match.status === 'voting') {
    selectedVoteGames = roomSnapshot.myVotes.slice()
  }
}

function startRoomServices() {
  if (stopWatchingRoom) stopWatchingRoom()
  if (heartbeatTimer) window.clearInterval(heartbeatTimer)

  stopWatchingRoom = watchRoom(roomSession.roomId, async function () {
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
}

function stopRoomServices() {
  if (stopWatchingRoom) {
    stopWatchingRoom()
    stopWatchingRoom = null
  }
  if (heartbeatTimer) {
    window.clearInterval(heartbeatTimer)
    heartbeatTimer = null
  }
}

function renderRoom() {
  if (!roomSnapshot || !roomSession) return
  const room = roomSnapshot.room
  const players = roomSnapshot.players
  const me = players.find(function (player) { return player.id === roomSession.playerId })
  const isHost = Boolean(me && me.is_host)
  const connectedPlayers = players.filter(function (player) { return player.is_connected })
  const allReady = players.length >= 2 &&
    connectedPlayers.length === players.length &&
    connectedPlayers.every(function (player) { return player.is_ready })
  const match = roomSnapshot.match

  const playerCards = players.map(function (player, index) {
    const flags = (player.is_host ? '<span class="player-crown">HOST</span>' : '') +
      (player.id === roomSession.playerId ? '<span class="you-label">ЭТО ТЫ</span>' : '')
    const state = player.is_connected
      ? (player.is_ready ? '<span class="player-state ready">ГОТОВ</span>' : '<span class="player-state">ОЖИДАЕТ</span>')
      : '<span class="player-state offline">НЕ В СЕТИ</span>'

    return '<article class="player-card">' +
      '<div class="player-avatar">' + (index + 1) + '</div>' +
      '<div class="player-info"><div class="player-name">' + escapeHtml(player.nickname) + '</div><div class="player-flags">' + flags + '</div></div>' +
      state +
      '</article>'
  }).join('')

  let panel = ''
  if (room.status === 'closed') {
    panel = '<section class="lobby-panel"><div class="eyebrow">ROOM CLOSED</div><h2>КОМНАТА ЗАКРЫТА</h2><p>HOST завершил эту комнату. Можно вернуться на главную.</p></section>'
  } else if (match && match.status === 'voting') {
    const voteCards = games.map(function (game) {
      const chosen = selectedVoteGames.includes(game.key)
      return '<button type="button" class="vote-card ' + game.color + (chosen ? ' chosen' : '') + '" data-game-key="' + game.key + '" aria-pressed="' + chosen + '">' +
        '<span class="vote-card-number">' + game.n + ' / ' + game.type + '</span>' +
        '<span class="vote-card-icon">' + game.icon + '</span>' +
        '<strong>' + game.title + '</strong>' +
        '<small>' + (chosen ? 'ВЫБРАНО' : 'НАЖМИ, ЧТОБЫ ВЫБРАТЬ') + '</small>' +
      '</button>'
    }).join('')

    panel = '<section class="lobby-panel voting-panel">' +
      '<div class="eyebrow">GAME SELECTION</div><h2>ВЫБИРАЙ ИГРЫ</h2>' +
      '<p>Каждый игрок может выбрать до пяти игр. В матч попадут пять лидеров голосования.</p>' +
      '<div class="vote-grid">' + voteCards + '</div>' +
      '<div class="vote-actions"><span class="vote-counter">ВЫБРАНО: ' + selectedVoteGames.length + ' / 5</span>' +
      '<button class="primary" id="submit-votes" ' + (selectedVoteGames.length < 1 ? 'disabled' : '') + '>Отправить голос <span>↗</span></button></div>' +
      (roomSnapshot.myVotes.length ? '<div class="vote-note">Твой голос сохранён. Можно изменить выбор и отправить заново.</div>' : '') +
      (isHost ? '<button class="secondary finalize-button" id="finalize-votes">Подвести итоги голосования</button>' : '') +
    '</section>'
  } else if (match && (match.status === 'in_progress' || match.status === 'finished')) {
    const selectedCards = roomSnapshot.selectedGames.map(function (game) {
      const details = games.find(function (item) { return item.key === game.game_key })
      return '<div class="selected-game"><span class="selected-position">' + String(game.position).padStart(2, '0') + '</span><strong>' +
        escapeHtml(details ? details.title : game.game_key) + '</strong><span class="selected-status">' +
        (game.status === 'active' ? 'СЕЙЧАС' : 'В МАТЧЕ') + '</span></div>'
    }).join('')
    panel = '<section class="lobby-panel"><div class="eyebrow">MATCH READY</div><h2>СОСТАВ МАТЧА</h2>' +
      '<p>Пять игр выбраны. Следующий этап — игровые экраны и подсчёт очков.</p><div class="selected-game-list">' + selectedCards + '</div></section>'
  } else if (room.status === 'lobby') {
    panel = '<section class="lobby-panel"><div class="eyebrow">WAITING FOR PLAYERS</div><h2>СОБИРАЕМ КОМАНДУ</h2>' +
      '<p>Отправь код друзьям. Когда все будут готовы, HOST сможет начать матч.</p>' +
      '<div class="lobby-actions">' +
        '<button class="primary" id="toggle-ready">' + (me && me.is_ready ? 'Я ПОКА НЕ ГОТОВ' : 'Я ГОТОВ') + '<span>↗</span></button>' +
        (isHost ? '<button class="secondary" id="start-voting" ' + (allReady ? '' : 'disabled') + '>Начать матч</button>' : '<span class="host-wait">ОЖИДАЕМ HOST</span>') +
      '</div>' +
      '<div class="ready-hint">' + (players.length < 2 ? 'Нужен хотя бы ещё один игрок.' : (allReady ? 'Все игроки готовы. Можно начинать!' : 'Нужно, чтобы все подключённые игроки нажали «Я готов».')) + '</div>' +
    '</section>'
  } else {
    panel = '<section class="lobby-panel"><div class="eyebrow">KOPAY GAMES</div><h2>МАТЧ ЗАВЕРШЁН</h2><p>Эта версия лобби уже умеет собирать игроков и формировать список игр. Сами мини-игры подключим следующим этапом.</p></section>'
  }

  app.innerHTML =
    '<div class="noise"></div>' +
    '<header class="topbar"><a class="brand" href="#" id="home-brand"><span class="brand-mark">K</span><span>KOPAY <i>GAMES</i></span></a>' +
    '<div class="top-meta"><span class="live-dot"></span><span class="connection-state">ПОДКЛЮЧЕНИЕ...</span></div></header>' +
    '<main class="room-main">' +
      '<div class="room-heading"><div><div class="eyebrow">MULTIPLAYER LOBBY</div><h1>ТВОЯ <span>КОМАНДА.</span></h1></div>' +
      '<button class="text-button" id="leave-room">' + (isHost && room.status !== 'closed' ? 'ЗАКРЫТЬ КОМНАТУ' : 'НА ГЛАВНУЮ') + '</button></div>' +
      '<section class="room-code-panel"><div><div class="eyebrow">КОД КОМНАТЫ</div><div class="room-code">' + escapeHtml(room.code) + '</div><div class="room-code-hint">Поделись кодом с друзьями</div></div>' +
      '<button class="secondary copy-code" id="copy-code">Копировать код</button></section>' +
      '<div class="room-layout"><section class="players-panel"><div class="panel-heading"><h2>ИГРОКИ</h2><span>' + players.length + ' / ' + room.max_players + '</span></div>' +
        '<div class="player-list">' + playerCards + '</div></section>' +
        panel +
      '</div>' +
      '<div class="room-bottom"><span>КОМНАТА KOPAY GAMES</span><span>2—4 ИГРОКА</span></div>' +
    '</main>'

  document.querySelector('#home-brand').addEventListener('click', function (event) {
    event.preventDefault()
    handleLeaveRoom()
  })

  document.querySelector('#leave-room').addEventListener('click', handleLeaveRoom)
  document.querySelector('#copy-code').addEventListener('click', async function () {
    try {
      await navigator.clipboard.writeText(room.code)
      showToast('Код комнаты скопирован.', 'success')
    } catch (error) {
      showToast('Не удалось скопировать. Код: ' + room.code, 'error')
    }
  })

  const readyButton = document.querySelector('#toggle-ready')
  if (readyButton) {
    readyButton.addEventListener('click', async function () {
      readyButton.disabled = true
      try {
        await setPlayerReady(roomSession.roomId, !(me && me.is_ready))
        await refreshRoom()
        renderRoom()
      } catch (error) {
        showToast(error.message || 'Не удалось изменить готовность.', 'error')
        readyButton.disabled = false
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
        showToast(error.message || 'Не удалось начать матч.', 'error')
        startButton.disabled = false
      }
    })
  }

  app.querySelectorAll('[data-game-key]').forEach(function (button) {
    button.addEventListener('click', function () {
      const key = button.getAttribute('data-game-key')
      const index = selectedVoteGames.indexOf(key)
      if (index >= 0) {
        selectedVoteGames.splice(index, 1)
      } else if (selectedVoteGames.length < 5) {
        selectedVoteGames.push(key)
      } else {
        showToast('Можно выбрать не больше пяти игр.', 'error')
        return
      }
      renderRoom()
    })
  })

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
}

async function handleLeaveRoom() {
  if (!roomSession) {
    renderHome()
    return
  }

  const session = roomSession
  stopRoomServices()
  try {
    if (session.isHost) {
      await closeRoom(session.roomId)
    } else {
      await leaveRoom(session.roomId)
    }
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
  if (!saved) {
    renderHome()
    return
  }

  try {
    await signInAsGuest()
    roomSession = JSON.parse(saved)
    await refreshRoom()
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
    showToast('Не удалось восстановить прошлую комнату. Можно создать новую.', 'error')
  }
}

restoreSavedRoom()
