-- KOPAY GAMES — reliable stale-player presence
-- Apply after 202612120005_game_runtime.sql.
-- A closed browser tab cannot reliably complete an HTTP request, so pagehide
-- sends a best-effort leave_room call and this heartbeat expires missed exits.

create or replace function public.heartbeat_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_updated boolean := false;
begin
  -- Authorize the caller before touching presence for any other participant.
  if not exists (
    select 1
    from public.rooms
    where id = p_room_id and host_user_id = auth.uid()
  ) and not exists (
    select 1
    from public.players
    where room_id = p_room_id and user_id = auth.uid()
  ) then
    raise exception 'You are not connected to this room';
  end if;

  -- A heartbeat from either the HOST or an active player also expires players
  -- whose last heartbeat is older than 90 seconds.
  update public.players
  set is_connected = false,
      is_ready = false
  where room_id = p_room_id
    and user_id <> auth.uid()
    and is_connected = true
    and last_seen_at < now() - interval '90 seconds';

  update public.rooms
  set host_last_seen_at = now()
  where id = p_room_id
    and host_user_id = auth.uid();
  v_updated := found;

  update public.players
  set is_connected = true,
      last_seen_at = now()
  where room_id = p_room_id
    and user_id = auth.uid();

  if found then
    v_updated := true;
  end if;

  if not v_updated then
    raise exception 'You are not connected to this room';
  end if;
end;
$$;

revoke all on function public.heartbeat_room(uuid) from public, anon;
grant execute on function public.heartbeat_room(uuid) to authenticated;


-- Closing a room also clears the visible presence flags for its players.
-- Player rows and all historical match/vote/result data remain untouched.
create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and host_user_id = auth.uid()
    and status <> 'closed';

  if not found then
    raise exception 'Only the host can close this room or it is already closed';
  end if;

  update public.players
  set is_connected = false,
      is_ready = false
  where room_id = p_room_id;
end;
$$;

revoke all on function public.close_room(uuid) from public, anon;
grant execute on function public.close_room(uuid) to authenticated;

-- Repair stale online flags left behind in rooms that were already closed.
-- This only changes presence/readiness flags; no player, match, vote, or result
-- rows are deleted or rewritten.
update public.players p
set is_connected = false,
    is_ready = false
from public.rooms r
where r.id = p.room_id
  and r.status = 'closed'
  and (p.is_connected = true or p.is_ready = true);

