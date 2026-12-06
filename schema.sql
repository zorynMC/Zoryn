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
-- (theme list is set in the v4 block below)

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
  if new.theme = 'custom' and not (new.is_premium or coalesce((select p.is_premium from public.profiles p where p.id = new.id), false)) then raise exception 'custom themes are premium'; end if;
  return new;
end $$;
drop trigger if exists profiles_guard_custom on public.profiles;
create trigger profiles_guard_custom before insert or update on public.profiles
  for each row execute function public.guard_custom();

-- ===== v5: Plus plans (INR), locked premium, ad unlock prototype (safe to run again) =====
alter table public.profiles drop constraint if exists username_reserved;
alter table public.profiles add constraint username_reserved check (username not in (
  'login','signup','edit','reset','admin','api','app','about','help','support','settings',
  'dashboard','privacy','terms','refund','pricing','zoryn','www','mail','static','assets','index','home',
  'explore','contact','blog','status','root','null','undefined'));
alter table public.profiles add column if not exists premium_until timestamptz;
alter table public.profiles add column if not exists premium_plan text;

create or replace function public.is_plus(uid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select p.is_premium or (p.premium_until is not null and p.premium_until > now()) from profiles p where p.id = uid), false)
$$;

-- browsers can no longer change premium fields; only the functions below (and later the payment server) can
create or replace function public.lock_premium() returns trigger language plpgsql as $$
begin
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      new.is_premium := false; new.premium_until := null; new.premium_plan := null;
    else
      new.is_premium := old.is_premium; new.premium_until := old.premium_until; new.premium_plan := old.premium_plan;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists profiles_lock_premium on public.profiles;
create trigger profiles_lock_premium before insert or update on public.profiles
  for each row execute function public.lock_premium();

create or replace function public.guard_custom() returns trigger language plpgsql as $$
begin
  if new.theme = 'custom' and not public.is_plus(new.id) then raise exception 'custom themes are premium'; end if;
  return new;
end $$;

create or replace function public.my_plan() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('plus', public.is_plus(auth.uid()), 'plan', p.premium_plan, 'until', p.premium_until)
  from profiles p where p.id = auth.uid()
$$;

-- TEST MODE ONLY: lets a logged-in user "buy" a pass for free. Replace with the payment server before real money.
create or replace function public.buy_test(p_plan text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  if p_plan not in ('month', 'year', 'lifetime') then raise exception 'bad plan'; end if;
  update profiles set premium_plan = p_plan,
    is_premium = is_premium or p_plan = 'lifetime',
    premium_until = case p_plan
      when 'month' then greatest(coalesce(premium_until, now()), now()) + interval '30 days'
      when 'year' then greatest(coalesce(premium_until, now()), now()) + interval '365 days'
      else premium_until end
  where id = auth.uid();
end $$;

create table if not exists public.ad_unlocks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  until timestamptz not null);
alter table public.ad_unlocks enable row level security;

-- PROTOTYPE: trusts the browser that an ad was watched. Tie to a real ad network later.
create or replace function public.claim_ad_unlock() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  insert into ad_unlocks (user_id, until) values (auth.uid(), now() + interval '30 minutes')
  on conflict (user_id) do update set until = excluded.until;
end $$;

create or replace function public.my_audience() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid();
  plus boolean := public.is_plus(auth.uid());
  ad boolean := exists (select 1 from ad_unlocks where user_id = auth.uid() and until > now());
begin
  if not plus and not ad then raise exception 'locked'; end if;
  return jsonb_build_object(
    'plus', plus,
    'viewers', case when plus then coalesce((select jsonb_agg(u order by u) from (select distinct p.username u from views v join profiles p on p.id = v.viewer_id where v.profile_id = me) s), '[]'::jsonb) else '[]'::jsonb end,
    'others', case when plus then (select count(distinct v.viewer_key) from views v where v.profile_id = me and not exists (select 1 from profiles p where p.id = v.viewer_id)) else 0 end,
    'likers', coalesce((select jsonb_agg(p.username order by p.username) from likes l join profiles p on p.id = l.user_id where l.profile_id = me), '[]'::jsonb));
end $$;

-- ===== v6: reserve names used by site pages (safe to run again) =====
alter table public.profiles drop constraint if exists username_reserved;
alter table public.profiles add constraint username_reserved check (username not in (
  'login','signup','edit','reset','admin','api','app','about','help','support','settings',
  'dashboard','privacy','terms','refund','pricing','guides','zoryn','www','mail','static','assets','index','home',
  'explore','contact','blog','status','root','null','undefined','manifest','sw','sitemap','robots'));

