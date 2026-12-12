# KOPAY GAMES

**Multiplayer Party Game Platform** — браузерная party-game платформа для компаний от 2 до 4 игроков.

## Стек

- JavaScript, HTML, CSS
- Vite
- Supabase (Postgres, Realtime и серверная логика)
- GitHub Pages (планируется для публикации)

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
4. Запусти проект:
   ```bash
   npm run dev
   ```

Сборка:

```bash
npm run build
npm run preview
```

Файл `.env.local` игнорируется Git и не должен загружаться в репозиторий. Используй только publishable key на клиенте. Никогда не помещай в браузерный код `sb_secret_...` или пароль базы данных. Защита данных обеспечивается настройкой RLS-политик в базе.

## Игры v0.1

1. Смешные ответы
2. Нарисуй и угадай
3. Блеф-мастер
4. Квиз-хаос
5. Что бы ты сделал?
6. Битва реакции

## Статус разработки

Сейчас есть стартовый визуальный каркас платформы и клиент Supabase. Следующий этап — схема базы данных, RLS-политики, комнаты и синхронизация игроков.

## Бренд

- Midnight: `#090912`
- Deep Violet: `#17152A`
- Electric Purple: `#8B5CF6`
- Neon Cyan: `#22D3EE`
- Cloud White: `#F5F3FF`
- Victory Gold: `#FBBF24`

Шрифт: Manrope.
