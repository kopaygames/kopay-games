import {
  hostStartMatchGame,
  hostSetGamePhase,
  hostAutoSelectArtistWord,
  hostAutoSelectHeroChoice,
  hostPickFunnyPrompt,
  hostPickAdultFunnyPrompt,
  hostPickAdultWhatScenario,
  hostPauseMatchGame,
  submitGameEntry,
  hostSetGameSecret,
  hostPrepareFunnyCards,
  hostPrepareDrawWordOptions,
  hostPrepareBluffFact,
  hostPrepareQuizSecret,
  hostShowDrawHint,
  hostRevealBluffStory,
  getReactionSchedule,
  hostRevealGameRound,
  hostFinishMatchGame,
  hostAdvanceMatchGame
} from '../core/room-api.js'
import { getGameDefinition } from './catalog.js'

const reactionSchedules = new Map()
const drawHintTimers = new Map()
import {
  FUNNY_CATEGORIES,
  DRAW_WORD_META,
  BLUFF_FACTS,
  QUIZ_QUESTIONS,
  WHAT_SCENARIOS,
  pickRandom,
  acceptedDrawAnswer
} from './content.js'

function h(value) {
  return String(value == null ? '' : value).replace(/[&<>"']/g, function (char) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]
  })
}

function currentState(snapshot) {
  return (snapshot.currentGame && snapshot.currentGame.public_state) || {}
}

function currentRound(snapshot) {
  return Number(currentState(snapshot).round_no || 0)
}

function mePlayer(snapshot, session) {
  return (snapshot.players || []).find((player) => player.id === session.playerId) || null
}

function entryFor(snapshot, roundNo, playerId, entryKey) {
  return (snapshot.gameEntries || []).find((entry) =>
    entry.round_no === roundNo &&
    entry.player_id === playerId &&
    entry.entry_key === entryKey
  ) || null
}

function entriesFor(snapshot, roundNo, entryKey) {
  return (snapshot.gameEntries || []).filter((entry) =>
    entry.round_no === roundNo &&
    (!entryKey || entry.entry_key === entryKey)
  )
}

function scoresFor(snapshot) {
  const state = currentState(snapshot)
  const scores = Object.assign({}, state.scores || {})
  ;(snapshot.players || []).forEach((player) => {
    if (typeof scores[player.id] !== 'number') scores[player.id] = 0
  })
  return scores
}

function scoreRows(snapshot, scores) {
  return (snapshot.players || [])
    .map((player) => ({ player, score: Number(scores[player.id] || 0) }))
    .sort((a, b) => b.score - a.score)
    .map((item, index) =>
      '<div class="game-score-row"><span class="game-score-rank">' + String(index + 1).padStart(2, '0') +
      '</span><strong>' + h(item.player.nickname) + '</strong><b>' + item.score + '</b></div>'
    ).join('')
}

function timerLabel(game) {
  if (!game || !game.phase_started_at || !game.phase_duration_seconds) return '—'
  if (game.phase_paused_at) return 'ПАУЗА'
  const end = new Date(game.phase_started_at).getTime() + Number(game.phase_duration_seconds) * 1000
  const remain = Math.max(0, Math.ceil((end - Date.now()) / 1000))
  return String(Math.floor(remain / 60)).padStart(2, '0') + ':' + String(remain % 60).padStart(2, '0')
}

function phaseText(game, state) {
  const labels = {
    setup: 'Подготовка',
    'category-selection': 'Выбор категории',
    'answer-writing': 'Пишем ответы',
    vote: game.game_key === 'bluff-master' ? 'Голосование' : 'Выбор ответа',
    'word-selection': 'Выбор слова',
    'drawing-guessing': 'Рисование и угадывание',
    story: 'История рассказчика',
    question: 'Вопрос',
    'question-reveal': 'Ответ раскрыт',
    'hero-choice': 'Выбор героя',
    predictions: 'Предсказания',
    signal: 'Сигнал реакции',
    reveal: 'Раскрытие',
    'round-results': 'Результаты раунда',
    'game-results': 'Итоги игры'
  }
  return labels[game.phase_key] || state.stage || 'Игровой этап'
}

function themeHeader(game, snapshot) {
  const state = currentState(snapshot)
  return '<div class="game-world-header">' +
    '<div class="game-world-brand"><span class="game-world-mark">' + h(game.mascot.name.slice(0, 1)) + '</span><div><strong>' +
    h(game.title) + '</strong><small>' + h(game.subtitle) + '</small></div></div>' +
    '<div class="game-world-meta"><span>ИГРА ' + String(snapshot.currentGame.position).padStart(2, '0') + ' / 05</span>' +
    '<span>РАУНД ' + (state.round_no || 0) + '</span><span class="game-world-clock" data-game-clock>' + timerLabel(snapshot.currentGame) + '</span></div></div>'
}

function renderScoreboard(snapshot) {
  return '<section class="game-scoreboard"><div class="game-section-label">ТЕКУЩИЕ ОЧКИ</div>' +
    scoreRows(snapshot, scoresFor(snapshot)) + '</section>'
}

function renderSvgDrawing(snapshot, roundNo) {
  const entry = entriesFor(snapshot, roundNo, 'drawing').find((item) => item.payload && Array.isArray(item.payload.strokes))
  const strokes = entry ? entry.payload.strokes : []
  const paths = strokes.map((stroke) => {
    const points = stroke.points || []
    if (!points.length) return ''
    const width = Math.max(2, Number(stroke.width || 5) * 1.5)
    const color = h(stroke.color || '#292B2A')
    const d = points.map((point, index) => {
      const x = (Number(point.x) * 1000).toFixed(1)
      const y = (Number(point.y) * 560).toFixed(1)
      if (!index) return 'M' + x + ' ' + y
      return 'L' + x + ' ' + y
    }).join(' ') + (points.length === 1 ? ' l0.1 0.1' : '')
    return '<path d="' + d + '" fill="none" stroke="' + color +
      '" stroke-width="' + width +
      '" stroke-linecap="round" stroke-linejoin="round"/>'
  }).join('')
  return '<svg class="game-live-drawing" viewBox="0 0 1000 560" role="img" aria-label="Текущий рисунок">' + paths + '</svg>'
}

function hasTiedQuizLeader(scores) {
  const values = Object.values(scores || {}).map((value) => Number(value || 0))
  if (values.length < 2) return false
  const best = Math.max(...values)
  return values.filter((value) => value === best).length > 1
}

function quizTiebreakWinner(entries) {
  return (entries || [])
    .filter((entry) => entry.entry_key === 'quiz-answer' && entry.payload?.is_correct)
    .sort((a,b) =>
      new Date(a.submitted_at || 0).getTime() - new Date(b.submitted_at || 0).getTime() ||
      String(a.id || '').localeCompare(String(b.id || ''))
    )[0] || null
}

function getHostAction(game, state) {
  const phase = game.phase_key
  if (game.status === 'waiting') return { action: 'start-game', label: 'Запустить мини-игру' }
  if (game.status === 'finished') return { action: 'advance-match', label: 'Следующая игра матча' }
  if (phase === 'setup' || phase === 'round-results' || phase === 'question-reveal') {
    const total = game.game_key === 'quiz-chaos'
      ? Number(game.settings && game.settings.question_count || 10)
      : game.game_key === 'reaction-battle'
        ? Number(game.settings && game.settings.rounds || 5)
        : (state.round_total || 0)
    if (state.round_no >= total && total > 0) {
      if (
        game.game_key === 'quiz-chaos' &&
        hasTiedQuizLeader(state.scores) &&
        Number(state.tiebreak_round_count || 0) < 3
      ) {
        return { action:'start-quiz-tiebreak', label:'Решающий вопрос — развязать ничью' }
      }
      return { action:'finish-game', label:'Завершить мини-игру' }
    }
    return { action: 'start-round', label: phase === 'setup' ? 'Начать первый раунд' : 'Следующий раунд' }
  }
  if (phase === 'category-selection') {
    return state.category
      ? { action: 'start-funny-answers', label: 'Показать задание' }
      : { action: 'wait', label: 'Ожидаем выбор категории', disabled: true }
  }
  if (phase === 'answer-writing') return { action: 'prepare-funny-vote', label: 'Завершить ответы и показать карточки' }
  if (phase === 'vote') return { action: 'reveal-round', label: 'Раскрыть результат голосования' }
  if (phase === 'word-selection') return state.word_ready
    ? { action: 'start-drawing', label: 'Начать рисование и угадывание' }
    : { action: 'wait', label: 'Ожидаем выбор художника', disabled: true }
  if (phase === 'drawing-guessing') return { action: 'reveal-round', label: 'Завершить раунд и раскрыть слово' }
  if (phase === 'story') return state.story_submitted
    ? { action: 'start-bluff-vote', label: 'Показать историю и начать голосование' }
    : { action: 'wait', label: 'Ожидаем историю рассказчика', disabled: true }
  if (phase === 'question') return { action: 'reveal-round', label: 'Завершить вопрос и показать ответ' }
  if (phase === 'hero-choice') return state.hero_choice_submitted
    ? { action: 'start-predictions', label: 'Открыть предсказания' }
    : { action: 'wait', label: 'Ожидаем выбор героя', disabled: true }
  if (phase === 'predictions') return { action: 'reveal-round', label: 'Раскрыть предсказания' }
  if (phase === 'signal') return { action: 'reveal-round', label: 'Завершить испытание реакции' }
  if (phase === 'reveal') return { action: 'reveal-round', label: 'Показать результаты' }
  return { action: 'wait', label: 'Ожидаем действия игроков', disabled: true }
}

