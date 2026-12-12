export const FUNNY_CATEGORIES = [
  { id: 'absurd', title: 'Абсурд', icon: '🤪' },
  { id: 'adult-life', title: 'Взрослая жизнь', icon: '💸' },
  { id: 'work-study', title: 'Работа и учёба', icon: '💼' },
  { id: 'relationships', title: 'Отношения и свидания', icon: '❤️' },
  { id: 'friends-party', title: 'Друзья и тусовки', icon: '🎉' },
  { id: 'internet', title: 'Интернет и мемы', icon: '📱' },
  { id: 'embarrassing', title: 'Позорные ситуации', icon: '😳' },
  { id: 'fantasy', title: 'Фантазия и безумие', icon: '👽' }
]


export const DRAW_WORD_META = [
  { id:'DW-001', category:'animals', difficulty:'easy' },
  { id:'DW-002', category:'food', difficulty:'easy' },
  { id:'DW-003', category:'transport', difficulty:'easy' },
  { id:'DW-004', category:'animals', difficulty:'easy' },
  { id:'DW-005', category:'food', difficulty:'easy' },
  { id:'DW-006', category:'fantasy', difficulty:'medium' },
  { id:'DW-007', category:'transport', difficulty:'medium' },
  { id:'DW-008', category:'transport', difficulty:'medium' },
  { id:'DW-009', category:'professions', difficulty:'medium' },
  { id:'DW-010', category:'places', difficulty:'medium' },
  { id:'DW-011', category:'fantasy', difficulty:'hard' },
  { id:'DW-012', category:'fantasy', difficulty:'hard' },
  { id:'DW-013', category:'fantasy', difficulty:'hard' },
  { id:'DW-014', category:'objects', difficulty:'medium' },
  { id:'DW-015', category:'objects', difficulty:'easy' },
  { id:'DW-016', category:'professions', difficulty:'medium' },
  { id:'DW-017', category:'transport', difficulty:'medium' },
  { id:'DW-018', category:'concepts', difficulty:'hard' },
  { id:'DW-019', category:'animals', difficulty:'easy' },
  { id:'DW-020', category:'professions', difficulty:'easy' },
  { id:'DW-021', category:'objects', difficulty:'easy' },
  { id:'DW-022', category:'concepts', difficulty:'hard' },
  { id:'DW-023', category:'objects', difficulty:'medium' },
  { id:'DW-024', category:'concepts', difficulty:'hard' },
  { id:'DW-025', category:'animals', difficulty:'easy' },
  { id:'DW-026', category:'food', difficulty:'easy' },
  { id:'DW-027', category:'objects', difficulty:'medium' },
  { id:'DW-028', category:'concepts', difficulty:'hard' },
  { id:'DW-029', category:'food', difficulty:'medium' },
  { id:'DW-030', category:'professions', difficulty:'medium' }
]

export const BLUFF_FACTS = [
  { id:'BF-001', category:'nature', difficulty:'easy', question:'Почему у осьминога три сердца?' },
  { id:'BF-002', category:'space', difficulty:'medium', question:'Почему на Венере день длиннее года?' },
  { id:'BF-003', category:'animals', difficulty:'medium', question:'Почему помёт вомбата имеет форму кубиков?' },
  { id:'BF-004', category:'animals', difficulty:'easy', question:'Откуда фламинго получают розовый цвет?' },
  { id:'BF-005', category:'animals', difficulty:'medium', question:'Как вороны узнают людей, которые однажды их потревожили?' },
  { id:'BF-006', category:'plants', difficulty:'easy', question:'Почему банан с точки зрения ботаники считается ягодой?' },
  { id:'BF-007', category:'animals', difficulty:'medium', question:'Почему выдры иногда держатся за лапы во сне?' },
  { id:'BF-008', category:'space', difficulty:'hard', question:'Почему следы астронавтов на Луне могут сохраняться очень долго?' },
  { id:'BF-009', category:'nature', difficulty:'medium', question:'Почему молния иногда кажется зигзагообразной?' },
  { id:'BF-010', category:'animals', difficulty:'hard', question:'Как акулы находят электрические сигналы других животных?' },
  { id:'BF-011', category:'space', difficulty:'medium', question:'Почему на Марсе закаты могут быть голубоватыми около Солнца?' },
  { id:'BF-012', category:'human-body', difficulty:'easy', question:'Почему пальцы сморщиваются после долгого пребывания в воде?' }
]

