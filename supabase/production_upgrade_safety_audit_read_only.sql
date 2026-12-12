-- KOPAY GAMES production upgrade safety audit (READ ONLY)
-- Run immediately before any proposed production migration.
-- This script only reads existing rows and catalog metadata.

select 'ROOMS' as check_name, count(*)::text as result
from public.rooms

union all
select 'PLAYERS', count(*)::text
from public.players

union all
select 'MATCHES', count(*)::text
from public.matches

union all
select 'MATCH_GAMES', count(*)::text
from public.match_games

union all
select 'PLAYER_GAME_RESULTS', count(*)::text
from public.player_game_results

union all
select 'LEGACY_GAME_SUBMISSIONS (preserve)', count(*)::text
from public.game_submissions

union all
select 'LEGACY_GAME_VOTES (preserve)', count(*)::text
from public.game_votes

union all
select 'LEGACY_MATCH_GAME_VOTES (preserve)', count(*)::text
from public.match_game_votes

union all
select 'HOST_ROWS_MARKED_TRUE (only these may be removed)',
       count(*)::text
from public.players p
join public.rooms r on r.id=p.room_id
where p.user_id=r.host_user_id
  and p.is_host=true

union all
select 'ROOM_OWNER_ROWS_NOT_MARKED_HOST (must be preserved)',
       count(*)::text
from public.players p
join public.rooms r on r.id=p.room_id
where p.user_id=r.host_user_id
  and coalesce(p.is_host,false)=false

union all
select 'ROOMS_WITHOUT_HOST_NICKNAME',
       count(*)::text
from public.rooms
where host_nickname is null or btrim(host_nickname)=''

union all
select 'MATCH_GAMES_WITH_NULL_SETTINGS',
       count(*)::text
from public.match_games
where settings is null

union all
select 'PLAYER_RESULTS_WITH_NEGATIVE_POINTS',
       count(*)::text
from public.player_game_results
where points < 0

union all
select 'ROOMS_WITH_SETTINGS_NOT_OBJECT',
       count(*)::text
from public.rooms
where settings is not null
  and jsonb_typeof(settings) <> 'object'

union all
select 'MATCHES_WITH_SETTINGS_NOT_OBJECT',
       count(*)::text
from public.matches
where settings is not null
  and jsonb_typeof(settings) <> 'object'

order by check_name;