function renderFunnyHost(snapshot) {
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const judge = (snapshot.players || []).find((player) => player.id === state.judge_player_id)
  const cards = snapshot.funnyVoteCards || state.vote_cards || []
  const answersCount = Number(state.answer_count || entriesFor(snapshot, round, 'answer').length)
  const cardsHtml = cards.map((card, index) =>
    '<div class="funny-answer-card"><span>' + String.fromCharCode(65 + index) + '</span><p>' + h(card.text) + '</p></div>'
  ).join('')
  let content = ''
  if (snapshot.currentGame.phase_key === 'category-selection') {
    content = '<div class="game-prompt-card"><span>СУДЬЯ РАУНДА</span><h2>' + h(judge ? judge.nickname : 'Игрок') + '</h2><p>Выбирает тему на телефоне. Гриф ждёт!</p></div>'
  } else if (snapshot.currentGame.phase_key === 'answer-writing') {
    content = '<div class="game-prompt-card"><span>' + h(state.category_label || 'ЗАДАНИЕ') + '</span><h2>' + h(state.question || '') + '</h2><p>Ответов получено: ' + answersCount + ' / ' + Math.max(0, snapshot.players.length - 1) + '</p></div>'
  } else if (snapshot.currentGame.phase_key === 'vote') {
    content = '<div class="game-prompt-card"><span>АНОНИМНЫЕ ОТВЕТЫ</span><h2>' + h(state.question || '') + '</h2><div class="funny-card-grid">' + cardsHtml + '</div><p>Судья: ' + h(judge ? judge.nickname : '') + '</p></div>'
  } else if (snapshot.currentGame.phase_key === 'round-results') {
    content = '<div class="game-prompt-card game-result-card"><span>РАУНД ЗАВЕРШЁН</span><h2>' + h((state.round_result && state.round_result.title) || 'Результаты раунда') + '</h2><p>' +
      h((state.round_result && state.round_result.description) || '') + '</p></div>'
  } else {
    content = '<div class="game-prompt-card"><span>ВЕЧЕР НАЧИНАЕТСЯ</span><h2>Гриф готов к игре!</h2><p>HOST управляет раундами. Игроки отвечают со своих телефонов.</p></div>'
  }
  return content
}

function renderDrawHost(snapshot) {
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const artist = (snapshot.players || []).find((player) => player.id === state.artist_player_id)
  const guesses = entriesFor(snapshot, round, 'guess').filter((entry) => entry.payload && entry.payload.is_correct)
  const drawing = renderSvgDrawing(snapshot, round)
  let content = ''
  if (snapshot.currentGame.phase_key === 'word-selection') {
    content = '<div class="game-prompt-card"><span>ХУДОЖНИК</span><h2>' + h(artist ? artist.nickname : '') + '</h2><p>Получает три секретных слова. Остальные пока ждут.</p></div>'
  } else if (snapshot.currentGame.phase_key === 'drawing-guessing') {
    content = '<div class="game-prompt-card"><span>ЖИВОЙ ХОЛСТ</span><h2>' + h(artist ? artist.nickname : '') + ' рисует</h2>' +
      drawing + '<p>Правильно угадали: ' + Number(state.correct_guess_count || guesses.length) + ' / ' + Math.max(0, snapshot.players.length - 1) + '</p>' +
      (state.hint_shown ? '<div class="game-public-note">ПОДСКАЗКА: ' + h(state.hint_text || '') + '</div>' : '') + '</div>'
  } else if (snapshot.currentGame.phase_key === 'round-results') {
    content = '<div class="game-prompt-card"><span>СЕКРЕТ РАСКРЫТ</span><h2>' + h((state.round_result && state.round_result.answer) || 'Рисунок завершён') + '</h2>' +
      drawing + '<p>' + h((state.round_result && state.round_result.description) || '') + '</p></div>'
  } else {
    content = '<div class="game-prompt-card"><span>ТВОРЧЕСКАЯ МАСТЕРСКАЯ</span><h2>Гриф наточил карандаш!</h2><p>Подготовьтесь к первому рисунку.</p></div>'
  }
  return content
}

function renderBluffHost(snapshot) {
  const state = currentState(snapshot)
  const storyteller = (snapshot.players || []).find((player) => player.id === state.storyteller_player_id)
  const ballots = entriesFor(snapshot, Number(state.round_no || 0), 'ballot')
  let content = ''
  if (snapshot.currentGame.phase_key === 'story' || snapshot.currentGame.phase_key === 'vote') {
    content = '<div class="game-prompt-card"><span>ДЕЛО №' + String(state.round_no || 1).padStart(2, '0') + '</span><h2>' + h(state.question || '') + '</h2>' +
      '<p>Рассказчик: ' + h(storyteller ? storyteller.nickname : '') + '</p>' +
      '<div class="game-public-note">' + (snapshot.currentGame.phase_key === 'story' ? 'Готовит объяснение. Секретная роль ему известна.' : '«' + h(state.story_text || '') + '»') + '</div></div>'
  } else if (snapshot.currentGame.phase_key === 'round-results') {
    content = '<div class="game-prompt-card"><span>РАЗОБЛАЧЕНИЕ</span><h2>' + h((state.round_result && state.round_result.title) || 'Роль раскрыта') + '</h2><p>' + h((state.round_result && state.round_result.description) || '') + '</p></div>'
  } else {
    content = '<div class="game-prompt-card"><span>ТАЙНЫЙ КЛУБ</span><h2>Сможете отличить правду от выдумки?</h2><p>Финт уже знает ответ. Но он вам не скажет.</p></div>'
  }
  const ballotCount = Number(state.ballot_count ?? ballots.length);
  return content + (snapshot.currentGame.phase_key === 'vote' ? '<div class="game-public-note">Получено голосов: ' + ballotCount + ' / ' + Math.max(0, snapshot.players.length - 1) + '</div>' : '')
}

function renderQuizHost(snapshot) {
  const state = currentState(snapshot)
  const questionNo = Number(state.round_no || 0)
  if (snapshot.currentGame.phase_key === 'question' || snapshot.currentGame.phase_key === 'question-reveal') {
    const options = (state.options || []).map((option, index) =>
      '<div class="quiz-option"><b>' + String.fromCharCode(65 + index) + '</b><span>' + h(option) + '</span></div>'
    ).join('')
    const q = QUIZ_QUESTIONS.find((item) => item.id === state.question_id)
    const answerProgress = Number(state.quiz_answer_count || 0)
    const progress = snapshot.currentGame.phase_key === 'question'
      ? '<div class="game-public-note">ОТВЕТОВ ПОЛУЧЕНО: ' + answerProgress + ' / ' + snapshot.players.length + '</div>'
      : ''
    const kind = state.question_type === 'true-false' ? 'ПРАВДА / ЛОЖЬ'
      : state.question_type === 'visual' ? 'ВИЗУАЛЬНАЯ ЗАГАДКА' : 'ВОПРОС НА ЗНАНИЯ'
    const visual = state.visual_prompt
      ? '<div class="quiz-visual-prompt" aria-label="Визуальная подсказка">' + h(state.visual_prompt) + '</div>'
      : ''
    return '<div class="quiz-live-board"><div class="quiz-question-top"><span>' + (state.is_tiebreak ? 'РЕШАЮЩИЙ ВОПРОС' : 'ВОПРОС ' + questionNo) + ' · ' + kind + '</span>' +
      (state.is_tiebreak ? '<strong>СУДЬБА ИГРЫ</strong>' : state.is_bonus ? '<strong>2× ХАОС</strong>' : '<em>БИП-БИП!</em>') + '</div><h2>' + h(state.question || '') + '</h2>' +
      visual + '<div class="quiz-options-grid">' + options + '</div>' + progress +
      (snapshot.currentGame.phase_key === 'question-reveal' && q ? '<div class="quiz-correct-answer">ПРАВИЛЬНО: ' + h(q.options[Number(state.correct_option)]) + '<p>' + h(state.revealed_explanation || '') + '</p></div>' : '') +
      '</div>'
  }
  return '<div class="quiz-live-board"><span>БИП ГОТОВ</span><h2>Большой квиз начинается!</h2><p>Пять, десять или пятнадцать вопросов — кто сегодня энциклопедия?</p></div>'
}

function renderWhatHost(snapshot) {
  const state = currentState(snapshot)
  const hero = (snapshot.players || []).find((player) => player.id === state.hero_player_id)
  const predictionCount = Number(state.prediction_count || 0)
  const options = (state.options || []).map((option, index) =>
    '<div class="what-option"><span>' + String.fromCharCode(65 + index) + '</span>' + h(option) + '</div>'
  ).join('')
  if (snapshot.currentGame.phase_key === 'hero-choice' || snapshot.currentGame.phase_key === 'predictions') {
    return '<div class="what-story-card"><span>ГЛАВНЫЙ ГЕРОЙ · ' + h(hero ? hero.nickname : '') + '</span><h2>' + h(state.situation || '') + '</h2>' +
      '<div class="what-option-grid">' + options + '</div><p>' +
      (snapshot.currentGame.phase_key === 'hero-choice' ? 'Герой выбирает свой ответ тайно.' : 'Остальные пытаются предсказать выбор героя. Голосов: ' + predictionCount + ' / ' + Math.max(0, snapshot.players.length - 1)) + '</p></div>'
  }
  if (snapshot.currentGame.phase_key === 'round-results') {
    return '<div class="what-story-card"><span>РАЗБОР ПОЛЁТОВ</span><h2>' + h((state.round_result && state.round_result.answer) || 'Ответ раскрыт') + '</h2><p>' + h((state.round_result && state.round_result.description) || '') + '</p></div>'
  }
  return '<div class="what-story-card"><span>БУМАЖНЫЙ ТЕАТР</span><h2>Насколько хорошо вы знаете друг друга?</h2><p>Вари готовит первую ситуацию.</p></div>'
}

function renderReactionHost(snapshot) {
  const state = currentState(snapshot)
  const entries = entriesFor(snapshot, Number(state.round_no || 0), 'reaction-result')
  const rows = entries.map((entry) => {
    const player = snapshot.players.find((item) => item.id === entry.player_id)
    return '<div class="reaction-result-row"><strong>' + h(player ? player.nickname : '') + '</strong><span>' +
      (entry.payload.false_start ? 'ФАЛЬСТАРТ' : (Number(entry.payload.reaction_ms || 0) + ' мс')) + '</span></div>'
  }).join('')
  const received = Number(state.reaction_count || 0)
  const progress = snapshot.currentGame.phase_key === 'signal'
    ? '<p class="reaction-progress">РЕЗУЛЬТАТОВ ПОЛУЧЕНО: ' + received + ' / ' + snapshot.players.length + '</p>'
    : ''
  return '<div class="reaction-arena"><div class="reaction-arena-top"><span>ИСПЫТАНИЕ ' + (state.round_no || 0) + ' / ' + (state.round_total || 5) + '</span><strong>' +
    (snapshot.currentGame.phase_key === 'signal' ? 'НЕ МОРГАЙ' : 'ПРИГОТОВЬСЯ') + '</strong></div>' +
    '<div class="reaction-signal-board"><span>' + (snapshot.currentGame.phase_key === 'signal' ? 'ЖДИТЕ СИГНАЛА' : 'ТИК-ТАК') + '</span></div>' +
    progress + (rows ? '<div class="reaction-results-preview">' + rows + '</div>' : '<p>Результаты появятся после испытания.</p>') + '</div>'
}