export const QUIZ_QUESTIONS = [
  { id:'QZ-001', category:'space', difficulty:'easy', question:'Какая планета Солнечной системы самая горячая?', options:['Меркурий','Венера','Марс','Юпитер'] },
  { id:'QZ-002', category:'nature', difficulty:'easy', question:'Какое животное имеет три сердца?', options:['Акула','Осьминог','Дельфин','Краб'] },
  { id:'QZ-003', category:'science', difficulty:'easy', question:'Какой химический символ у золота?', options:['Ag','Gd','Au','Go'] },
  { id:'QZ-004', category:'geography', difficulty:'easy', question:'Какой океан самый большой?', options:['Атлантический','Индийский','Северный Ледовитый','Тихий'] },
  { id:'QZ-005', category:'biology', difficulty:'medium', question:'Как называется процесс, с помощью которого растения используют свет для создания органических веществ?', options:['Фотосинтез','Испарение','Ферментация','Осмос'] },
  { id:'QZ-006', category:'geography', difficulty:'easy', question:'Какая страна на карте напоминает сапог?', options:['Греция','Италия','Португалия','Хорватия'] },
  { id:'QZ-007', category:'music', difficulty:'medium', question:'Какой инструмент сочетает клавиши, молоточки и струны?', options:['Флейта','Барабан','Фортепиано','Труба'] },
  { id:'QZ-008', category:'space', difficulty:'medium', question:'Какая планета вращается почти «лёжа на боку»?', options:['Сатурн','Уран','Марс','Нептун'] },
  { id:'QZ-009', category:'games', difficulty:'easy', question:'Сколько клеток на стандартной шахматной доске?', options:['56','60','64','72'] },
  { id:'QZ-010', category:'history', difficulty:'medium', question:'Какой город был столицей Византийской империи?', options:['Афины','Рим','Константинополь','Александрия'] },
  { id:'QZ-011', category:'science', difficulty:'medium', question:'Какой металл является жидким при обычной комнатной температуре?', options:['Олово','Ртуть','Алюминий','Медь'] },
  { id:'QZ-012', category:'literature', difficulty:'easy', question:'Кто написал роман «Мастер и Маргарита»?', options:['Фёдор Достоевский','Михаил Булгаков','Антон Чехов','Иван Тургенев'] },
  { id:'QZ-013', category:'nature', difficulty:'medium', question:'Как называется наука о грибах?', options:['Микология','Орнитология','Этология','Геология'] },
  { id:'QZ-014', category:'science', difficulty:'easy', question:'Сколько градусов в прямом угле?', options:['45','90','120','180'] },
  { id:'QZ-015', category:'geography', difficulty:'medium', question:'Какое озеро считается самым глубоким в мире?', options:['Виктория','Байкал','Танганьика','Ладожское'] },
  { id:'QZ-016', category:'biology', difficulty:'medium', question:'Как называется самая большая кость человеческого тела?', options:['Большеберцовая','Плечевая','Бедренная','Тазовая'] },
  { id:'QZ-017', category:'space', difficulty:'easy', question:'Как называется галактика, в которой находится Солнечная система?', options:['Андромеда','Млечный Путь','Треугольник','Сомбреро'] },
  { id:'QZ-018', category:'art', difficulty:'medium', question:'Какой художник написал картину «Звёздная ночь»?', options:['Клод Моне','Винсент ван Гог','Сальвадор Дали','Пабло Пикассо'] },
  { id:'QZ-019', category:'science', difficulty:'hard', question:'Как называется единица измерения электрического сопротивления?', options:['Ватт','Ампер','Ом','Вольт'] },
  { id:'QZ-020', category:'nature', difficulty:'hard', question:'Какой газ составляет наибольшую долю атмосферы Земли?', options:['Кислород','Углекислый газ','Азот','Аргон'] },
  { id:'QZ-021', category:'science', difficulty:'medium', question_type:'true-false', question:'Температура молнии может быть выше температуры поверхности Солнца?', options:['Правда','Ложь'] },
  { id:'QZ-022', category:'biology', difficulty:'easy', question_type:'true-false', question:'Скелет акулы состоит из обычных костей?', options:['Правда','Ложь'] },
  { id:'QZ-023', category:'space', difficulty:'medium', question_type:'true-false', question:'Венера вращается вокруг своей оси в направлении, противоположном большинству планет?', options:['Правда','Ложь'] },
  { id:'QZ-024', category:'nature', difficulty:'easy', question_type:'visual', visual_prompt:'🐝  +  🌼  +  🌼', question:'Расшифруй визуальную загадку: что здесь происходит?', options:['Пчела собирает нектар','Пчела строит улей','Начинается дождь','Цветы закрываются на ночь'] },
  { id:'QZ-025', category:'science', difficulty:'easy', question_type:'visual', visual_prompt:'💧  +  🧊  +  ☀️', question:'Какой процесс зашифрован?', options:['Испарение','Замерзание','Таяние льда','Конденсация'] },
  { id:'QZ-026', category:'logic', difficulty:'easy', question_type:'visual', visual_prompt:'🔴  🔴  🔵  🔴  🔴  🔵  ?', question:'Какой цвет должен идти следующим в повторяющейся последовательности?', options:['Красный','Синий','Жёлтый','Зелёный'] },
  { id:'QZ-027', category:'nature', difficulty:'easy', question:'Какое животное является самым крупным наземным млекопитающим?', options:['Белый медведь','Жираф','Африканский слон','Носорог'] },
  { id:'QZ-028', category:'math', difficulty:'easy', question:'Чему равен квадратный корень из 144?', options:['10','12','14','16'] },
  { id:'QZ-029', category:'geography', difficulty:'easy', question:'На флаге какой страны изображён кленовый лист?', options:['Канада','Австрия','Швейцария','Ирландия'] },
  { id:'QZ-030', category:'science', difficulty:'medium', question:'В каком слое атмосферы находится основная часть озонового слоя?', options:['Тропосфера','Мезосфера','Стратосфера','Термосфера'] },
  { id:'QZ-031', category:'biology', difficulty:'medium', question:'Какой витамин организм может вырабатывать в коже под действием солнечного света?', options:['Витамин C','Витамин B12','Витамин K','Витамин D'] },
  { id:'QZ-032', category:'geography', difficulty:'easy', question:'Какая река протекает через Париж?', options:['Темза','Сена','Рейн','Дунай'] },
  { id:'QZ-033', category:'nature', difficulty:'medium', question:'Кто из перечисленных животных относится к яйцекладущим млекопитающим?', options:['Выдра','Утконос','Кролик','Летучая мышь'] },
  { id:'QZ-034', category:'science', difficulty:'easy', question:'Как записывается химическая формула воды?', options:['H₂O','CO₂','O₂','NaCl'] },
  { id:'QZ-035', category:'geography', difficulty:'easy', question:'Какой город является столицей Японии?', options:['Киото','Осака','Токио','Нагоя'] },
  { id:'QZ-036', category:'sport', difficulty:'easy', question:'Сколько игроков одной футбольной команды обычно находится на поле в начале матча?', options:['9','11','12','7'] },
  { id:'QZ-037', category:'space', difficulty:'easy', question:'Какая планета является самой большой в Солнечной системе?', options:['Юпитер','Сатурн','Нептун','Земля'] },
  { id:'QZ-038', category:'space', difficulty:'easy', question:'Как называется естественный спутник Земли?', options:['Фобос','Европа','Луна','Титан'] },
  { id:'QZ-039', category:'math', difficulty:'easy', question:'Чему равна сумма внутренних углов треугольника на плоскости?', options:['90°','120°','270°','180°'] },
  { id:'QZ-040', category:'space', difficulty:'easy', question:'Какая планета особенно известна своей яркой системой колец?', options:['Марс','Сатурн','Венера','Меркурий'] },
  { id:'QZ-041', category:'space', difficulty:'medium', question_type:'true-false', question:'У Луны нет плотной атмосферы, похожей на земную?', options:['Правда','Ложь'] },
  { id:'QZ-042', category:'science', difficulty:'medium', question_type:'true-false', question:'Натуральное молоко белое главным образом из-за растворённого в нём сахара?', options:['Правда','Ложь'] },
  { id:'QZ-043', category:'biology', difficulty:'medium', question_type:'true-false', question:'Все млекопитающие обязательно рождают живых детёнышей?', options:['Правда','Ложь'] },
  { id:'QZ-044', category:'nature', difficulty:'easy', question_type:'visual', visual_prompt:'🌞  +  🌧️  +  🌈', question:'Какое природное явление зашифровано?', options:['Северное сияние','Затмение','Радуга после дождя','Снегопад'] },
  { id:'QZ-045', category:'logic', difficulty:'easy', question_type:'visual', visual_prompt:'🔵  🟢  🔵  🟢  ?', question:'Какой цвет продолжит чередование?', options:['Синий','Зелёный','Красный','Жёлтый'] },
  { id:'QZ-046', category:'food', difficulty:'easy', question_type:'visual', visual_prompt:'🍞  +  🧀  +  🔥', question:'Какое блюдо можно приготовить из этих ингредиентов?', options:['Фруктовый салат','Горячий бутерброд с сыром','Мороженое','Овсяная каша'] }
]

