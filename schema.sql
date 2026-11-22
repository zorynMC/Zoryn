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