export function renderServerFinalScoreRows(snapshot) {
  const results = (snapshot.gameResults || []).filter((item) => item.match_game_id === snapshot.currentGame.id)
  const scores = new Map(results.map((item) => [item.player_id, Number(item.points || 0)]))
  return (snapshot.players || [])
    .map((player) => ({ player, score: Number(scores.get(player.id) || 0) }))
    .sort((a,b) => b.score - a.score)
    .map((item,index) =>
      '<div class="game-score-row"><span class="game-score-rank">' + String(index+1).padStart(2,'0') +
      '</span><strong>' + h(item.player.nickname) + '</strong><b>' + item.score + '</b></div>'
    ).join('')
}

export function renderGameHost(snapshot) {
  const game = snapshot.currentGame
  if (!game) return '<section class="game-shell"><div class="game-prompt-card"><h2>Игровой экран ожидает следующую игру.</h2></div></section>'
  const def = getGameDefinition(game.game_key)
  const state = currentState(snapshot)
  const action = getHostAction(game, state)
  let body = ''
  if (game.status === 'waiting') {
    body = '<div class="game-start-card"><div class="mascot-label">' + h(def.mascot.name) + ' · ' + h(def.mascot.species) + '</div>' +
      '<h2>' + h(def.title) + '</h2><p>' + h(def.description) + '</p><button class="game-action-primary" data-game-action="start-game">Начать игру</button></div>'
  } else if (game.status === 'finished') {
    body = '<div class="game-finished-card"><span>ИГРА ЗАВЕРШЕНА</span><h2>' + h(def.title) + '</h2>' +
      '<p>Результаты сохранены. MATCH POINTS начислены.</p><div class="game-final-scores">' + scoreRows(snapshot, scoresFor(snapshot)) + '</div>' +
      '<button class="game-action-primary" data-game-action="advance-match">Следующая игра матча</button></div>'
  } else {
    const renderer = {
      'funny-answers': renderFunnyHost,
      'draw-guess': renderDrawHost,
      'bluff-master': renderBluffHost,
      'quiz-chaos': renderQuizHost,
      'what-would-you-do': renderWhatHost,
      'reaction-battle': renderReactionHost
    }[game.game_key]
    body = renderer ? renderer(snapshot) : '<div class="game-prompt-card"><h2>Игровой этап</h2></div>'
    const paused = Boolean(game.phase_paused_at)
    const hasTimedPhase = Boolean(game.phase_paused_at || (game.phase_started_at && game.phase_duration_seconds))
    body += '<div class="game-host-controls"><button class="game-action-primary" data-game-action="' + h(action.action) + '" ' +
      (action.disabled ? 'disabled' : '') + '>' + h(action.label) + '</button>' +
      (hasTimedPhase ? '<button class="game-action-secondary" data-game-action="' + (paused ? 'resume' : 'pause') + '">' +
      (paused ? 'Продолжить' : 'Пауза') + '</button>' : '') +
      '<button class="game-action-quiet" data-game-action="skip-stage">Пропустить этап</button></div>'
  }

  return '<section class="game-shell ' + h(def.theme) + '">' +
    themeHeader(def, snapshot) +
    '<div class="game-host-scene">' + body + '</div>' +
    '<div class="game-mascot-quote"><span class="game-mascot-avatar">' + h(def.mascot.name.slice(0,1)) + '</span><div><strong>' + h(def.mascot.name) + '</strong><p>' +
    h(def.mascot.line) + '</p></div></div>' +
    renderScoreboard(snapshot) +
    '<div class="game-host-footer">HOST УПРАВЛЯЕТ ЭТАПАМИ · ИГРОКИ УЧАСТВУЮТ С ТЕЛЕФОНОВ</div>' +
    '</section>'
}

function renderChoiceButtons(options, entryKey, fieldName, selectedValue, locked = false) {
  return '<div class="game-choice-list">' + options.map((option, index) => {
    const value = typeof option === 'string' ? String(index) : String(option.value)
    const label = typeof option === 'string' ? option : option.label
    const active = selectedValue != null && String(selectedValue) === value
    return '<button class="game-choice-button' + (active ? ' is-selected' : '') + '" data-entry-choice="' + h(entryKey) +
      '" data-choice-value="' + h(value) + '" data-choice-field="' + h(fieldName || 'choice') + '"' +
      (locked ? ' disabled aria-disabled="true"' : '') + '>' +
      '<span>' + String.fromCharCode(65 + index) + '</span><strong>' + h(label) + '</strong></button>'
  }).join('') + '</div>'
}

function renderTextEntry(entryKey, placeholder, buttonLabel, maxLength, existingValue) {
  return '<form class="game-entry-form" data-game-form="' + h(entryKey) + '">' +
    '<textarea class="game-textarea" name="text" maxlength="' + (maxLength || 240) + '" placeholder="' + h(placeholder) +
    '" data-draft-key="' + h(entryKey) + '">' + h(existingValue || '') + '</textarea>' +
    '<button class="game-action-primary" type="submit">' + h(buttonLabel || 'Отправить') + '</button></form>'
}

function renderPlayerFunny(snapshot, session, me) {
  const game = snapshot.currentGame
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const isJudge = state.judge_player_id === session.playerId
  const categoryEntry = entryFor(snapshot, round, session.playerId, 'category-choice')
  const answerEntry = entryFor(snapshot, round, session.playerId, 'answer')
  const voteEntry = entryFor(snapshot, round, session.playerId, 'judge-vote')
  if (game.phase_key === 'category-selection') {
    if (!isJudge) return '<div class="game-player-wait"><h2>Судья выбирает тему</h2><p>Гриф уже приготовил задания. Пока можно размять фантазию.</p></div>'
    return '<div class="game-player-task"><span>ТВОЯ ОЧЕРЕДЬ СУДИТЬ</span><h2>Выбери категорию</h2><div class="game-category-grid">' +
      FUNNY_CATEGORIES.map((category) => '<button class="game-category-button" data-entry-choice="category-choice" data-choice-field="category" data-choice-value="' +
        h(category.id) + '"><span>' + category.icon + '</span><strong>' + h(category.title) + '</strong></button>').join('') +
      '</div><p>У тебя 15 секунд. Задание выберется случайно, если не успеешь.</p></div>'
  }
  if (game.phase_key === 'answer-writing') {
    if (isJudge) return '<div class="game-player-wait"><h2>Ты сегодня судья</h2><p>Прочитай ответы после их перемешивания и выбери самый смешной.</p></div>'
    return '<div class="game-player-task"><span>ЗАДАНИЕ РАУНДА</span><h2>' + h(state.question || '') + '</h2>' +
      renderTextEntry('answer','Придумай самый смешной ответ…','Отправить ответ',160,answerEntry && answerEntry.payload.text) +
      '<p>Можно менять ответ до конца таймера. Фильтр нецензурной лексики включён.</p></div>'
  }
  if (game.phase_key === 'vote') {
    if (!isJudge) return '<div class="game-player-wait"><h2>Судья выбирает победителя</h2><p>Карточки уже на большом экране. Сейчас узнаем автора самого смешного ответа.</p></div>'
    const cards = (snapshot.funnyVoteCards || state.vote_cards || []).map((card,index) =>
      '<button class="funny-player-card" data-entry-choice="judge-vote" data-choice-field="card_token" data-choice-value="' + h(card.token) + '">' +
      '<span>' + String.fromCharCode(65+index) + '</span><p>' + h(card.text) + '</p></button>'
    ).join('')
    return '<div class="game-player-task"><span>ТЫ СЕГОДНЯ СУДЬЯ</span><h2>Выбери лучший ответ</h2><div class="funny-player-cards">' + cards + '</div>' +
      (voteEntry ? '<p>Выбор сохранён. Можно изменить до конца таймера.</p>' : '<p>Обязательный выбор — пропустить нельзя.</p>') + '</div>'
  }
  if (game.phase_key === 'round-results' || game.phase_key === 'reveal') {
    return '<div class="game-player-wait"><h2>Раунд завершён!</h2><p>' + h((state.round_result && state.round_result.description) || 'Смотри результаты на большом экране.') + '</p></div>'
  }
  return '<div class="game-player-wait"><h2>Ожидаем следующий раунд</h2><p>Гриф скоро выдаст новое задание.</p></div>'
}

function renderPlayerDraw(snapshot, session, me) {
  const game = snapshot.currentGame
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const isArtist = state.artist_player_id === session.playerId
  const wordEntry = entryFor(snapshot, round, session.playerId, 'secret-word')
  const drawingEntry = entryFor(snapshot, round, session.playerId, 'drawing')
  const guessEntry = entryFor(snapshot, round, session.playerId, 'guess')
  if (game.phase_key === 'word-selection') {
    if (!isArtist) return '<div class="game-player-wait"><h2>Художник выбирает слово</h2><p>Смотри на большой экран. Скоро начнётся гонка за угадывание!</p></div>'
    const options = snapshot.drawWordOptions || []
    return '<div class="game-player-task"><span>СЕКРЕТНОЕ СЛОВО</span><h2>Выбери, что будешь рисовать</h2><div class="game-word-options">' +
      options.map((word) => '<button class="game-word-button" data-word-id="' + h(word.id) + '"><strong>' + h(word.answer) + '</strong><small>' + h(word.difficulty) + '</small></button>').join('') +
      '</div><p>Остальные не увидят твой выбор. После выбора начнётся общий таймер.</p></div>'
  }
  if (game.phase_key === 'drawing-guessing') {
    if (isArtist) {
      return '<div class="game-player-task drawing-tool-panel"><span>ТВОЙ ХОЛСТ</span><h2>' + h(wordEntry && wordEntry.payload.answer || 'Рисуй так, чтобы догадались!') + '</h2>' +
        '<canvas class="artist-drawing-canvas" width="720" height="480" aria-label="Холст для рисования"></canvas>' +
        '<div class="drawing-tools"><div class="drawing-colors">' +
        ['#292B2A','#D95732','#E5AB28','#3159C9','#71A77D','#8B5C9E','#E99B57','#8B6548'].map((color,index) =>
          '<button class="drawing-color' + (index===0?' is-active':'') + '" style="--swatch:' + color + '" data-draw-color="' + color + '" aria-label="Выбрать цвет"></button>'
        ).join('') + '</div><div class="drawing-size">' +
        [3,7,13].map((size,index) => '<button data-draw-size="' + size + '" class="' + (index===1?'is-active':'') + '">' +
          ['Тонкая','Средняя','Толстая'][index] + '</button>').join('') +
        '</div><div class="drawing-actions"><button type="button" class="drawing-eraser" data-draw-eraser>Ластик</button><button type="button" data-draw-action="undo">Отменить</button><button type="button" data-draw-action="clear">Очистить</button></div></div>' +
        '<p>Не используй буквы и цифры. Только рисунок!</p></div>'
    }
    const correct = guessEntry && guessEntry.payload && guessEntry.payload.is_correct
    if (correct) return '<div class="game-player-wait game-guess-correct"><span>✓</span><h2>Ты угадал!</h2><p>Место и очки узнаешь после завершения раунда.</p></div>'
    return '<div class="game-player-task"><span>СМОТРИ НА БОЛЬШОЙ ЭКРАН</span><h2>Угадай, что нарисовано!</h2>' +
      (state.hint_shown ? '<div class="game-public-note">ПОДСКАЗКА ОТ ГРИФА: ' + h(state.hint_text || '') + '</div>' : '') +
      renderTextEntry('guess','Твой вариант ответа…','Проверить',100,'') +
      '<p>Попыток сколько угодно. Правильный ответ фиксируется по времени сервера.</p></div>'
  }
  if (game.phase_key === 'round-results' || game.phase_key === 'reveal') {
    return '<div class="game-player-wait"><h2>Рисунок раскрыт!</h2><p>' + h((state.round_result && state.round_result.description) || 'Посмотри результат на большом экране.') + '</p></div>'
  }
  return '<div class="game-player-wait"><h2>Ожидаем художника</h2><p>Гриф наточил карандаш.</p></div>'
}

