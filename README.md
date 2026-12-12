# KOPAY GAMES

**Multiplayer Party Game Platform** — браузерная party-game платформа для компаний от 2 до 4 игроков.

## Стек

- JavaScript, HTML, CSS
- Vite
- Supabase (Postgres, Anonymous Auth, Realtime и серверные RPC)
- GitHub Pages (публикация планируется)

## Локальный запуск

Требуется Node.js 20+.

1. Установи зависимости:
   ```bash
   npm install
   ```
2. Создай локальный файл окружения:
   ```bash
   cp .env.example .env.local
   ```
3. Заполни `.env.local` значениями из Supabase Dashboard:
   - `VITE_SUPABASE_URL`
   - `VITE_SUPABASE_PUBLISHABLE_KEY`
4. В Supabase открой **Authentication → Sign In / Providers → Anonymous Sign-Ins** и включи анонимный вход.
5. Запусти проект:
   ```bash
   npm run dev
   ```

## База данных

Первая миграция находится в `supabase/migrations/202612120001_initial_schema.sql`.

Чтобы применить её:
1. Открой Supabase Dashboard → **SQL Editor**.
2. Создай новый запрос.
3. Скопируй содержимое файла миграции и выполни его кнопкой **Run**.

Миграция создаёт комнаты, игроков, матчи, выбор игр, игровые раунды, отправки, голоса и результаты. Также настраивает RLS, RPC-функции лобби и Realtime для основных таблиц.

## Безопасность

- Файл `.env.local` игнорируется Git и не должен загружаться в репозиторий.
- Используй только publishable key на клиенте.
- Никогда не помещай в браузерный код `sb_secret_...` или пароль базы данных.
- Таблицы закрыты RLS. Клиентские изменения проходят через проверяемые RPC-функции.
- Гостевые игроки используют Supabase Anonymous Auth.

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