-- ===== v7: Discover + reports (safe to run again) =====
alter table public.profiles add column if not exists discoverable boolean not null default false;
alter table public.profiles add column if not exists discoverable_since timestamptz;
alter table public.profiles add column if not exists hidden boolean not null default false;

create table if not exists public.reports (
  id bigserial primary key,
  profile_id uuid not null references public.profiles(id) on delete cascade,
  reporter uuid references auth.users(id) on delete set null,
  reason text not null check (char_length(reason) <= 300),
  created_at timestamptz not null default now());
alter table public.reports enable row level security;

-- browsers cannot touch premium, discover or hidden fields directly
create or replace function public.lock_premium() returns trigger language plpgsql as $$
begin
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      new.is_premium := false; new.premium_until := null; new.premium_plan := null;
      new.discoverable := false; new.discoverable_since := null; new.hidden := false;
    else
      new.is_premium := old.is_premium; new.premium_until := old.premium_until; new.premium_plan := old.premium_plan;
      new.discoverable := old.discoverable; new.discoverable_since := old.discoverable_since; new.hidden := old.hidden;
    end if;
  end if;
  return new;
end $$;

create or replace function public.set_discoverable(p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
declare p profiles%rowtype;
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  select * into p from profiles where id = auth.uid();
  if not found then raise exception 'add a photo, a bio and a link first'; end if;
  if p_on and (coalesce(p.avatar_url, '') = '' or char_length(coalesce(p.bio, '')) = 0
      or jsonb_typeof(p.links) <> 'array' or jsonb_array_length(p.links) = 0) then
    raise exception 'add a photo, a bio and a link first';
  end if;
  update profiles set discoverable = p_on,
    discoverable_since = case when p_on then coalesce(discoverable_since, now()) else discoverable_since end
  where id = auth.uid();
end $$;

alter table public.profiles add column if not exists is_verified boolean not null default false;
drop function if exists public.discover(text, text, int);
create or replace function public.discover(p_sort text default 'new', p_q text default '', p_limit int default 24)
returns table (username text, display_name text, avatar_url text, likes bigint, is_verified boolean)
language sql stable security definer set search_path = public as $$
  select p.username::text, p.display_name::text, p.avatar_url::text,
         (select count(*) from likes l where l.profile_id = p.id)::bigint, p.is_verified
  from profiles p
  where p.discoverable and not p.hidden
    and coalesce(p.avatar_url, '') <> '' and char_length(coalesce(p.bio, '')) > 0
    and jsonb_typeof(p.links) = 'array' and jsonb_array_length(p.links) > 0
    and (coalesce(p_q, '') = '' or p.username ilike '%' || p_q || '%' or p.display_name ilike '%' || p_q || '%')
  order by case p_sort
      when 'week' then (select count(*) from likes l where l.profile_id = p.id and l.created_at > now() - interval '7 days')
      when 'all' then (select count(*) from likes l where l.profile_id = p.id) end desc nulls last,
    p.discoverable_since desc nulls last
  limit least(greatest(coalesce(p_limit, 24), 1), 60)
$$;

create or replace function public.report_page(p_profile uuid, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'login required'; end if;
  if char_length(coalesce(p_reason, '')) < 3 then raise exception 'reason needed'; end if;
  if (select count(*) from reports where reporter = auth.uid() and created_at > now() - interval '1 day') >= 10 then raise exception 'too many reports'; end if;
  insert into reports (profile_id, reporter, reason) values (p_profile, auth.uid(), left(p_reason, 300));
end $$;

alter table public.profiles drop constraint if exists username_reserved;
alter table public.profiles add constraint username_reserved check (username not in (
  'login','signup','edit','reset','admin','api','app','about','help','support','settings',
  'dashboard','privacy','terms','refund','pricing','guides','discover','zoryn','www','mail','static','assets','index','home',
  'explore','contact','blog','status','root','null','undefined','manifest','sw','sitemap','robots'));

-- ===== v8: verified badge (safe to run again) =====
-- browsers cannot set is_verified; only you can, from the Supabase SQL editor
create or replace function public.lock_verified() returns trigger language plpgsql as $$
begin
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then new.is_verified := false;
    else new.is_verified := old.is_verified; end if;
  end if;
  return new;
end $$;
drop trigger if exists profiles_lock_verified on public.profiles;
create trigger profiles_lock_verified before insert or update on public.profiles
  for each row execute function public.lock_verified();
-- to verify someone:   update public.profiles set is_verified = true  where username = 'name';
-- to remove the badge: update public.profiles set is_verified = false where username = 'name';

-- ===== v9: admin page for the verified badge (safe to run again) =====
create table if not exists public.admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table public.admins enable row level security;   -- no policies: browsers cannot read or change this table

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid())
$$;

create or replace function public.admin_set_verified(p_username text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  update profiles set is_verified = p_on where lower(username) = lower(p_username);
  if not found then raise exception 'no such page'; end if;
end $$;

create or replace function public.admin_list_verified()
returns table (username text, display_name text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  return query select p.username::text, p.display_name::text from profiles p where p.is_verified order by p.username;
end $$;

revoke execute on function public.admin_set_verified(text, boolean) from public, anon;
revoke execute on function public.admin_list_verified() from public, anon;
grant execute on function public.admin_set_verified(text, boolean) to authenticated;
grant execute on function public.admin_list_verified() to authenticated;

-- RUN THIS ONCE to make yourself the admin (change 'yourusername' to YOUR Zoryn username):
--   insert into public.admins (user_id) select id from public.profiles where username = 'yourusername' on conflict do nothing;

-- ===== v10: five badges (safe to run again) =====
create table if not exists public.profile_badges (
  profile_id uuid not null references public.profiles(id) on delete cascade,
  badge text not null check (badge in ('founder','early','creator','verified','trending')),
  granted_at timestamptz not null default now(),
  primary key (profile_id, badge));
alter table public.profile_badges enable row level security;
drop policy if exists "badges are public" on public.profile_badges;
create policy "badges are public" on public.profile_badges for select using (true);   -- nobody can write from the browser

-- all badges of one page: given ones + automatic ones (first 100 pages = early, 1000+ views = trending)
create or replace function public.badges_of(p_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(b order by case b when 'founder' then 1 when 'early' then 2 when 'creator' then 3 when 'verified' then 4 else 5 end), '{}')
  from (
    select badge::text as b from profile_badges where profile_id = p_id
    union select 'verified'::text from profiles where id = p_id and is_verified
    union select 'early'::text from profiles p where p.id = p_id and (select count(*) from profiles x where x.created_at <= p.created_at) <= 100
    union select 'trending'::text where (select count(*) from views where profile_id = p_id) >= 1000
  ) t
$$;

drop function if exists public.discover(text, text, int);
create or replace function public.discover(p_sort text default 'new', p_q text default '', p_limit int default 24)
returns table (username text, display_name text, avatar_url text, likes bigint, is_verified boolean, badges text[])
language sql stable security definer set search_path = public as $$
  select p.username::text, p.display_name::text, p.avatar_url::text,
         (select count(*) from likes l where l.profile_id = p.id)::bigint, p.is_verified, public.badges_of(p.id)
  from profiles p
  where p.discoverable and not p.hidden
    and coalesce(p.avatar_url, '') <> '' and char_length(coalesce(p.bio, '')) > 0
    and jsonb_typeof(p.links) = 'array' and jsonb_array_length(p.links) > 0
    and (coalesce(p_q, '') = '' or p.username ilike '%' || p_q || '%' or p.display_name ilike '%' || p_q || '%')
  order by case p_sort
      when 'week' then (select count(*) from likes l where l.profile_id = p.id and l.created_at > now() - interval '7 days')
      when 'all' then (select count(*) from likes l where l.profile_id = p.id) end desc nulls last,
    p.discoverable_since desc nulls last
  limit least(greatest(coalesce(p_limit, 24), 1), 60)
$$;

create or replace function public.admin_set_badge(p_username text, p_badge text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  if p_badge not in ('founder','early','creator','verified','trending') then raise exception 'bad badge'; end if;
  select id into pid from profiles where lower(username) = lower(p_username);
  if pid is null then raise exception 'no such page'; end if;
  if p_badge = 'founder' and lower(p_username) <> 'sharix' then raise exception 'founder is only for sharix'; end if;
  if p_badge = 'verified' then update profiles set is_verified = p_on where id = pid;
  elsif p_on then insert into profile_badges (profile_id, badge) values (pid, p_badge) on conflict do nothing;
  else delete from profile_badges where profile_id = pid and badge = p_badge; end if;
end $$;

create or replace function public.admin_list_badges()
returns table (username text, display_name text, badges text[])
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  return query
    select p.username::text, p.display_name::text,
           coalesce((select array_agg(b.badge) from profile_badges b where b.profile_id = p.id), '{}'::text[])
             || case when p.is_verified then array['verified']::text[] else '{}'::text[] end
    from profiles p
    where p.is_verified or exists (select 1 from profile_badges b where b.profile_id = p.id)
    order by p.username;
end $$;

revoke execute on function public.admin_set_badge(text, text, boolean) from public, anon;
revoke execute on function public.admin_list_badges() from public, anon;
grant execute on function public.admin_set_badge(text, text, boolean) to authenticated;
grant execute on function public.admin_list_badges() to authenticated;
-- RUN ONCE: give the Founder badge to the owner:
--   insert into public.profile_badges (profile_id, badge) select id, 'founder' from public.profiles where username = 'sharix' on conflict do nothing;

-- ===== v11: Glints shop + push notifications (safe to run again) =====
alter table public.profiles drop constraint if exists username_reserved;
alter table public.profiles add constraint username_reserved check (username not in (
  'login','signup','edit','reset','admin','api','app','about','help','support','settings',
  'dashboard','privacy','terms','refund','pricing','zoryn','www','mail','static','assets','index','home',
  'explore','contact','blog','status','root','null','undefined','discover','guides','shop','notification','notifications'));

create table if not exists public.wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  glints int not null default 0 check (glints >= 0),
  last_daily date, ad_day date, ad_count int not null default 0);
alter table public.wallets enable row level security;      -- no policies: only the functions below touch it

create table if not exists public.shop_items (
  id text primary key, name text not null, kind text not null check (kind in ('frame','name')),
  price int not null check (price >= 0), sort int not null default 0);
alter table public.shop_items enable row level security;
drop policy if exists "shop items are public" on public.shop_items;
create policy "shop items are public" on public.shop_items for select using (true);
insert into public.shop_items (id, name, kind, price, sort) values
  ('frame_gold', 'Gold ring', 'frame', 30, 1), ('frame_neon', 'Neon ring', 'frame', 50, 2),
  ('frame_rainbow', 'Rainbow ring', 'frame', 80, 3), ('frame_fire', 'Fire ring', 'frame', 120, 4),
  ('name_glow', 'Glow name', 'name', 60, 5), ('name_gold', 'Gold name', 'name', 90, 6)
on conflict (id) do update set name = excluded.name, kind = excluded.kind, price = excluded.price, sort = excluded.sort;

create table if not exists public.shop_owned (
  user_id uuid not null references auth.users(id) on delete cascade,
  item text not null references public.shop_items(id),
  equipped boolean not null default false,
  created_at timestamptz not null default now(), primary key (user_id, item));
alter table public.shop_owned enable row level security;

create or replace function public.my_shop() returns jsonb
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); w wallets;
begin
  if uid is null then raise exception 'login'; end if;
  insert into wallets (user_id) values (uid) on conflict do nothing;
  select * into w from wallets where user_id = uid;
  return jsonb_build_object('glints', w.glints,
    'daily_ready', w.last_daily is distinct from current_date,
    'ads_left', greatest(0, 5 - case when w.ad_day = current_date then w.ad_count else 0 end),
    'owned', coalesce((select jsonb_agg(jsonb_build_object('item', item, 'equipped', equipped)) from shop_owned where user_id = uid), '[]'::jsonb));
end $$;

create or replace function public.claim_daily() returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); g int;
begin
  if uid is null then raise exception 'login'; end if;
  insert into wallets (user_id) values (uid) on conflict do nothing;
  update wallets set glints = glints + 10, last_daily = current_date
    where user_id = uid and last_daily is distinct from current_date returning glints into g;
  if not found then raise exception 'already claimed'; end if;
  return g;
end $$;

-- PROTOTYPE: trusts the browser that an ad was watched (max 5 a day). Tie to a real ad network later.
create or replace function public.claim_ad_reward() returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); g int;
begin
  if uid is null then raise exception 'login'; end if;
  insert into wallets (user_id) values (uid) on conflict do nothing;
  update wallets set glints = glints + 5, ad_day = current_date,
      ad_count = case when ad_day = current_date then ad_count + 1 else 1 end
    where user_id = uid and (ad_day is distinct from current_date or ad_count < 5) returning glints into g;
  if not found then raise exception 'limit reached'; end if;
  return g;
