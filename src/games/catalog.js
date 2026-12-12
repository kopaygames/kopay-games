export const GAME_CATALOG = [
  {
    key: 'funny-answers',
    title: 'Смешные ответы',
    subtitle: 'THE TABLETOP COMEDY CLUB',
    theme: 'theme-funny',
    style: 'Vintage Board Game',
    palette: ['#174C4A', '#F3E5C5', '#E5AB28', '#D95732'],
    mascot: { name: 'Гриф', species: 'карандаш', voice: 'Высокий мультяшный, озорной и ехидный', line: 'Гриф одобряет!' },
    description: 'Придумай самый неожиданный ответ.',
    icon: '✳'
  },
  {
    key: 'draw-guess',
    title: 'Нарисуй и угадай',
    subtitle: 'CREATIVE SKETCHBOOK',
    theme: 'theme-draw',
    style: 'Creative Sketchbook / Art Studio',
    palette: ['#F5EEDC', '#292B2A', '#3159C9', '#EE735D', '#F2C94C', '#71A77D'],
    mascot: { name: 'Гриф', species: 'карандаш', voice: 'Высокий мультяшный, озорной и ехидный', line: 'Карандаш мне в грифель!' },
    description: 'Рисуй на телефоне — пусть остальные поймут.',
    icon: '✎'
  },
  {
    key: 'bluff-master',
    title: 'Блеф-мастер',
    subtitle: 'THE ART OF DECEPTION',
    theme: 'theme-bluff',
    style: 'Noir Detective Club',
    palette: ['#241B25', '#6D2638', '#D4B989', '#A77B46'],
    mascot: { name: 'Финт', species: 'лис-детектив', voice: 'Средне-низкий бархатный, спокойный с театральными паузами', line: 'Ну-ну. Посмотрим, кто умеет врать.' },
    description: 'Найди того, кто врёт. Или обмани всех.',
    icon: '◈'
  },
  {
    key: 'quiz-chaos',
    title: 'Квиз-хаос',
    subtitle: 'THE BIG QUIZ SHOW',
    theme: 'theme-quiz',
    style: 'Retro TV Show',
    palette: ['#2448A7', '#F2C94C', '#D64A36', '#F5EEDC', '#252B37'],
    mascot: { name: 'Бип', species: 'телевизор', voice: 'Звонкий энергичный голос телеведущего', line: 'БИП-БИП! Внимание, вопрос!' },
    description: 'Знания, скорость и неожиданные повороты.',
    icon: '？'
  },
  {
    key: 'what-would-you-do',
    title: 'Что бы ты сделал?',
    subtitle: 'WHAT WOULD YOU DO?',
    theme: 'theme-what',
    style: 'Paper Theatre / Storybook',
    palette: ['#E6EBDD', '#A7B9D2', '#D69A78', '#E9DABF', '#37483F'],
    mascot: { name: 'Вари', species: 'хамелеон', voice: 'Мягкий молодой, любопытный и дружелюбный', line: 'Хм-м… А вот это интересно!' },
    description: 'Узнай, насколько хорошо ты знаешь друзей.',
    icon: '⇄'
  },
  {
    key: 'reaction-battle',
    title: 'Битва реакции',
    subtitle: 'REACTION BATTLE',
    theme: 'theme-reaction',
    style: 'Analog Arcade Racing',
    palette: ['#292B2A', '#F5EEDC', '#D94A37', '#3159C9', '#B4C83B'],
    mascot: { name: 'Тик', species: 'секундомер', voice: 'Звонкий быстрый голос спортивного комментатора', line: 'Миллисекунды решают всё!' },
    description: 'Не моргай. Не торопись. Жми первым.',
    icon: 'ϟ'
  }
]

export const GAME_POINTS = { 1: 10, 2: 7, 3: 5, 4: 3 }

export function getGameDefinition(key) {
  return GAME_CATALOG.find((game) => game.key === key) || GAME_CATALOG[0]
}