function renderPlayerBluff(snapshot, session, me) {
  const game = snapshot.currentGame
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const isStoryteller = state.storyteller_player_id === session.playerId
  const roleEntry = entryFor(snapshot, round, session.playerId, 'private-role')
  const storyEntry = entryFor(snapshot, round, session.playerId, 'story')
  const ballotEntry = entryFor(snapshot, round, session.playerId, 'ballot')
  const fact = state.revealed_fact || null
  if (game.phase_key === 'story') {
    if (!isStoryteller) return '<div class="game-player-wait"><h2>Слушай рассказчика</h2><p>Не подсказывай ему и готовься решить, правда это или блеф.</p></div>'
    if (!roleEntry) return '<div class="game-player-task"><span>ТВОЯ СЕКРЕТНАЯ РОЛЬ</span><h2>' + h(state.question || '') + '</h2>' +
      '<button class="game-action-primary" data-game-action="draw-bluff-role">Вытянуть тайную роль</button><p>Ты не узнаешь, какая карта достанется, пока не откроешь её.</p></div>'
    const truth = roleEntry.payload.role === 'truth'
    return '<div class="game-player-task"><span>' + (truth ? 'КАРТА: ПРАВДА' : 'КАРТА: БЛЕФ') + '</span><h2>' + h(state.question || '') + '</h2>' +
      (truth ? '<div class="game-fact-card">' + h(roleEntry.payload.truth || '') + '</div><p>Перескажи факт своими словами, не зачитывай дословно.</p>' : '<p>Придумай убедительное объяснение. Твоя задача — заставить остальных поверить.</p>') +
      renderTextEntry('story','Твоё объяснение…','Отправить историю',280,storyEntry && storyEntry.payload.text) + '</div>'
  }
  if (game.phase_key === 'vote') {
    if (isStoryteller) return '<div class="game-player-wait"><h2>Теперь слово за остальными</h2><p>Смотри, удастся ли тебе их обмануть.</p></div>'
    const picked = ballotEntry && ballotEntry.payload.choice
    return '<div class="game-player-task"><span>ТВОЁ РЕШЕНИЕ</span><h2>Это правда или блеф?</h2><div class="game-fact-card">«' + h(state.story_text || '') + '»</div><div class="game-ballot-grid">' +
      '<button class="game-ballot truth' + (picked === 'truth' ? ' is-selected' : '') + '" data-entry-choice="ballot" data-choice-field="choice" data-choice-value="truth" aria-pressed="' + (picked === 'truth') + '">ПРАВДА</button>' +
      '<button class="game-ballot bluff' + (picked === 'bluff' ? ' is-selected' : '') + '" data-entry-choice="ballot" data-choice-field="choice" data-choice-value="bluff" aria-pressed="' + (picked === 'bluff') + '">БЛЕФ</button></div>' +
      (picked ? '<p>Голос сохранён. Можно изменить до окончания времени.</p>' : '') + '</div>'
  }
  if (game.phase_key === 'round-results') {
    const result = state.round_result || {}
    return '<div class="game-player-wait"><h2>' + h(result.title || 'Дело раскрыто!') + '</h2><p>' + h(result.description || 'Результаты раунда готовы.') + '</p></div>'
  }
  return '<div class="game-player-wait"><h2>Финт готовит досье</h2></div>'
}

function renderPlayerQuiz(snapshot, session, me) {
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const answer = entryFor(snapshot, round, session.playerId, 'quiz-answer')
  if (snapshot.currentGame.phase_key === 'question') {
    const kind = state.question_type === 'true-false' ? 'ПРАВДА / ЛОЖЬ'
      : state.question_type === 'visual' ? 'ВИЗУАЛЬНАЯ ЗАГАДКА' : 'ВОПРОС НА ЗНАНИЯ'
    const visual = state.visual_prompt
      ? '<div class="quiz-visual-prompt" aria-label="Визуальная подсказка">' + h(state.visual_prompt) + '</div>'
      : ''
    return '<div class="game-player-task quiz-player-task"><span>' + (state.is_tiebreak ? 'РЕШАЮЩИЙ ВОПРОС' : 'ВОПРОС ' + round) + ' · ' + kind + (state.is_tiebreak ? ' · СУДЬБА ИГРЫ' : state.is_bonus ? ' · 2× ХАОС' : '') + '</span><h2>' + h(state.question || '') + '</h2>' +
      visual + renderChoiceButtons(state.options || [], 'quiz-answer', 'choice', answer && answer.payload.choice) +
      '<p>' + (answer ? 'Твой текущий ответ сохранён. Можно изменить до окончания времени.' : 'Выбери один вариант. Ответ можно изменить до окончания времени.') + '</p></div>'
  }
  if (snapshot.currentGame.phase_key === 'question-reveal') {
    if (state.is_tiebreak) {
      const winner = quizTiebreakWinner(entriesFor(snapshot,round,'quiz-answer'))
      const won = winner && winner.player_id === session.playerId
      const title = won ? 'Ты выиграл решающий вопрос! +1' :
        answer && answer.payload.is_correct ? 'Верно, но другой игрок ответил быстрее' : 'Ответ раскрыт'
      return '<div class="game-player-wait"><h2>' + title + '</h2><p>' + h(state.revealed_explanation || '') + '</p></div>'
    }
    return '<div class="game-player-wait"><h2>' + (answer && answer.payload.is_correct ? 'Верно! +' + (state.is_bonus ? 200 : 100) : 'Ответ раскрыт') + '</h2><p>' + h(state.revealed_explanation || '') + '</p></div>'
  }
  return '<div class="game-player-wait"><h2>Бип готовит вопрос</h2></div>'
}

function renderPlayerWhat(snapshot, session, me) {
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const isHero = state.hero_player_id === session.playerId
  const heroEntry = entryFor(snapshot, round, session.playerId, 'hero-choice')
  const prediction = entryFor(snapshot, round, session.playerId, 'prediction')
  if (snapshot.currentGame.phase_key === 'hero-choice') {
    if (!isHero) return '<div class="game-player-wait"><h2>Главный герой выбирает</h2><p>Попробуй представить, что бы ты сделал на его месте.</p></div>'
    return '<div class="game-player-task"><span>ТВОЯ СИТУАЦИЯ</span><h2>' + h(state.situation || '') + '</h2>' +
      renderChoiceButtons(state.options || [], 'hero-choice', 'choice', heroEntry && heroEntry.payload.choice, Boolean(heroEntry)) +
      (heroEntry ? '<p>Выбор сохранён и зафиксирован до раскрытия раунда.</p>' : '<p>Выбери вариант, который действительно ближе тебе. После отправки его нельзя будет изменить.</p>') + '</div>'
  }
  if (snapshot.currentGame.phase_key === 'predictions') {
    if (isHero) return '<div class="game-player-wait"><h2>Другие пытаются тебя предсказать</h2><p>Не раскрывай свой выбор!</p></div>'
    return '<div class="game-player-task"><span>УГАДАЙ ВЫБОР ДРУГА</span><h2>' + h(state.situation || '') + '</h2>' +
      renderChoiceButtons(state.options || [], 'prediction', 'choice', prediction && prediction.payload.choice) +
      '<p>Предскажи, что выбрал ' + h((snapshot.players.find((p) => p.id === state.hero_player_id) || {}).nickname || 'главный герой') + '.</p></div>'
  }
  if (snapshot.currentGame.phase_key === 'round-results') {
    const result = state.round_result || {}
    return '<div class="game-player-wait"><span>ВЫБОР ГЕРОЯ</span><h2>' + h(result.answer || result.title || 'Выбор раскрыт!') + '</h2><p>' + h(result.description || '') + '</p></div>'
  }
  return '<div class="game-player-wait"><h2>Вари готовит ситуацию</h2></div>'
}

function renderPlayerReaction(snapshot, session) {
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const result = entryFor(snapshot, round, session.playerId, 'reaction-result')
  if (result) {
    return '<div class="game-player-wait"><h2>' + (result.payload.false_start ? 'Фальстарт!' : 'Зафиксировано: ' + Number(result.payload.reaction_ms || 0) + ' мс') + '</h2><p>Тик записал твой результат.</p></div>'
  }
  if (snapshot.currentGame.phase_key === 'signal') {
    return '<div class="game-player-task reaction-player-task"><span>ИСПЫТАНИЕ ' + round + '</span><h2>Не жми раньше времени!</h2>' +
      '<button class="reaction-press-button" data-reaction-press>ЖДИ СИГНАЛА</button><p>Раннее нажатие считается фальстартом.</p></div>'
  }
  return '<div class="game-player-wait"><h2>Тик готовится к старту</h2></div>'
}

