-- KOPAY GAMES v0.1 — room lifecycle helpers
-- Apply after 202612120001_initial_schema.sql.

create or replace function public.close_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
begin
  if not exists (
    select 1
    from public.players
    where room_id = p_room_id
      and user_id = auth.uid()
      and is_host
  ) then
    raise exception 'Only the host can close this room';
  end if;

  update public.rooms
  set status = 'closed'
  where id = p_room_id
    and status <> 'closed';

  if not found then
    raise exception 'Room is already closed or does not exist';
  end if;
end;
$$;

revoke all on function public.close_room(uuid) from public, anon;
grant execute on function public.close_room(uuid) to authenticated;

-- Add the voting table to Realtime publication for future vote-status UI.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'match_game_votes'
  ) then
    alter publication supabase_realtime add table public.match_game_votes;
  end if;
end;
$$;