end $$;

create or replace function public.buy_item(p_item text) returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); it shop_items; g int;
begin
  if uid is null then raise exception 'login'; end if;
  select * into it from shop_items where id = p_item;
  if not found then raise exception 'no such item'; end if;
  if exists (select 1 from shop_owned where user_id = uid and item = p_item) then raise exception 'already owned'; end if;
  insert into wallets (user_id) values (uid) on conflict do nothing;
  update wallets set glints = glints - it.price where user_id = uid and glints >= it.price returning glints into g;
  if not found then raise exception 'not enough glints'; end if;
  update shop_owned set equipped = false where user_id = uid and item in (select id from shop_items where kind = it.kind);
  insert into shop_owned (user_id, item, equipped) values (uid, p_item, true);
  return g;
end $$;

create or replace function public.equip_item(p_item text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); k text;
begin
  if uid is null then raise exception 'login'; end if;
  if not exists (select 1 from shop_owned where user_id = uid and item = p_item) then raise exception 'not owned'; end if;
  select kind into k from shop_items where id = p_item;
  if p_on then update shop_owned set equipped = false where user_id = uid and item in (select id from shop_items where kind = k); end if;
  update shop_owned set equipped = p_on where user_id = uid and item = p_item;
end $$;

create or replace function public.cosmetics_of(p_id uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(item), '{}') from shop_owned where user_id = p_id and equipped
$$;

