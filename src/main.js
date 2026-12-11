import './styles.css'

const games = [
  { n: '01', title: 'Смешные ответы', type: 'КОМЕДИЯ', desc: 'Придумай самый неожиданный ответ. Удиви остальных.', color: 'violet', icon: '✳' },
  { n: '02', title: 'Нарисуй и угадай', type: 'ТВОРЧЕСТВО', desc: 'Рисуй на телефоне — пусть остальные попробуют понять.', color: 'cyan', icon: '✎' },
  { n: '03', title: 'Блеф-мастер', type: 'ПСИХОЛОГИЯ', desc: 'Найди того, кто врёт. Или обмани всех сам.', color: 'pink', icon: '◈' },
  { n: '04', title: 'Квиз-хаос', type: 'ВИКТОРИНА', desc: 'Знания, скорость и неожиданные повороты.', color: 'orange', icon: '？' },
  { n: '05', title: 'Что бы ты сделал?', type: 'ВЫБОР', desc: 'Узнай, насколько хорошо ты знаешь друзей.', color: 'blue', icon: '⇄' },
  { n: '06', title: 'Битва реакции', type: 'АРКАДА', desc: 'Не моргай. Не торопись. Жми первым.', color: 'gold', icon: 'ϟ' }
]

const app = document.querySelector('#app')
app.innerHTML = `
  <div class="noise"></div>
  <header class="topbar">
    <a class="brand" href="#" aria-label="KOPAY GAMES">
      <span class="brand-mark">K</span>
      <span>KOPAY <i>GAMES</i></span>
    </a>
    <div class="top-meta"><span class="live-dot"></span> PARTY PLATFORM <span class="version">V0.1</span></div>
  </header>
  <main>
    <section class="hero">
      <div class="eyebrow"><span></span> YOUR GAME NIGHT STARTS HERE</div>
      <h1>ИГРАЙ<br/><span>ВМЕСТЕ.</span></h1>
      <p class="hero-copy">Одна комната. До четырёх игроков. Шесть способов<br class="desktop"/> проверить вашу дружбу.</p>
      <div class="hero-actions">
        <button class="primary" id="create-room">Создать комнату <span>↗</span></button>
        <button class="secondary" id="join-room">Войти по коду</button>
      </div>
      <div class="hero-foot"><span>01 — 04 PLAYERS</span><span>6 ORIGINAL GAMES</span><span>100% CHAOS</span></div>
      <div class="orb orb-one"></div><div class="orb orb-two"></div>
    </section>
    <section class="games-section">
      <div class="section-head"><div><div class="eyebrow">THE PLAYGROUND</div><h2>ВЫБИРАЙ СВОЙ <span>ХАОС.</span></h2></div><div class="section-count">01—06 <span>/ GAMES</span></div></div>
      <div class="game-grid">
        ${games.map(g => `<article class="game-card ${g.color}"><div class="card-top"><span>${g.n} / ${g.type}</span><span class="game-icon">${g.icon}</span></div><h3>${g.title}</h3><p>${g.desc}</p><div class="card-bottom"><span>COMING TO THE PARTY</span><span>↗</span></div></article>`).join('')}
      </div>
    </section>
    <footer><span class="brand-mini">KOPAY <i>GAMES</i></span><span>MADE FOR GAME NIGHTS.</span><span>© 2026 KOPAY STUDIO</span></footer>
  </main>
  <div class="modal hidden" id="modal" role="dialog" aria-modal="true" aria-labelledby="modal-title">
    <div class="modal-box"><button class="close" id="close-modal" aria-label="Закрыть">×</button><div class="eyebrow">LET'S PLAY</div><h2 id="modal-title">СОЗДАТЬ КОМНАТУ</h2><p id="modal-copy">Сетевая система комнат подключается на следующем этапе разработки.</p><button class="primary" id="modal-ok">Понятно</button></div>
  </div>
`

const modal = document.querySelector('#modal')
const openModal = (title, copy) => {
  document.querySelector('#modal-title').textContent = title
  document.querySelector('#modal-copy').textContent = copy
  modal.classList.remove('hidden')
}
document.querySelector('#create-room').addEventListener('click', () =>
  openModal('СКОРО УВИДИМСЯ.', 'Создание комнат и подключение игроков появятся после настройки Supabase. Сейчас мы собрали основу платформы.')
)
document.querySelector('#join-room').addEventListener('click', () =>
  openModal('ВХОД ПО КОДУ', 'Подключение по шестизначному коду появится вместе с сетевым лобби.')
)
document.querySelector('#close-modal').addEventListener('click', () => modal.classList.add('hidden'))
document.querySelector('#modal-ok').addEventListener('click', () => modal.classList.add('hidden'))
modal.addEventListener('click', e => { if (e.target === modal) modal.classList.add('hidden') })
