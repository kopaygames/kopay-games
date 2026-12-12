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

export const FUNNY_PROMPTS = [
  { id:'FA-001', category:'absurd', ageMode:'all', difficulty:'easy', question:'Что нельзя брать с собой на необитаемый остров?', decoys:['Инструкцию по сборке дивана.','Соседа, который знает всё лучше тебя.','Пульт от телевизора без телевизора.','Три килограмма уверенности в себе.'] },
  { id:'FA-002', category:'absurd', ageMode:'all', difficulty:'medium', question:'Почему голуби на самом деле следят за людьми?', decoys:['У них там собственная социальная сеть.','Они собирают отзывы о хлебе.','Это неоплачиваемая стажировка спецслужб.','Они ищут человека, который должен им 17 рублей.'] },
  { id:'FA-003', category:'fantasy', ageMode:'all', difficulty:'hard', question:'Ты стал министром по борьбе с глупостью. Какое первое постановление издашь?', decoys:['Запретить уверенно говорить о том, чего не знаешь.','Выдать каждому по запасному мозгу на выходные.','Обязать зеркала показывать историю поисковых запросов.','Перевести понедельник на дистанционное обучение.'] },
  { id:'FA-004', category:'adult-life', ageMode:'all', difficulty:'easy', question:'Что первым делом говорит банковское приложение после зарплаты?', decoys:['Рад был видеть. До следующего месяца.','У нас с тобой есть незакрытые вопросы.','Не привыкай.','Я уже распределило всё без тебя.'] },
  { id:'FA-005', category:'adult-life', ageMode:'all', difficulty:'medium', question:'Самый бесполезный предмет в квартире взрослого человека?', decoys:['Красивая чашка, из которой нельзя пить.','Инструкция к стиральной машине, написанная шаманом.','Одинокий контейнер без крышки.','Папка с надписью «важное», где лежат чеки за 2019 год.'] },
  { id:'FA-006', category:'work-study', ageMode:'all', difficulty:'easy', question:'Что написать в резюме, если опыта нет, но уверенности хоть отбавляй?', decoys:['Профессионально открываю новые вкладки.','Умею делать вид, что всё под контролем.','Быстро привыкаю к чужим обязанностям.','Могу смотреть на Excel без страха.'] },
  { id:'FA-007', category:'work-study', ageMode:'all', difficulty:'hard', question:'Почему преподаватель поставил тебе пятёрку за пустую работу?', decoys:['Он оценил минимализм.','Это была контрольная по невидимому искусству.','Я случайно отправил ему его же конспект.','Моя работа была настолько глубокой, что её не видно.'] },
  { id:'FA-008', category:'relationships', ageMode:'all', difficulty:'medium', question:'Самая странная фраза после первого свидания?', decoys:['Ты мне нравишься, но моя кошка пока против.','Давай останемся друзьями. У меня закончились деньги.','В следующий раз встретимся без твоего психолога.','Я сохраню чек, на всякий случай.'] },
  { id:'FA-009', category:'relationships', ageMode:'18plus', difficulty:'hard', question:'Что самое неловкое можно услышать после романтического вечера?', decoys:['Ты хорошо целуешься, как для человека с таким плейлистом.','Кажется, мы забыли выключить режим демонстрации экрана.','Моя мама уже выбрала нам шторы.','Давай обсудим это на семейном собрании.'] },
  { id:'FA-010', category:'friends-party', ageMode:'all', difficulty:'easy', question:'Что обязательно происходит в компании после фразы «я только на часик»?', decoys:['Кто-то просыпается с чужой курткой.','Появляется план открыть бизнес.','Утром никто не помнит, кто заказал пиццу.','Один человек неожиданно становится диджеем.'] },
  { id:'FA-011', category:'friends-party', ageMode:'18plus', difficulty:'medium', question:'Самая подозрительная фраза в групповом чате в три часа ночи?', decoys:['Я всё объясню, но сначала удалите переписку.','Кто-нибудь знает, где теперь живёт наш знакомый?','Это была не моя идея, но я поддержал.','У меня есть план, и он почти законный.'] },
  { id:'FA-012', category:'internet', ageMode:'all', difficulty:'easy', question:'Что блогер назовёт «случайностью», хотя готовился к этому месяц?', decoys:['Спонтанную покупку нового автомобиля.','Неожиданную встречу с самим собой в зеркале.','Случайно попавший в кадр рекламный контракт.','Непредвиденный отпуск на Мальдивах.'] },
  { id:'FA-013', category:'internet', ageMode:'all', difficulty:'hard', question:'Какой заголовок точно заставит открыть видео?', decoys:['Я три дня разговаривал с холодильником. Вот что он ответил.','Вы не поверите, что произошло с моим носком.','Я проверил, можно ли жить на одной гречке и амбициях.','Моя правая тапка подала на меня в суд.'] },
  { id:'FA-014', category:'embarrassing', ageMode:'all', difficulty:'medium', question:'Как выкрутиться, если ты помахал человеку, который махал не тебе?', decoys:['Сказать, что проверял подвижность плеча.','Продолжить махать, пока он не ответит.','Сделать вид, что отгоняешь невидимую муху.','Объявить это репетицией прощального жеста.'] },
  { id:'FA-015', category:'embarrassing', ageMode:'all', difficulty:'hard', question:'Как объяснить, почему ты случайно отправил начальнику голосовое на семь минут?', decoys:['Это аудиокнига по повышению продуктивности.','Я тестировал корпоративную связь на выносливость.','Это был подкаст. Первый выпуск.','Я пытался записать звук тишины, но не получилось.'] },
  { id:'FA-016', category:'fantasy', ageMode:'all', difficulty:'medium', question:'Что первым делом сделает инопланетянин, прилетевший на Землю?', decoys:['Попросит пароль от Wi-Fi.','Спросит, почему люди добровольно ходят на работу.','Откроет доставку межгалактической пиццы.','Попросит показать, где здесь отдел возврата планет.'] },
  { id:'FA-017', category:'adult-life', ageMode:'18plus', difficulty:'medium', question:'Какой самый честный статус можно поставить в приложении для знакомств?', decoys:['Ищу человека, который тоже не знает, что делает.','Могу приготовить ужин, но не обещаю, что он съедобный.','Внешне взрослый, внутри обновление не установилось.','Сначала кофе, потом совместная ипотека. Шучу. Почти.'] },
  { id:'FA-018', category:'work-study', ageMode:'all', difficulty:'medium', question:'Что нельзя говорить на собеседовании ни при каких обстоятельствах?', decoys:['Я пришёл проверить, насколько вы уверены в себе.','Я могу приступить после того, как закончится мой отпуск.','Мой главный навык — вовремя исчезать.','Я не опоздал, я создал интригу.'] },
  { id:'FA-019', category:'relationships', ageMode:'all', difficulty:'easy', question:'Самая странная причина расставания?', decoys:['Ты слишком громко жуёшь мечты.','Наши знаки зодиака не прошли собеседование.','Ты не лайкаешь мои любимые облака.','Моя бабушка сказала, что у тебя подозрительная аура.'] },
  { id:'FA-020', category:'friends-party', ageMode:'all', difficulty:'hard', question:'Что должно быть написано на гербе вашей компании друзей?', decoys:['Сначала поедим, потом разберёмся.','План был хороший, но мы пришли.','Никто ничего не помнит, но все согласны.','В единстве наша сила, в чате — хаос.'] },
  { id:'FA-021', category:'internet', ageMode:'all', difficulty:'medium', question:'Как понять, что человек слишком много времени проводит в интернете?', decoys:['Говорит «загрузка» вместо «подожди».','Ставит лайк собственному отражению.','Проверяет Wi-Fi перед тем, как проверить пульс.','Называет родственников по никам.'] },
  { id:'FA-022', category:'fantasy', ageMode:'all', difficulty:'hard', question:'Ты нашёл машину времени. Какая самая бесполезная цель путешествия?', decoys:['Узнать, кто съел последний кусок пиццы в 2014 году.','Предупредить себя, что не стоит покупать тот диван.','Проверить, действительно ли в прошлом было меньше дедлайнов.','Вернуться на пять минут назад и не говорить эту фразу.'] },
  { id:'FA-023', category:'embarrassing', ageMode:'18plus', difficulty:'medium', question:'Что хуже всего услышать от соседа за тонкой стеной?', decoys:['Мы тоже слышали, как ты репетировал разговор с курьером.','У вас там всё хорошо? Стены слегка волнуются.','Передайте, пожалуйста, соль. И чуть-чуть тишины.','Ваш будильник теперь и наш будильник.'] },
  { id:'FA-024', category:'adult-life', ageMode:'all', difficulty:'hard', question:'Что бы ты написал на памятнике своей молодости?', decoys:['Здесь лежат все мои планы на понедельник.','Он хотел многое, но сначала прилёг.','Был полон энергии. Потом пришли счета.','Слишком рано понял, что такое коммуналка.'] }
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
  { id:'QZ-020', category:'nature', difficulty:'hard', question:'Какой газ составляет наибольшую долю атмосферы Земли?', options:['Кислород','Углекислый газ','Азот','Аргон'] }
]