export function renderGamePlayer(snapshot, session) {
  const game = snapshot.currentGame
  const me = mePlayer(snapshot, session)
  if (!game) return '<section class="game-shell"><div class="game-player-wait"><h2>Ожидаем игру на большом экране</h2></div></section>'
  const def = getGameDefinition(game.game_key)
  if (game.phase_paused_at) {
    return '<section class="game-shell ' + h(def.theme) + ' game-player-shell">' +
      themeHeader(def, snapshot) +
      '<div class="game-player-scene"><div class="game-player-wait"><span>HOST PAUSE</span><h2>Пауза</h2><p>Ведущий временно остановил раунд. Таймер заморожен. Можно перевести дух.</p></div></div>' +
      '<div class="game-player-mascot"><strong>' + h(def.mascot.name) + ':</strong> ' + h(def.mascot.line) + '</div>' +
      '<div class="game-player-footer">ОЖИДАЕМ ПРОДОЛЖЕНИЯ ОТ HOST</div></section>'
  }
  if (game.status === 'waiting') {
    return '<section class="game-shell ' + h(def.theme) + '"><div class="game-player-wait"><h2>' + h(def.title) + '</h2><p>HOST скоро запустит эту игру. Приготовься!</p></div></section>'
  }
  if (game.status === 'finished') {
    return '<section class="game-shell ' + h(def.theme) + '"><div class="game-player-wait"><h2>Игра завершена!</h2><p>Результаты добавлены в общий матч.</p></div></section>'
  }
  const renderer = {
    'funny-answers': renderPlayerFunny,
    'draw-guess': renderPlayerDraw,
    'bluff-master': renderPlayerBluff,
    'quiz-chaos': renderPlayerQuiz,
    'what-would-you-do': renderPlayerWhat,
    'reaction-battle': renderPlayerReaction
  }[game.game_key]
  const body = renderer ? renderer(snapshot, session, me) : '<div class="game-player-wait"><h2>Ожидаем этап</h2></div>'
  return '<section class="game-shell ' + h(def.theme) + ' game-player-shell">' +
    themeHeader(def, snapshot) +
    '<div class="game-player-scene">' + body + '</div>' +
    '<div class="game-player-mascot"><strong>' + h(def.mascot.name) + ':</strong> ' + h(def.mascot.line) + '</div>' +
    '<div class="game-player-footer">ТВОЙ ТЕЛЕФОН — ИГРОВОЙ ПУЛЬТ</div></section>'
}

async function setPhaseForHost(snapshot, phase, seconds, state, status = 'active') {
  return hostSetGamePhase(snapshot.currentGame.id, phase, seconds, state, status)
}

function playerForRound(snapshot, roundNo) {
  const players = (snapshot.players || []).slice().sort((a, b) =>
    new Date(a.joined_at).getTime() - new Date(b.joined_at).getTime()
  )
  return players[(roundNo - 1) % Math.max(1, players.length)]
}

function usedContent(state) {
  return Array.isArray(state.used_content_ids) ? state.used_content_ids : []
}


function startRoundData(snapshot) {
  const game = snapshot.currentGame
  const old = currentState(snapshot)
  const roundNo = Number(old.round_no || 0) + 1
  const players = snapshot.players || []
  const scores = scoresFor(snapshot)
  const used = usedContent(old).slice()
  if (game.game_key === 'funny-answers') {
    const judge = playerForRound(snapshot, roundNo)
    return {
      phase: 'category-selection',
      duration: 15,
      state: {
        stage: 'category-selection',
        round_no: roundNo,
        round_total: players.length,
        judge_player_id: judge && judge.id,
        category: null,
        scores,
        used_content_ids: used
      }
    }
  }
  if (game.game_key === 'draw-guess') {
    const artist = playerForRound(snapshot, roundNo)
    const difficulty = ['easy','medium','hard'][(roundNo - 1) % 3]
    return {
      phase: 'word-selection',
      duration: 10,
      state: {
        stage: 'word-selection',
        round_no: roundNo,
        round_total: players.length,
        artist_player_id: artist && artist.id,
        difficulty,
        word_option_ids: [],
        word_ready: false,
        scores,
        used_content_ids: used
      }
    }
  }
  if (game.game_key === 'bluff-master') {
    const storyteller = playerForRound(snapshot, roundNo)
    const fact = pickRandom(BLUFF_FACTS, 1, (item) => !used.includes(item.id))[0] || BLUFF_FACTS[roundNo % BLUFF_FACTS.length]
    used.push(fact.id)
    return {
      phase: 'story',
      duration: Number(game.settings && game.settings.answer_seconds || 45),
      state: {
        stage: 'story',
        round_no: roundNo,
        round_total: players.length,
        storyteller_player_id: storyteller && storyteller.id,
        fact_id: fact.id,
        question: fact.question,
        scores,
        used_content_ids: used
      },
      prepareBluffFactId: fact.id
    }
  }
  if (game.game_key === 'quiz-chaos') {
    const questionNo = roundNo
    const question = pickRandom(QUIZ_QUESTIONS, 1, (item) => !used.includes(item.id))[0] || QUIZ_QUESTIONS[(roundNo - 1) % QUIZ_QUESTIONS.length]
    used.push(question.id)
    return {
      phase: 'question',
      duration: Number(game.settings && game.settings.question_seconds || 15),
      state: {
        stage: 'question',
        round_no: questionNo,
        round_total: Number(game.settings && game.settings.question_count || 10),
        question_id: question.id,
        question: question.question,
        question_type: question.question_type || 'multiple-choice',
        visual_prompt: question.visual_prompt || null,
        options: question.options,
        is_bonus: questionNo % 5 === 0,
        category: question.category,
        scores,
        used_content_ids: used
      },
      prepareQuizSecretId: question.id
    }
  }
  if (game.game_key === 'what-would-you-do') {
    const hero = playerForRound(snapshot, roundNo)
    const adultMode = snapshot.room.settings && snapshot.room.settings.content_mode === '18plus'
    const scenario = pickRandom(WHAT_SCENARIOS, 1, (item) =>
      !used.includes(item.id) && (item.ageMode === 'all' || adultMode)
    )[0] || pickRandom(WHAT_SCENARIOS,1,(item)=>item.ageMode === 'all')[0] || WHAT_SCENARIOS[0]
    used.push(scenario.id)
    return {
      phase: 'hero-choice',
      duration: Number(game.settings && game.settings.choice_seconds || 20),
      state: {
        stage: 'hero-choice',
        round_no: roundNo,
        round_total: players.length,
        hero_player_id: hero && hero.id,
        scenario_id: scenario.id,
        situation: scenario.situation,
        options: scenario.options,
        hero_choice_submitted: false,
        scores,
        used_content_ids: used
      }
    }
  }
  if (game.game_key === 'reaction-battle') {
    const rounds = Number(game.settings && game.settings.rounds || 5)
    // The shared cue schedule is stored in the server-only secret table.
    // Only connected players receive it through the membership-checked RPC.
    return {
      phase: 'signal',
      duration: 9,
      state: {
        stage: 'signal',
        round_no: roundNo,
        round_total: rounds,
        scores,
        used_content_ids: used
      }
    }
  }
  return { phase: 'setup', duration: null, state: old }
}

function calculateRound(snapshot, revealedEntries) {
  const game = snapshot.currentGame
  const state = currentState(snapshot)
  const round = Number(state.round_no || 0)
  const result = {}
  ;(snapshot.players || []).forEach((player) => { result[player.id] = 0 })
  let title = 'Раунд завершён'
  let description = ''
  let answer = ''
  if (game.game_key === 'funny-answers') {
    const vote = revealedEntries.find((entry) => entry.entry_key === 'judge-vote' && entry.round_no === round)
    const cards = state.vote_cards || []
    const selectedToken = (vote && vote.payload.card_token) || state.selected_card_token
    const selected = (selectedToken && cards.find((card) => card.token === selectedToken)) || pickRandom(cards, 1)[0]
    const winningEntry = selected && revealedEntries.find((entry) => entry.card_token === selected.token)
    if (winningEntry) result[winningEntry.player_id] = 2
    title = 'Победил ответ ' + (selected ? String.fromCharCode(65 + cards.indexOf(selected)) : '—')
    description = selected ? '«' + selected.text + '»' + (winningEntry ? ' Автор: ' + ((snapshot.players.find((p) => p.id === winningEntry.player_id) || {}).nickname || 'игрок') : ' Карточка колоды!') : 'Карточек не было.'
  } else if (game.game_key === 'draw-guess') {
    const wordEntry = revealedEntries.find((entry) => entry.round_no === round && entry.entry_key === 'secret-word')
    answer = wordEntry && wordEntry.payload.answer || 'Задание раскрыто'
    const guesses = revealedEntries
      .filter((entry) => entry.round_no === round && entry.entry_key === 'guess' && entry.payload.is_correct)
      .sort((a,b) => Number(a.payload.place || 99) - Number(b.payload.place || 99))
    const placementPoints = [3,2,1]
    guesses.forEach((entry) => { result[entry.player_id] = placementPoints[(Number(entry.payload.place || 1))-1] || 0 })
    if (state.artist_player_id) result[state.artist_player_id] = guesses.length
    title = answer
    description = guesses.length + ' игроков угадали. Художник получает по 1 очку за каждого.'
  } else if (game.game_key === 'bluff-master') {
    const roleEntry = revealedEntries.find((entry) => entry.round_no === round && entry.entry_key === 'private-role')
    const story = revealedEntries.find((entry) => entry.round_no === round && entry.entry_key === 'story')
    const role = roleEntry && roleEntry.payload.role || 'bluff'
    const ballots = revealedEntries.filter((entry) => entry.round_no === round && entry.entry_key === 'ballot')
    let persuaded = 0
    ballots.forEach((entry) => {
      if (entry.payload.choice === role) {
        result[entry.player_id] += 2
        persuaded += 1
      }
    })
    if (state.storyteller_player_id) result[state.storyteller_player_id] = persuaded
    title = role === 'truth' ? 'Это была ПРАВДА' : 'Это был БЛЕФ'
    const revealedFact = state.revealed_fact || {}
    description = (story && story.payload.text ? '«' + story.payload.text + '» ' : '') +
      'Рассказчику поверили ' + persuaded + ' игроков. ' + (revealedFact.truth || '') + ' ' + (revealedFact.explanation || '')
  } else if (game.game_key === 'quiz-chaos') {
    const answers = revealedEntries.filter((entry) => entry.round_no === round && entry.entry_key === 'quiz-answer')
    const question = QUIZ_QUESTIONS.find((item) => item.id === state.question_id)
    if (state.is_tiebreak) {
      const winner = quizTiebreakWinner(answers)
      if (winner) result[winner.player_id] = 1
      title = 'Решающий вопрос'
      description = winner
        ? 'Ничья разрешена! Первым правильный ответ дал ' + ((snapshot.players.find((p) => p.id === winner.player_id) || {}).nickname || 'игрок') + '. +1 очко.'
        : 'Никто не ответил правильно. Ничья сохраняется — понадобится ещё один решающий вопрос.'
    } else {
      const award = state.is_bonus ? 200 : 100
      answers.forEach((entry) => { if (entry.payload.is_correct) result[entry.player_id] = award })
      title = question ? question.options[Number(state.correct_option)] : 'Ответ раскрыт'
      description = (state.revealed_explanation || '') + (state.is_bonus ? ' Бонусный вопрос: двойные очки!' : '')
    }
    if (state.is_tiebreak) {
      answer = title
    } else {
      answer = title
    }
  } else if (game.game_key === 'what-would-you-do') {
    const heroEntry = revealedEntries.find((entry) => entry.round_no === round && entry.entry_key === 'hero-choice')
    const heroChoice = heroEntry && String(heroEntry.payload.choice)
    let correct = 0
    revealedEntries.filter((entry) => entry.round_no === round && entry.entry_key === 'prediction').forEach((entry) => {
      if (String(entry.payload.choice) === heroChoice) {
        result[entry.player_id] = 2
        correct += 1
      }
    })
    if (state.hero_player_id) result[state.hero_player_id] = correct
    title = (state.options || [])[Number(heroChoice)] || 'Выбор раскрыт'
    description = 'Правильных предсказаний: ' + correct + '. Главный герой получает по 1 очку за каждое совпадение.'
    answer = title
  } else if (game.game_key === 'reaction-battle') {
    const reactions = revealedEntries
      .filter((entry) => entry.round_no === round && entry.entry_key === 'reaction-result' && !entry.payload.false_start && Number(entry.payload.reaction_ms) >= 0)
      .sort((a,b) => Number(a.payload.reaction_ms) - Number(b.payload.reaction_ms))
    const awards = [3,2,1]
    let place = 0
    let previousMs = null
    reactions.forEach((entry) => {
      const reactionMs = Number(entry.payload.reaction_ms)
      if (previousMs === null || reactionMs !== previousMs) {
        place += 1
        previousMs = reactionMs
      }
      result[entry.player_id] = awards[place - 1] || 0
    })
    title = 'Испытание завершено'
    let displayPlace = 0
    let displayPreviousMs = null
    description = reactions.map((entry) => {
      const reactionMs = Number(entry.payload.reaction_ms)
      if (displayPreviousMs === null || reactionMs !== displayPreviousMs) {
        displayPlace += 1
        displayPreviousMs = reactionMs
      }
      const player = snapshot.players.find((item) => item.id === entry.player_id)
      return displayPlace + '. ' + (player ? player.nickname : 'Игрок') + ' — ' + reactionMs + ' мс'
    }).join(' · ')
  }
  return { scores: result, title, description, answer }
}

