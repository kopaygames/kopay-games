# KOPAY GAMES

**Multiplayer Party Game Platform** — браузерная party-game платформа для компаний от 2 до 4 игроков.

## Стек

- JavaScript, HTML, CSS, Vite
- Supabase (Postgres, Anonymous Auth, Realtime и серверные RPC)
- GitHub Pages (публикация планируется)

## Что уже работает

- Главная страница и каталог шести игр.
- Гостевая авторизация Supabase без email и пароля.
- Создание комнаты с шестизначным кодом.
- Вход в комнату по коду.
- Лобби с отображением игроков и статусов готовности.
- Realtime-обновление состава комнаты.
- Голосование за игры (до пяти выборов на игрока).
- Выбор пяти игр для матча через серверную функцию.

## Настройка Supabase

1. Убедись, что включён **Authentication → Sign In / Providers → Allow anonymous sign-ins**.
2. Выполни миграцию `supabase/migrations/202612120001_initial_schema.sql` в Supabase SQL Editor.
3. После неё выполни `supabase/migrations/202612120002_room_lifecycle.sql`.

## Локальный запуск

Требуется Node.js 20+.

```bash
npm install
npm run dev
```

Project URL и publishable key уже подключены в `src/lib/supabase.js`. При необходимости их можно переопределить через `.env.local`:

```bash
cp .env.example .env.local
```

Publishable key предназначен для браузерного приложения. Защита данных обеспечивается RLS. Никогда не помещай в клиентский код `sb_secret_...` или пароль базы данных.

## Структура базы

Миграции находятся в `supabase/migrations/`. База содержит комнаты, игроков, матчи, выбор игр, отправки, голоса и результаты. Клиентские изменения выполняются через проверяемые RPC-функции.

## Игры v0.1

1. Смешные ответы
2. Нарисуй и угадай
3. Блеф-мастер
4. Квиз-хаос
5. Что бы ты сделал?
6. Битва реакции

## Бренд

- Midnight: `#090912`
- Deep Violet: `#17152A`
- Electric Purple: `#8B5CF6`
- Neon Cyan: `#22D3EE`
- Cloud White: `#F5F3FF`
- Victory Gold: `#FBBF24`

Шрифт: Manrope.


## Публикация

Для GitHub Pages открой **Settings → Pages** и установи **Source: GitHub Actions**. Каждый push в `main` запускает сборку и автоматический деплой сайта.

Проверяй результат во вкладке **Actions** репозитория.
