-- Zoryn · Project 1 (your page) · Supabase schema
-- Paste this whole file into Supabase > SQL Editor > New query, then press Run.
-- Safe to run once. Public reads, owner-only writes, enforced by row-level security.

create table if not exists public.profiles (
  id           uuid primary key references auth.users(id) on delete cascade,
  username     text not null unique,
  display_name text not null default '',
  bio          text not null default '',
  avatar_url   text not null default '',
  theme        text not null default 'cobalt',
  links        jsonb not null default '[]'::jsonb,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),

  constraint username_format check (username ~ '^[a-z0-9_]{3,20}$'),
  constraint username_reserved check (username not in (
    'login','signup','edit','admin','api','app','about','help','support','settings',
    'dashboard','privacy','terms','zoryn','www','mail','static','assets','index','home',
    'explore','contact','blog','status','root','null','undefined'
  )),
  constraint display_name_len check (char_length(display_name) <= 50),
  constraint bio_len          check (char_length(bio) <= 500),
  constraint avatar_len       check (char_length(avatar_url) <= 500),
  constraint theme_valid      check (theme in ('cobalt','paper','ember','moss')),
  constraint links_valid      check (jsonb_typeof(links) = 'array' and jsonb_array_length(links) <= 20)
);

-- keep updated_at fresh
create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles
  for each row execute function public.touch_updated_at();

-- row-level security
alter table public.profiles enable row level security;

drop policy if exists "profiles are public"    on public.profiles;
drop policy if exists "owner can insert"       on public.profiles;
drop policy if exists "owner can update"       on public.profiles;
drop policy if exists "owner can delete"       on public.profiles;

create policy "profiles are public" on public.profiles
  for select using (true);

create policy "owner can insert" on public.profiles
  for insert to authenticated with check (auth.uid() = id);

create policy "owner can update" on public.profiles
  for update to authenticated using (auth.uid() = id) with check (auth.uid() = id);

create policy "owner can delete" on public.profiles
  for delete to authenticated using (auth.uid() = id);

-- profile photos: public bucket, each person writes only inside their own folder
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 1048576, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

drop policy if exists "avatars are public"      on storage.objects;
drop policy if exists "owner can upload avatar" on storage.objects;
drop policy if exists "owner can update avatar" on storage.objects;
drop policy if exists "owner can delete avatar" on storage.objects;

create policy "avatars are public" on storage.objects
  for select using (bucket_id = 'avatars');

create policy "owner can upload avatar" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "owner can update avatar" on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

create policy "owner can delete avatar" on storage.objects
  for delete to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- ===== v2: likes, views, premium (safe to run again) =====
alter table public.profiles drop constraint if exists username_reserved;
alter table public.profiles add constraint username_reserved check (username not in (
  'login','signup','edit','reset','admin','api','app','about','help','support','settings',
  'dashboard','privacy','terms','zoryn','www','mail','static','assets','index','home',
  'explore','contact','blog','status','root','null','undefined'));
alter table public.profiles drop constraint if exists avatar_host;
alter table public.profiles add constraint avatar_host check (avatar_url = ''
  or avatar_url like 'https://cmybcscnqdianwigvdpx.supabase.co/storage/v1/object/public/avatars/%') not valid;
alter table public.profiles add column if not exists is_premium boolean not null default false;

create table if not exists public.likes (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (profile_id, user_id));
create table if not exists public.views (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  viewer_key text not null,
  viewer_id uuid references auth.users(id) on delete cascade,
  day date not null default current_date,
  created_at timestamptz not null default now(),
  primary key (profile_id, viewer_key, day));
-- no policies on purpose: only the functions below can touch these two tables
alter table public.likes enable row level security;
alter table public.views enable row level security;

create or replace function public.profile_stats(p_username text)
returns table (views bigint, likes bigint, liked boolean)
language sql stable security definer set search_path = public as $$
  select (select count(*) from views v where v.profile_id = p.id),
         (select count(*) from likes l where l.profile_id = p.id),
         exists (select 1 from likes l where l.profile_id = p.id and l.user_id = auth.uid())
  from profiles p where p.username = p_username;