function aggregateScores(state, roundScores) {
  const totals = Object.assign({}, state.scores || {})
  Object.keys(roundScores).forEach((playerId) => {
    totals[playerId] = Number(totals[playerId] || 0) + Number(roundScores[playerId] || 0)
  })
  return totals
}

function categoryLabel(id) {
  return (FUNNY_CATEGORIES.find((item) => item.id === id) || {}).title || 'Случайная тема'
}

async function runHostAction(action, snapshot, session, onRefresh, onToast) {
  const game = snapshot.currentGame
  const state = currentState(snapshot)
  const gameKey = game.game_key
  const notify = onToast || (() => {})
  const refresh = async () => { if (onRefresh) await onRefresh() }

  if (action === 'start-game') {
    await hostStartMatchGame(snapshot.match.id)
    await hostSetGamePhase(game.id, 'setup', null, { stage:'setup', round_no:0, scores:{} })
    await refresh()
    return
  }
  if (action === 'start-quiz-tiebreak') {
    const used = usedContent(state)
    const question = pickRandom(QUIZ_QUESTIONS,1,(item)=>!used.includes(item.id))[0] ||
      QUIZ_QUESTIONS[(Number(state.tiebreak_round_count || 0)) % QUIZ_QUESTIONS.length]
    const nextRound = Number(state.round_no || 0) + 1
    const nextState = Object.assign({},state,{
      stage:'question',
      round_no:nextRound,
      question_id:question.id,
      question:question.question,
      question_type:question.question_type || 'multiple-choice',
      visual_prompt:question.visual_prompt || null,
      options:question.options,
      is_bonus:false,
      is_tiebreak:true,
      tiebreak_round_count:Number(state.tiebreak_round_count || 0) + 1,
      used_content_ids:used.includes(question.id) ? used : used.concat(question.id),
      round_result:null
    })
    await hostPrepareQuizSecret(game.id,nextRound,question.id)
    await hostSetGamePhase(game.id,'question',Number(game.settings && game.settings.question_seconds || 15),nextState)
    await refresh()
    return
  }

  if (action === 'start-round') {
    const data = startRoundData(snapshot)

    if (
      gameKey === 'what-would-you-do' &&
      snapshot.room.settings?.content_mode === '18plus' &&
      Math.random() < 0.2
    ) {
      const previousScenarioId = data.state.scenario_id
      const adultScenario = await hostPickAdultWhatScenario(game.id, usedContent(data.state))
      if (adultScenario && adultScenario.id) {
        data.state = Object.assign({}, data.state, {
          scenario_id: adultScenario.id,
          situation: adultScenario.situation,
          options: adultScenario.options,
          used_content_ids: usedContent(data.state)
            .filter((id) => id !== previousScenarioId)
            .concat(adultScenario.id)
        })
      }
    }

    if (gameKey === 'draw-guess') {
      const preparedWords = await hostPrepareDrawWordOptions(game.id, data.state.round_no, data.state.difficulty)
      data.state.word_option_ids = preparedWords.word_option_ids || []
    }
    if (data.prepareBluffFactId) await hostPrepareBluffFact(game.id, data.state.round_no, data.prepareBluffFactId)
    if (data.prepareQuizSecretId) await hostPrepareQuizSecret(game.id, data.state.round_no, data.prepareQuizSecretId)
    await hostSetGamePhase(game.id, data.phase, data.duration, data.state)
    await refresh()
    return
  }
  if (action === 'start-funny-answers') {
    let prompt = null
    let adultPrompt = false

    if (
      snapshot.room.settings?.content_mode === '18plus' &&
      Math.random() < 0.2
    ) {
      const adult = await hostPickAdultFunnyPrompt(
        game.id,
        Number(state.round_no || 1),
        state.category,
        usedContent(state)
      )
      if (adult && adult.id) {
        prompt = adult
        adultPrompt = true
      }
    }

    if (!prompt) {
      prompt = await hostPickFunnyPrompt(game.id,Number(state.round_no || 1),state.category,usedContent(state))
    }
    if (!prompt || !prompt.id || !prompt.question) throw new Error('Не удалось получить задание для раунда.')

    const nextState = Object.assign({}, state, {
      used_content_ids: [...usedContent(state), prompt.id],
      stage: 'answer-writing',
      prompt_id: prompt.id,
      prompt_is_adult: adultPrompt,
      question: prompt.question,
      category_label: categoryLabel(state.category)
    })
    await hostSetGamePhase(game.id, 'answer-writing', Number(game.settings && game.settings.answer_seconds || 60), nextState)
    await refresh()
    return
  }
  if (action === 'prepare-funny-vote') {
    const nextState = Object.assign({}, state, { stage:'vote', vote_cards_ready:false })
    // Close answer submissions before building the anonymous deck. The phase
    // update locks the same match_games row as player submissions.
    await hostSetGamePhase(game.id, 'vote', Number(game.settings && game.settings.vote_seconds || 20), nextState)
    const prepared = await hostPrepareFunnyCards(
      game.id,
      Number(state.round_no || 1),
      []
    )
    if (prepared.no_answers) {
      const noAnswer = Object.assign({}, nextState, {
        stage:'round-results',
        round_result:{ title:'Раунд без ответов', description:'Никто не отправил ответ. Очки не начисляются.', scores:{} }
      })
      await hostSetGamePhase(game.id, 'round-results', null, noAnswer, 'revealing')
      await refresh()
      return
    }
    await refresh()
    return
  }
  if (action === 'start-drawing') {
    const nextState = Object.assign({}, state, { stage:'drawing-guessing' })
    await hostSetGamePhase(game.id, 'drawing-guessing', Number(game.settings && game.settings.draw_seconds || 60), nextState)
    await refresh()
    return
  }
  if (action === 'start-bluff-vote') {
    await hostRevealBluffStory(game.id, Number(state.round_no || 1))
    const revealedSnapshot = onRefresh ? await onRefresh() : snapshot
    const nextState = Object.assign({}, currentState(revealedSnapshot || snapshot), { stage:'vote' })
    await hostSetGamePhase(game.id, 'vote', Number(game.settings && game.settings.vote_seconds || 20), nextState)
    await refresh()
    return
  }
  if (action === 'start-predictions') {
    const nextState = Object.assign({}, state, { stage:'predictions' })
    await hostSetGamePhase(game.id, 'predictions', Number(game.settings && game.settings.prediction_seconds || 20), nextState)
    await refresh()
    return
  }
  if (action === 'reveal-round') {
    await hostRevealGameRound(game.id, Number(state.round_no || 1))
    await refresh()
    const freshSnapshot = onRefresh ? await onRefresh() : snapshot
    const revealed = (freshSnapshot && freshSnapshot.gameEntries) || snapshot.gameEntries || []
    const roundResult = calculateRound(freshSnapshot || snapshot, revealed)
    const totals = aggregateScores(state, roundResult.scores)
    const revealedState = currentState(freshSnapshot || snapshot)
    const nextState = Object.assign({}, revealedState, {
      stage: gameKey === 'quiz-chaos' ? 'question-reveal' : 'round-results',
      scores: totals,
      round_result: {
        title: roundResult.title,
        description: roundResult.description,
        answer: roundResult.answer,
        scores: roundResult.scores
      },
      selected_card_token: gameKey === 'funny-answers'
        ? (((revealed.find((entry) => entry.round_no === Number(state.round_no || 1) && entry.entry_key === 'judge-vote') || {}).payload || {}).card_token ||
           ((freshSnapshot.currentGame && freshSnapshot.currentGame.public_state) || {}).selected_card_token || null)
        : null
    })
    const phase = gameKey === 'quiz-chaos' ? 'question-reveal' : 'round-results'
    await hostSetGamePhase(game.id, phase, null, nextState, 'revealing')
    await refresh()
    return
  }
  if (action === 'finish-game') {
    const totals = scoresFor(snapshot)
    const results = snapshot.players.map((player) => ({
      player_id: player.id,
      points: Number(totals[player.id] || 0),
      result_data: { game_key: gameKey, rounds_played: Number(state.round_no || 0) }
    }))
    await hostFinishMatchGame(game.id, results)
    await refresh()
    return
  }
  if (action === 'advance-match') {
    await hostAdvanceMatchGame(snapshot.match.id)
    await refresh()
    return
  }
  if (action === 'pause') {
    await hostPauseMatchGame(game.id, true)
    await refresh()
    return
  }
  if (action === 'resume') {
    await hostPauseMatchGame(game.id, false)
    await refresh()
    return
  }
  if (action === 'skip-stage' || action === 'timeout-stage') {
    const allowEarly = action === 'skip-stage'
    if (gameKey === 'funny-answers' && game.phase_key === 'category-selection') {
      const chosen = pickRandom(FUNNY_CATEGORIES, 1)[0]
      await hostSetGamePhase(game.id,'category-selection',null,Object.assign({},state,{category:chosen.id,category_label:chosen.title,category_auto_selected:true}))
      const refreshed = onRefresh ? await onRefresh() : snapshot
      return runHostAction('start-funny-answers',refreshed || snapshot,session,onRefresh,onToast)
    }
    if (gameKey === 'funny-answers' && game.phase_key === 'answer-writing') return runHostAction('prepare-funny-vote', snapshot, session, onRefresh, onToast)
    if (gameKey === 'funny-answers' && game.phase_key === 'vote') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    if (gameKey === 'draw-guess' && game.phase_key === 'word-selection') {
      await hostAutoSelectArtistWord(game.id,Number(state.round_no || 1),allowEarly)
      const refreshed = onRefresh ? await onRefresh() : snapshot
      return runHostAction('start-drawing',refreshed || snapshot,session,onRefresh,onToast)
    }
    if (gameKey === 'draw-guess' && game.phase_key === 'drawing-guessing') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    if (gameKey === 'bluff-master' && game.phase_key === 'story') {
      if (state.story_submitted) return runHostAction('start-bluff-vote',snapshot,session,onRefresh,onToast)
      const skippedState = Object.assign({}, state, {
        stage: 'round-results',
        round_result: {
          title: 'Раунд пропущен',
          description: 'Рассказчик не успел отправить историю. В этом раунде очки не начисляются.',
          scores: {}
        }
      })
      await hostSetGamePhase(game.id, 'round-results', null, skippedState, 'revealing')
      await refresh()
      return
    }
    if (gameKey === 'bluff-master' && game.phase_key === 'vote') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    if (gameKey === 'quiz-chaos' && game.phase_key === 'question') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    if (gameKey === 'what-would-you-do' && game.phase_key === 'hero-choice') {
      if (!state.hero_choice_submitted) {
        await hostAutoSelectHeroChoice(game.id,Number(state.round_no || 1),allowEarly)
        const refreshed = onRefresh ? await onRefresh() : snapshot
        return runHostAction('start-predictions',refreshed || snapshot,session,onRefresh,onToast)
      }
      return runHostAction('start-predictions',snapshot,session,onRefresh,onToast)
    }
    if (gameKey === 'what-would-you-do' && game.phase_key === 'predictions') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    if (gameKey === 'reaction-battle' && game.phase_key === 'signal') return runHostAction('reveal-round', snapshot, session, onRefresh, onToast)
    return notify('Для этого этапа нет отдельного действия пропуска.', 'error')
  }
}

