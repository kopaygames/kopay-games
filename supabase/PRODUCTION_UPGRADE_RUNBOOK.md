# KOPAY GAMES — production database upgrade runbook

## Status

**Production writes are not approved yet.** The production database is a manually maintained Supabase database, not a clean copy of the repository's original schema. The production preflight reported that the runtime objects introduced by migrations 004–005 are missing, while several older tables, columns, policies and RPCs already exist.

The repository's migration smoke test runs against a clean disposable database. A passing smoke test is necessary, but it does not prove that the migration chain is safe against this production database.

## Verified production facts

The read-only production preflight reported:

- Existing core objects include `rooms`, `players`, `matches`, `match_games`, `player_game_results`, `game_submissions`, `game_votes`, and `match_game_votes`.
- Existing `match_games` fields include `phase_duration_seconds`, `phase_key`, `phase_started_at`, `public_state`, and `settings`.
- Existing `matches.settings`, `rooms.host_last_seen_at`, and `rooms.host_nickname` are present.
- Missing fields include `matches.settings_snapshot`, `match_games.phase_paused_at`, `match_games.paused_remaining_seconds`, `player_game_results.match_points`, `players.age_confirmed`, and `rooms.host_age_confirmed`.
- The new runtime tables and RPC functions checked by the preflight are missing.
- The queried `supabase_migrations.schema_migrations` history table was not found.
- The host-player preflight query returned zero rows.

The expanded read-only inventory also captures indexes (including unique predicates), table/sequence grants, custom enum/domain types, views/materialized views, and installed extensions. Review the complete output before a production write. Do not infer missing columns, constraints, grants, or dependencies from this summary alone.

## Production function audit required before any write

The production database has a manually maintained schema and no detected `supabase_migrations.schema_migrations` table. Before preparing or applying a production-specific upgrade, run `supabase/production_function_audit_read_only.sql` and review the exact definitions and EXECUTE grants for overlapping RPCs, plus triggers and migration-history tables. In particular, do not overwrite production `heartbeat_room`, `close_room`, or settings/match RPCs until their current bodies and permissions have been compared with the migration chain.

The query is read-only. Its output may contain long function definitions; copy all result sets. Never share service-role keys, database passwords, or other credentials.

## Player presence recovery added in migration 006

Migration `202612120006_reliable_player_presence.sql` updates `heartbeat_room(uuid)` so that an authorized HOST or player heartbeat also marks other players in that room disconnected when their last heartbeat is older than 90 seconds. It clears their ready flag but preserves their player rows and all match/vote data. The caller is authorized before any other participant's presence is changed.

The browser also makes a best-effort `leave_room` call when a player tab is being closed or navigated away from. This is not treated as guaranteed delivery; the server-side 90-second timeout is the fallback. A returning player heartbeat restores their connected status.

This is a new migration and has not been applied to production. Review the existing production `heartbeat_room` function body and permissions before preparing any production-specific application plan.

## Changes already made to the migration chain

Migration `202612120004_host_screen_and_game_settings.sql` now:

- Produces defaults under `settings.game_durations`, keyed by the exact game keys used by the runtime.
- Uses the runtime's key `draw-guess` and includes both `draw_seconds` and `guess_seconds`.
- Validates `draw-guess.guess_seconds` in the HOST settings RPC.

The migration smoke test checks that this settings contract remains consistent.

## Mandatory gates before production

1. Obtain a restorable backup or make a separate staging Supabase project. The current production project is on a plan where automated backups were reported unavailable.
2. Capture and review the full output of `production_schema_inventory_read_only.sql`. It must include all core table columns/types, constraints, RLS policies, triggers, and overlapping function signatures/security modes.
3. Compare the inventory with migrations 001–005 and identify every dependency mismatch. Pay special attention to existing custom RPC definitions, foreign keys, unique constraints, RLS policies, triggers, and enum/check constraints.
4. Restore/copy the production schema and representative data into staging, or otherwise reproduce the exact production baseline there.
5. Apply the intended migration sequence to staging only. Do not blindly replay migrations 001–002 against production just because they are in the repository; production already has a manually evolved schema and no migration history table.
6. Run the complete migration smoke/integration tests and verify the six game flows, HOST access, player submissions, age gating, timer pause/resume, scoring, and data preservation.
7. Only after staging passes and a rollback/restore path is confirmed, prepare a production-specific ordered SQL plan. Apply one reviewed migration at a time and verify after each step.

## Data-preservation cautions

- Do not drop or rename the existing `game_submissions` or `game_votes` tables as part of this upgrade. They are legacy production objects and are not interchangeable with `game_entries` / `game_secrets`.
- Migrations 003 and 004 now remove only `players` rows explicitly marked `is_host = true` and owned by that room's HOST. Migration 004 no longer deletes a regular guest row merely because that guest also owns the room.
- The current preflight found zero rows matching the HOST identity check. Re-run the check immediately before applying writes anyway.
- Do not expose `game_secrets` or private prompt banks to browser clients. Verify RLS and grants after migration.
- Never put a Supabase service-role/secret key or database password in the browser, repository, chat, or SQL pasted for review.

## Current release boundary

The feature branch and draft PR remain separate from production. Do not merge the PR, deploy the frontend, or execute production migrations as an assumed side effect of this runbook. A passing GitHub Actions run is not production approval.