export const WHAT_SCENARIOS = [
  { id:'WW-001', category:'adult-life', ageMode:'all', situation:'Ты случайно получил на карту миллион рублей. Что сделаешь первым?', options:['Сразу сниму деньги','Проверю, откуда они пришли','Ничего не буду делать и подожду','Куплю себе что-нибудь, пока не передумал'] },
  { id:'WW-002', category:'friends', ageMode:'all', situation:'Друзья опоздали на час и говорят, что уже почти пришли. Твои действия?', options:['Закажу еду и начну без них','Позвоню и выясню правду','Уйду, но оставлю загадочное сообщение','Скажу, что сам только вышел'] },
  { id:'WW-003', category:'work', ageMode:'all', situation:'Тебе предлагают работу мечты, но нужно переехать завтра. Что выберешь?', options:['Соглашусь сразу','Попрошу неделю на подготовку','Откажусь ради привычной жизни','Сначала узнаю, можно ли работать удалённо'] },
  { id:'WW-004', category:'relationships', ageMode:'all', situation:'На первом свидании человек признаётся, что разговаривает с комнатными растениями. Что сделаешь?', options:['Поддержу разговор и спрошу их мнение','Вежливо сменю тему','Сразу познакомлю его со своими','Попрошу доказательства, что растения отвечают'] },
  { id:'WW-005', category:'absurd', ageMode:'all', situation:'Ты проснулся и обнаружил, что можешь телепортироваться, но только в места, где уже был. Куда отправишься?', options:['На кухню за завтраком','На море','В любимый магазин','В кровать, потому что можно'] },
  { id:'WW-006', category:'friends', ageMode:'18plus', situation:'Компания предлагает спонтанно отправиться в поездку ночью. Твой выбор?', options:['Собираю вещи за пять минут','Сначала проверю маршрут и бюджет','Соглашусь, но буду жаловаться всю дорогу','Предложу ехать утром, но всё равно поеду'] },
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