export const WHAT_SCENARIOS = [
  { id:'WW-001', category:'adult-life', ageMode:'all', situation:'Ты случайно получил на карту миллион рублей. Что сделаешь первым?', options:['Сразу сниму деньги','Проверю, откуда они пришли','Ничего не буду делать и подожду','Куплю себе что-нибудь, пока не передумал'] },
  { id:'WW-002', category:'friends', ageMode:'all', situation:'Друзья опоздали на час и говорят, что уже почти пришли. Твои действия?', options:['Закажу еду и начну без них','Позвоню и выясню правду','Уйду, но оставлю загадочное сообщение','Скажу, что сам только вышел'] },
  { id:'WW-003', category:'work', ageMode:'all', situation:'Тебе предлагают работу мечты, но нужно переехать завтра. Что выберешь?', options:['Соглашусь сразу','Попрошу неделю на подготовку','Откажусь ради привычной жизни','Сначала узнаю, можно ли работать удалённо'] },
  { id:'WW-004', category:'relationships', ageMode:'all', situation:'На первом свидании человек признаётся, что разговаривает с комнатными растениями. Что сделаешь?', options:['Поддержу разговор и спрошу их мнение','Вежливо сменю тему','Сразу познакомлю его со своими','Попрошу доказательства, что растения отвечают'] },
  { id:'WW-005', category:'absurd', ageMode:'all', situation:'Ты проснулся и обнаружил, что можешь телепортироваться, но только в места, где уже был. Куда отправишься?', options:['На кухню за завтраком','На море','В любимый магазин','В кровать, потому что можно'] },
  { id:'WW-007', category:'work', ageMode:'all', situation:'Тебя назначили руководителем команды, которая знает тему лучше тебя. Что сделаешь?', options:['Соберу экспертов и буду слушать','Сделаю вид, что всё знаю','Сразу распределю роли','Попрошу день, чтобы разобраться'] },
  { id:'WW-008', category:'fantasy', ageMode:'all', situation:'Тебе дали возможность задать один вопрос своему будущему «я». Что спросишь?', options:['Ты счастлив?','Какая ошибка была самой дорогой?','Кого стоит беречь?','Какой выбор всё изменил?'] },
  { id:'WW-009', category:'relationships', ageMode:'all', situation:'Ты отправил сообщение не тому человеку и понял это сразу. Что сделаешь?', options:['Удалю и сделаю вид, что ничего не было','Честно объясню ошибку','Продолжу разговор, будто так и задумано','Выключу телефон на сутки'] },
  { id:'WW-010', category:'adult-life', ageMode:'all', situation:'Тебе неожиданно дали месяц полностью свободного времени. Как проведёшь его?', options:['Путешествия и новые места','Учёба и новый навык','Дом, сериалы и полный покой','Соберу друзей и устрою приключение'] },
  { id:'WW-011', category:'internet', ageMode:'all', situation:'Твой телефон опубликовал в соцсети последнее фото из галереи. Что ты сделаешь?', options:['Удалю публикацию и объяснюсь','Оставлю — пусть мир привыкает','Сделаю вид, что это арт-проект','Сразу проверю, кто успел увидеть'] },
  { id:'WW-012', category:'fantasy', ageMode:'all', situation:'Ты можешь на сутки поменяться жизнью с любым вымышленным персонажем. Кого выберешь?', options:['Шерлок Холмс — расследовать загадку','Питер Пэн — улететь от рутины','Тони Старк — проверить свои изобретения','Доктор Кто — отправиться в путешествие'] }
]

export function pickRandom(items, count = 1, predicate = () => true) {
  const pool = items.filter(predicate).slice()
  for (let i = pool.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[pool[i], pool[j]] = [pool[j], pool[i]]
  }
  return pool.slice(0, Math.min(count, pool.length))
}

export function normalizeAnswer(value) {
  return String(value || '')
    .toLowerCase()
    .replace(/ё/g, 'е')
    .replace(/[^\p{L}\p{N}]+/gu, '')
}

export function acceptedDrawAnswer(word, guess) {
  const normalized = normalizeAnswer(guess)
  return [word.answer, ...(word.accepted || [])].some((candidate) => normalizeAnswer(candidate) === normalized)
}
