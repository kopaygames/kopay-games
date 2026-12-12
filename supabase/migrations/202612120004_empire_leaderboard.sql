-- KOPAY EMPIRE online profiles and GLOBAL 100 leaderboard.
-- Apply once in Supabase SQL Editor after the existing KOPAY GAMES migrations.

create table if not exists public.empire_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  nickname text not null check (char_length(btrim(nickname)) between 3 and 20),
  networth numeric(1000,0) not null default 0 check (networth >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists empire_profiles_nickname_ci
  on public.empire_profiles (lower(nickname));

alter table public.empire_profiles enable row level security;
revoke all on public.empire_profiles from anon, authenticated;
grant usage on schema public to authenticated;

create or replace function public.save_empire_profile(
  p_nickname text,
  p_networth text
)
returns void
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_score numeric;
  v_nickname text := btrim(coalesce(p_nickname, ''));
  v_previous public.empire_profiles%rowtype;
begin
  if v_user_id is null then
    raise exception 'Sign in before saving an empire profile';
  end if;
  if char_length(v_nickname) not between 3 and 20 then
    raise exception 'Nickname must contain 3 to 20 characters';
  end if;
  if p_networth is null or p_networth !~ '^[0-9]{1,1000}$' then
    raise exception 'Invalid empire value';
  end if;
  v_score := p_networth::numeric;

  select * into v_previous
  from public.empire_profiles
  where user_id = v_user_id
  for update;

  if found and v_previous.updated_at > now() - interval '10 seconds' then
    raise exception 'Profile update rate limit: wait a few seconds';
  end if;

  insert into public.empire_profiles (user_id, nickname, networth)
  values (v_user_id, v_nickname, v_score)
  on conflict (user_id) do update
    set nickname = excluded.nickname,
        networth = greatest(public.empire_profiles.networth, excluded.networth),
        updated_at = now();
end;
$$;

create or replace function public.get_empire_leaderboard()
returns table (
  user_id uuid,
  nickname text,
  networth text,
  updated_at timestamptz
)
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select p.user_id, p.nickname, p.networth::text, p.updated_at
  from public.empire_profiles p
  order by p.networth desc, p.created_at asc
  limit 100;
$$;

revoke all on function public.save_empire_profile(text, text) from public, anon;
revoke all on function public.get_empire_leaderboard() from public, anon;
grant execute on function public.save_empire_profile(text, text) to authenticated;
grant execute on function public.get_empire_leaderboard() to authenticated;