async function submitChoice(button, context) {
  const entryKey = button.getAttribute('data-entry-choice')
  const field = button.getAttribute('data-choice-field') || 'choice'
  const value = button.getAttribute('data-choice-value')
  const round = currentRound(context.snapshot)
  await submitGameEntry(context.snapshot.currentGame.id, round, entryKey, { [field]: value })
  if (context.onToast) context.onToast('Выбор сохранён.', 'success')
  if (context.onRefresh) await context.onRefresh()
}

function bindCanvas(root, context) {
  const canvas = root.querySelector('.artist-drawing-canvas')
  if (!canvas) return
  const round = currentRound(context.snapshot)
  const gameId = context.snapshot.currentGame.id
  const draftKey = 'kg-drawing-draft:' + gameId + ':' + round
  const saved = entryFor(context.snapshot, round, context.session.playerId, 'drawing')
  let strokes = saved && Array.isArray(saved.payload.strokes) ? saved.payload.strokes.slice() : []
  let activeStroke = null
  let color = '#292B2A'
  let size = 7
  let saveQueue = Promise.resolve()

  try {
    const draft = JSON.parse(sessionStorage.getItem(draftKey) || 'null')
    if (draft && Array.isArray(draft.strokes)) strokes = draft.strokes
  } catch (error) {
    // Ignore a malformed local draft and use the server-saved drawing.
  }

  const storeDraft = () => {
    const draftStrokes = strokes.slice()
    if (activeStroke) draftStrokes.push(activeStroke)
    try {
      sessionStorage.setItem(draftKey, JSON.stringify({ strokes:draftStrokes }))
    } catch (error) {
      // The server still stores every completed stroke if storage is unavailable.
    }
  }
  const maxStrokes = 60
  const maxPoints = 64
  const ctx = canvas.getContext('2d')

  const paintStroke = (stroke) => {
    const points = stroke.points || []
    if (!points.length) return
    ctx.beginPath()
    ctx.strokeStyle = stroke.color
    ctx.lineWidth = stroke.width
    ctx.lineCap = 'round'
    ctx.lineJoin = 'round'
    points.forEach((point,index) => {
      const x = point.x * canvas.width
      const y = point.y * canvas.height
      if (!index) ctx.moveTo(x,y)
      else ctx.lineTo(x,y)
    })
    if (points.length === 1) {
      ctx.lineTo(points[0].x * canvas.width + 0.1, points[0].y * canvas.height + 0.1)
    }
    ctx.stroke()
  }

  const paint = () => {
    ctx.clearRect(0,0,canvas.width,canvas.height)
    ctx.fillStyle = '#fffdf5'
    ctx.fillRect(0,0,canvas.width,canvas.height)
    strokes.forEach(paintStroke)
    if (activeStroke) paintStroke(activeStroke)
  }

  const position = (event) => {
    const rect = canvas.getBoundingClientRect()
    return {
      x: Number(Math.max(0,Math.min(1,(event.clientX - rect.left) / rect.width)).toFixed(4)),
      y: Number(Math.max(0,Math.min(1,(event.clientY - rect.top) / rect.height)).toFixed(4))
    }
  }

  const addPoint = (point) => {
    if (!activeStroke) return
    const points = activeStroke.points
    const last = points[points.length - 1]
    const dx = (point.x - last.x) * canvas.width
    const dy = (point.y - last.y) * canvas.height
    if ((dx * dx) + (dy * dy) < 9) return
    if (points.length >= maxPoints) {
      activeStroke.points = points.filter((_,index) => index % 2 === 0)
    }
    activeStroke.points.push(point)
  }

  const persist = () => {
    const payloadStrokes = strokes.map((stroke) => ({
      color:stroke.color,
      width:stroke.width,
      points:stroke.points.map((point) => ({x:point.x,y:point.y}))
    }))
    const draftValue = JSON.stringify({ strokes:payloadStrokes })
    try {
      sessionStorage.setItem(draftKey,draftValue)
    } catch (error) {}
    saveQueue = saveQueue.catch(() => {}).then(async () => {
      await submitGameEntry(gameId,round,'drawing',{strokes:payloadStrokes})
      // Do not re-render the artist after every stroke. Realtime updates the
      // HOST screen; the local canvas remains stable while the artist draws.
      if (sessionStorage.getItem(draftKey) === draftValue) {
        sessionStorage.removeItem(draftKey)
      }
    }).catch((error) => {
      if (context.onToast) context.onToast(error.message || 'Не удалось сохранить рисунок.','error')
    })
    return saveQueue
  }

  const finishStroke = () => {
    if (!activeStroke) return
    strokes.push(activeStroke)
    activeStroke = null
    if (strokes.length > maxStrokes) strokes.shift()
    paint()
    void persist()
  }

  paint()
  canvas.addEventListener('pointerdown',(event) => {
    event.preventDefault()
    if (activeStroke) return
    if (strokes.length >= maxStrokes) {
      if (context.onToast) context.onToast('На холсте уже 60 штрихов. Отмени один старый штрих, чтобы продолжить.','error')
      return
    }
    canvas.setPointerCapture(event.pointerId)
    activeStroke = { color, width:size, points:[position(event)] }
    storeDraft()
    paint()
  })
  canvas.addEventListener('pointermove',(event) => {
    if (!activeStroke) return
    addPoint(position(event))
    storeDraft()
    paint()
  })
  canvas.addEventListener('pointerup',finishStroke)
  canvas.addEventListener('pointercancel',finishStroke)

  root.querySelectorAll('[data-draw-color]').forEach((button) => {
    button.addEventListener('click',() => {
      color = button.getAttribute('data-draw-color')
      root.querySelectorAll('[data-draw-color]').forEach((node) => node.classList.toggle('is-active',node===button))
      root.querySelectorAll('[data-draw-eraser]').forEach((node) => node.classList.remove('is-active'))
    })
  })
  root.querySelectorAll('[data-draw-eraser]').forEach((button) => {
    button.addEventListener('click',() => {
      color = '#fffdf5'
      size = 24
      button.classList.add('is-active')
      root.querySelectorAll('[data-draw-color]').forEach((node) => node.classList.remove('is-active'))
      root.querySelectorAll('[data-draw-size]').forEach((node) => node.classList.remove('is-active'))
    })
  })
  root.querySelectorAll('[data-draw-size]').forEach((button) => {
    button.addEventListener('click',() => {
      size = Number(button.getAttribute('data-draw-size'))
      root.querySelectorAll('[data-draw-size]').forEach((node) => node.classList.toggle('is-active',node===button))
    })
  })
  root.querySelectorAll('[data-draw-action]').forEach((button) => {
    button.addEventListener('click',() => {
      if (button.getAttribute('data-draw-action') === 'undo') strokes.pop()
      else strokes = []
      storeDraft()
      paint()
      void persist()
    })
  })
}
function restoreDrafts(root, context) {
  const gameId = context.snapshot.currentGame.id
  const round = currentRound(context.snapshot)
  root.querySelectorAll('[data-draft-key]').forEach((field) => {
    const key = 'kg-draft:' + gameId + ':' + round + ':' + field.getAttribute('data-draft-key')
    const saved = sessionStorage.getItem(key)
    if (saved && !field.value) field.value = saved
    field.addEventListener('input',() => sessionStorage.setItem(key,field.value))
    field.closest('form')?.addEventListener('submit',() => sessionStorage.removeItem(key),{once:true})
  })
}