revoke execute on function public.my_shop(), public.claim_daily(), public.claim_ad_reward() from public, anon;
revoke execute on function public.buy_item(text), public.equip_item(text, boolean) from public, anon;
grant execute on function public.my_shop(), public.claim_daily(), public.claim_ad_reward() to authenticated;
grant execute on function public.buy_item(text), public.equip_item(text, boolean) to authenticated;

-- push notifications
create table if not exists public.push_config (
  id int primary key default 1 check (id = 1), public_key text not null, private_key text not null, subject text not null);
alter table public.push_config enable row level security;   -- no policies: only the send-push function can read it
create table if not exists public.push_subs (
  endpoint text primary key, p256dh text not null, auth text not null,
  user_id uuid references auth.users(id) on delete set null, created_at timestamptz not null default now());
alter table public.push_subs enable row level security;     -- no policies

create or replace function public.push_public_key() returns text
language sql stable security definer set search_path = public as $$ select public_key from push_config where id = 1 $$;

create or replace function public.save_push_sub(p_endpoint text, p_p256dh text, p_auth text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_endpoint is null or p_endpoint !~ '^https://' or char_length(p_endpoint) > 1000 then raise exception 'bad endpoint'; end if;
  insert into push_subs (endpoint, p256dh, auth, user_id) values (p_endpoint, p_p256dh, p_auth, auth.uid())
  on conflict (endpoint) do update set p256dh = excluded.p256dh, auth = excluded.auth, user_id = coalesce(auth.uid(), push_subs.user_id);
end $$;

create or replace function public.remove_push_sub(p_endpoint text) returns void
language sql security definer set search_path = public as $$ delete from push_subs where endpoint = p_endpoint $$;

create or replace function public.admin_push_count() returns bigint
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  return (select count(*) from push_subs);
end $$;
revoke execute on function public.admin_push_count() from public, anon;
grant execute on function public.admin_push_count() to authenticated;

-- ===== v12: animated avatar decorations + admin grant (safe to run again) =====
insert into public.shop_items (id, name, kind, price, sort) values
  ('frame_orbit', 'Orbit halo', 'frame', 250, 7), ('frame_aura', 'Ember aura', 'frame', 300, 8)
on conflict (id) do update set name = excluded.name, kind = excluded.kind, price = excluded.price, sort = excluded.sort;

create or replace function public.admin_grant_item(p_username text, p_item text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
declare pid uuid; k text;
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  select id into pid from profiles where lower(username) = lower(p_username);
  if pid is null then raise exception 'no such page'; end if;
  select kind into k from shop_items where id = p_item;
  if k is null then raise exception 'bad item'; end if;
  if p_on then
    update shop_owned set equipped = false where user_id = pid and item in (select id from shop_items where kind = k);
    insert into shop_owned (user_id, item, equipped) values (pid, p_item, true)
      on conflict (user_id, item) do update set equipped = true;
  else
    delete from shop_owned where user_id = pid and item = p_item;
  end if;
end $$;

create or replace function public.admin_list_items() returns table (username text, item text, equipped boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'not allowed'; end if;
  return query select p.username::text, o.item, o.equipped
    from shop_owned o join profiles p on p.id = o.user_id order by p.username, o.item;
end $$;

revoke execute on function public.admin_grant_item(text, text, boolean) from public, anon;
revoke execute on function public.admin_list_items() from public, anon;
grant execute on function public.admin_grant_item(text, text, boolean) to authenticated;
grant execute on function public.admin_list_items() to authenticated;

-- ===== v13: leaderboard (safe to run again) =====
create or replace function public.leaderboard(p_metric text default 'likes', p_range text default 'all', p_limit int default 20)
returns table (username text, display_name text, avatar_url text, is_verified boolean, score bigint)
language sql stable security definer set search_path = public as $$
  select t.username, t.display_name, t.avatar_url, t.is_verified, t.score
  from (
    select p.username::text as username, p.display_name::text as display_name, p.avatar_url::text as avatar_url, p.is_verified as is_verified,
      (case p_metric
        when 'views' then (select count(*) from views v where v.profile_id = p.id and (p_range <> 'week' or v.day > current_date - 7))
        when 'taps' then (select count(*) from link_clicks c where c.profile_id = p.id and (p_range <> 'week' or c.day > current_date - 7))
        else (select count(*) from likes l where l.profile_id = p.id and (p_range <> 'week' or l.created_at > now() - interval '7 days'))
      end)::bigint as score
    from profiles p
    where p.discoverable and not p.hidden
      and coalesce(p.avatar_url, '') <> '' and char_length(coalesce(p.bio, '')) > 0
      and jsonb_typeof(p.links) = 'array' and jsonb_array_length(p.links) > 0
  ) t
  where t.score > 0
  order by t.score desc, t.username
  limit least(greatest(coalesce(p_limit, 20), 1), 50)
$$;
grant execute on function public.leaderboard(text, text, int) to anon, authenticated;

-- ===== v14: referrals (safe to run again) =====
create table if not exists public.referrals (
  invitee_id uuid primary key references auth.users(id) on delete cascade,
  inviter_id uuid not null references public.profiles(id) on delete cascade,
  rewarded boolean not null default false,
  created_at timestamptz not null default now());
alter table public.referrals enable row level security;

create or replace function public.claim_referral(p_ref text) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); iid uuid;
begin
  if uid is null then raise exception 'login'; end if;
  select id into iid from profiles where lower(username) = lower(p_ref);
  if iid is null or iid = uid then return; end if;
  if (select created_at from auth.users where id = uid) < now() - interval '2 days' then return; end if;
  insert into referrals (invitee_id, inviter_id) values (uid, iid) on conflict do nothing;
end $$;

create or replace function public.claim_referral_rewards() returns int
language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); n int; k int;
begin
  if uid is null then raise exception 'login'; end if;
  select count(*) into n from referrals r join profiles ip on ip.id = r.invitee_id
    where r.inviter_id = uid and coalesce(ip.avatar_url, '') <> '' and char_length(coalesce(ip.bio, '')) > 0
      and jsonb_typeof(ip.links) = 'array' and jsonb_array_length(ip.links) > 0;
  with upd as (
    update referrals r set rewarded = true
    from profiles ip
    where ip.id = r.invitee_id and r.inviter_id = uid and not r.rewarded
      and coalesce(ip.avatar_url, '') <> '' and char_length(coalesce(ip.bio, '')) > 0
      and jsonb_typeof(ip.links) = 'array' and jsonb_array_length(ip.links) > 0
    returning 1)
  select count(*) into k from upd;
  if k > 0 then
    insert into wallets (user_id) values (uid) on conflict do nothing;
    update wallets set glints = glints + 20 * k where user_id = uid;
  end if;
  if n >= 3 then insert into shop_owned (user_id, item, equipped) values (uid, 'frame_orbit', false) on conflict do nothing; end if;
  if n >= 10 then insert into shop_owned (user_id, item, equipped) values (uid, 'frame_aura', false) on conflict do nothing; end if;
  return n;
end $$;

revoke execute on function public.claim_referral(text) from public, anon;
revoke execute on function public.claim_referral_rewards() from public, anon;
grant execute on function public.claim_referral(text) to authenticated;
grant execute on function public.claim_referral_rewards() to authenticated;