$$;

create or replace function public.record_view(p_profile uuid, p_anon text)
returns bigint language plpgsql security definer set search_path = public as $$
declare k text := coalesce(auth.uid()::text, 'a:' || left(coalesce(p_anon, ''), 40));
begin
  if auth.uid() is distinct from p_profile and exists (select 1 from profiles where id = p_profile) then
    insert into views (profile_id, viewer_key, viewer_id) values (p_profile, k, auth.uid()) on conflict do nothing;
  end if;
  return (select count(*) from views where profile_id = p_profile);
end $$;

create or replace function public.toggle_like(p_profile uuid)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  if exists (select 1 from likes where profile_id = p_profile and user_id = auth.uid()) then
    delete from likes where profile_id = p_profile and user_id = auth.uid();
    return false;
  end if;
  insert into likes (profile_id, user_id) values (p_profile, auth.uid());
  return true;
end $$;

create or replace function public.my_audience()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if not coalesce((select is_premium from profiles where id = me), false) then
    raise exception 'premium only';
  end if;
  return jsonb_build_object(
    'viewers', coalesce((select jsonb_agg(u order by u) from (select distinct p.username u from views v join profiles p on p.id = v.viewer_id where v.profile_id = me) s), '[]'::jsonb),
    'others', (select count(distinct v.viewer_key) from views v where v.profile_id = me and not exists (select 1 from profiles p where p.id = v.viewer_id)),
    'likers', coalesce((select jsonb_agg(p.username order by p.username) from likes l join profiles p on p.id = l.user_id where l.profile_id = me), '[]'::jsonb));
end $$;

-- ===== v3: more themes, link click counts (safe to run again) =====
alter table public.profiles drop constraint if exists theme_valid;
alter table public.profiles add constraint theme_valid check (theme in ('cobalt','paper','ember','moss','sunset','night','lilac'));

create table if not exists public.link_clicks (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  url text not null,
  viewer_key text not null,
  day date not null default current_date,
  primary key (profile_id, url, viewer_key, day));
alter table public.link_clicks enable row level security;

create or replace function public.record_click(p_profile uuid, p_url text, p_anon text)
returns void language plpgsql security definer set search_path = public as $$
declare k text := coalesce(auth.uid()::text, 'a:' || left(coalesce(p_anon, ''), 40));
begin
  if auth.uid() is distinct from p_profile and exists (select 1 from profiles where id = p_profile) then
    insert into link_clicks (profile_id, url, viewer_key) values (p_profile, left(p_url, 300), k) on conflict do nothing;
  end if;
end $$;

create or replace function public.my_link_clicks()
returns table (url text, clicks bigint)
language sql stable security definer set search_path = public as $$
  select c.url, count(*) from link_clicks c where c.profile_id = auth.uid() group by c.url order by count(*) desc limit 10;
$$;

-- ===== v4: many themes + premium custom theme (safe to run again) =====
alter table public.profiles add column if not exists custom jsonb not null default '{}'::jsonb;
alter table public.profiles drop constraint if exists theme_valid;
alter table public.profiles add constraint theme_valid check (theme in ('cobalt','paper','ember','moss','sunset','night','lilac','ocean','rose','mint','gold','sky','candy','forest','peach','graphite','sand','violet','lemon','custom'));
alter table public.profiles drop constraint if exists custom_valid;
alter table public.profiles add constraint custom_valid check (jsonb_typeof(custom) = 'object' and pg_column_size(custom) < 400);

create or replace function public.guard_custom() returns trigger language plpgsql as $$
begin
  if new.theme = 'custom' and not new.is_premium then raise exception 'custom themes are premium'; end if;
  return new;
end $$;
drop trigger if exists profiles_guard_custom on public.profiles;
create trigger profiles_guard_custom before insert or update on public.profiles
  for each row execute function public.guard_custom();