async function bindReaction(root, context) {
  const button = root.querySelector('[data-reaction-press]')
  if (!button) return
  const gameId = context.snapshot.currentGame.id
  const round = currentRound(context.snapshot)
  const scheduleKey = 'kg-reaction-schedule:' + gameId + ':' + round
  let schedule = reactionSchedules.get(scheduleKey) || null
  if (!schedule) {
    try {
      schedule = JSON.parse(sessionStorage.getItem(scheduleKey) || 'null')
    } catch (error) {
      schedule = null
    }
  }

  if (!schedule || !Number.isFinite(Number(schedule.signalAt))) {
    button.disabled = true
    button.textContent = 'СИГНАЛ СИНХРОНИЗИРУЕТСЯ'
    try {
      const requestStarted = Date.now()
      const shared = await getReactionSchedule(gameId,round)
      const requestFinished = Date.now()
      const serverNow = Date.parse(shared.server_now)
      const clockOffset = Number.isFinite(serverNow)
        ? serverNow - ((requestStarted + requestFinished) / 2)
        : 0
      schedule = {
        signalAt: Date.parse(shared.signal_at) - clockOffset,
        falseCueAt: shared.false_cue_at == null ? null : Date.parse(shared.false_cue_at) - clockOffset
      }
      if (!Number.isFinite(schedule.signalAt)) throw new Error('Сервер не передал время сигнала.')
      reactionSchedules.set(scheduleKey,schedule)
      try {
        sessionStorage.setItem(scheduleKey,JSON.stringify(schedule))
      } catch (error) {
        // The in-memory schedule remains stable until the round ends.
      }
    } catch (error) {
      if (context.onToast) context.onToast(error.message || 'Не удалось синхронизировать сигнал.','error')
      return
    }
  }

  reactionSchedules.set(scheduleKey,schedule)
  const signalAt = Number(schedule.signalAt)
  const falseCueAt = schedule.falseCueAt == null ? null : Number(schedule.falseCueAt)
  let signalPerformanceAt = null
  button.disabled = false
  button.textContent = 'НЕ НАЖИМАЙ РАНЬШЕ ВРЕМЕНИ'

  const persistSchedule = () => {
    reactionSchedules.set(scheduleKey,schedule)
    try {
      sessionStorage.setItem(scheduleKey,JSON.stringify(schedule))
    } catch (error) {
      // The in-memory schedule remains stable until the round ends.
    }
  }
  const showFalseCue = () => {
    if (signalPerformanceAt !== null || button.disabled) return
    button.classList.add('is-false-cue')
    button.textContent = 'ЛОЖНЫЙ СИГНАЛ'
  }
  const activate = () => {
    // Record when the green signal actually becomes visible on this device.
    // Preserve that moment across Realtime re-renders and page restoration.
    if (!Number.isFinite(Number(schedule.activatedAt))) {
      schedule.activatedAt = Date.now()
      persistSchedule()
    }
    signalPerformanceAt = Number(schedule.activatedAt) - performance.timeOrigin
    button.classList.remove('is-false-cue')
    button.classList.add('is-armed')
    button.textContent = 'ЖМИ!'
  }

  if (Number.isFinite(Number(schedule.activatedAt))) {
    activate()
  } else {
    if (falseCueAt !== null && falseCueAt < signalAt) {
      const cueDelay = Math.max(0,falseCueAt - Date.now())
      if (cueDelay === 0) showFalseCue()
      else window.setTimeout(showFalseCue,cueDelay)
    }
    const delay = Math.max(0,signalAt - Date.now())
    if (delay === 0) activate()
    else window.setTimeout(activate,delay)
  }

  button.addEventListener('click',async (event) => {
    if (button.disabled) return
    button.disabled = true
    // event.timeStamp reflects when the tap happened, not when a delayed
    // event handler finally runs after a busy browser main thread.
    const tapAt = Number.isFinite(Number(event.timeStamp))
      ? Number(event.timeStamp)
      : performance.now()
    const falseStart = signalPerformanceAt === null || tapAt < signalPerformanceAt
    const reaction = {
      false_start:falseStart,
      reaction_ms:falseStart ? null : Math.max(1,Math.round(tapAt-signalPerformanceAt))
    }
    try {
      await submitGameEntry(gameId,round,'reaction-result',reaction)
      if (context.onToast) context.onToast(falseStart ? 'Фальстарт! Тик всё видел.' : 'Время реакции сохранено.','success')
      if (context.onRefresh) await context.onRefresh()
    } catch (error) {
      button.disabled = false
      if (context.onToast) context.onToast(error.message || 'Не удалось сохранить результат.','error')
    }
  })
}
export function bindGameRuntime(root, context) {
  if (!root || !context.snapshot.currentGame) return
  restoreDrafts(root, context)
  root.querySelectorAll('[data-game-action]').forEach((button) => {
    button.addEventListener('click',async () => {
      const action = button.getAttribute('data-game-action')
      button.disabled = true
      try {
        if (action === 'draw-bluff-role') {
          // The server assigns the role privately; the browser never chooses it.
          await submitGameEntry(context.snapshot.currentGame.id,currentRound(context.snapshot),'private-role',{})
          if (context.onRefresh) await context.onRefresh()
          return
        }
        await runHostAction(action,context.snapshot,context.session,context.onRefresh,context.onToast)
      } catch (error) {
        if (context.onToast) context.onToast(error.message || 'Не удалось выполнить действие.','error')
        button.disabled = false
      }
    })
  })
  root.querySelectorAll('[data-entry-choice]').forEach((button) => {
    button.addEventListener('click',async () => {
      button.disabled = true
      try {
        await submitChoice(button,context)
      } catch (error) {
        button.disabled = false
        if (context.onToast) context.onToast(error.message || 'Не удалось отправить выбор.','error')
      }
    })
  })
  root.querySelectorAll('[data-game-form]').forEach((form) => {
    form.addEventListener('submit',async (event) => {
      event.preventDefault()
      const key = form.getAttribute('data-game-form')
      const field = form.querySelector('[name="text"]')
      const text = String(field && field.value || '').trim()
      if (!text) {
        if (context.onToast) context.onToast('Сначала введи ответ.','error')
        return
      }
      const button = form.querySelector('button[type="submit"]')
      if (button) button.disabled = true
      try {
        const result = await submitGameEntry(context.snapshot.currentGame.id,currentRound(context.snapshot),key,{text})
        if (context.onToast) {
          if (key === 'guess') context.onToast(result.is_correct ? 'Верно! Место: ' + result.place : 'Попытка отправлена. Попробуй ещё!','success')
          else context.onToast('Ответ отправлен. Его можно редактировать до конца времени.','success')
        }
        if (context.onRefresh) await context.onRefresh()
      } catch (error) {
        if (button) button.disabled = false
        if (context.onToast) context.onToast(error.message || 'Не удалось отправить ответ.','error')
      }
    })
  })
  root.querySelectorAll('[data-word-id]').forEach((button) => {
    button.addEventListener('click',async () => {
      const wordId = button.getAttribute('data-word-id')
      if (!wordId) return
      button.disabled = true
      try {
        await submitGameEntry(context.snapshot.currentGame.id,currentRound(context.snapshot),'secret-word',{
          word_id:wordId
        })
        if (context.onToast) context.onToast('Секретное слово выбрано. Жди начала рисования.','success')
        if (context.onRefresh) await context.onRefresh()
      } catch (error) {
        button.disabled = false
        if (context.onToast) context.onToast(error.message || 'Не удалось выбрать слово.','error')
      }
    })
  })
  bindCanvas(root,context)
  bindReaction(root,context)

  const activeGame = context.snapshot.currentGame
  const isDrawHintHost = context.session.role === 'host' &&
    activeGame.game_key === 'draw-guess' &&
    activeGame.phase_key === 'drawing-guessing' &&
    context.snapshot.room.settings?.game_options?.draw_hints
  if (isDrawHintHost) {
    const phase = activeGame
    const hintKey = phase.id + ':' + String(phase.phase_started_at || '')
    const hintPrefix = phase.id + ':'
    const hintShown = Boolean(currentState(context.snapshot).hint_shown)

    for (const [key,timer] of drawHintTimers.entries()) {
      if (key.startsWith(hintPrefix) && (key !== hintKey || hintShown)) {
        window.clearTimeout(timer)
        drawHintTimers.delete(key)
      }
    }

    if (!hintShown && !drawHintTimers.has(hintKey)) {
      const halfAt = new Date(phase.phase_started_at).getTime() + Number(phase.phase_duration_seconds || 0) * 500
      const delay = Math.max(0, halfAt - Date.now())
      const timer = window.setTimeout(async () => {
        try {
          // Keep the timer registered while refreshing the room. Rendering the
          // HOST screen during this check must not schedule a second hint.
          const fresh = context.onRefresh ? await context.onRefresh() : context.snapshot
          const freshGame = fresh && fresh.currentGame
          const freshState = freshGame && freshGame.public_state || {}
          if (
            !freshGame ||
            freshGame.id !== phase.id ||
            freshGame.phase_key !== 'drawing-guessing' ||
            freshGame.phase_paused_at ||
            freshState.hint_shown
          ) {
            drawHintTimers.delete(hintKey)
            return
          }

          await hostShowDrawHint(phase.id, Number(freshState.round_no || currentRound(context.snapshot)))
          drawHintTimers.delete(hintKey)
          if (context.onRefresh) await context.onRefresh()
        } catch (error) {
          drawHintTimers.delete(hintKey)
          if (context.onToast) context.onToast(error.message || 'Не удалось показать подсказку.', 'error')
        }
      }, delay)
      drawHintTimers.set(hintKey,timer)
    }
  } else if (context.session.role === 'host' && activeGame.game_key === 'draw-guess') {
    const hintPrefix = activeGame.id + ':'
    for (const [key,timer] of drawHintTimers.entries()) {
      if (key.startsWith(hintPrefix)) {
        window.clearTimeout(timer)
        drawHintTimers.delete(key)
      }
    }
  }
}

export async function runHostGameAction(action,snapshot,session,onRefresh,onToast) {
  return runHostAction(action,snapshot,session,onRefresh,onToast)
}
