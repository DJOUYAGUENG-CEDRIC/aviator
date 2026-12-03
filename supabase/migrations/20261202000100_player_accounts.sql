-- Player identities are tied to Supabase Auth. Credentials are provisioned by
-- the administrator through a trusted server using the service role.

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null,
  display_name text not null default 'Joueur',
  role text not null default 'player'
    check (role in ('player', 'admin')),
  status text not null default 'active'
    check (status in ('active', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_username_length
    check (char_length(username) between 3 and 32),
  constraint profiles_display_name_length
    check (char_length(display_name) between 1 and 50)
);

create unique index profiles_username_lower_uidx
  on public.profiles (lower(username));

create or replace function public.set_profile_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

revoke all on function public.set_profile_updated_at() from public, anon, authenticated;

create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function public.set_profile_updated_at();

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  requested_username text;
  requested_display_name text;
begin
  requested_username := left(
    coalesce(
      nullif(btrim(new.raw_user_meta_data ->> 'username'), ''),
      'joueur_' || left(replace(new.id::text, '-', ''), 12)
    ),
    32
  );
  requested_display_name := left(
    coalesce(
      nullif(btrim(new.raw_user_meta_data ->> 'display_name'), ''),
      'Joueur'
    ),
    50
  );

  insert into public.profiles (id, username, display_name)
  values (new.id, requested_username, requested_display_name)
  on conflict (id) do nothing;

  return new;
end;
$$;

revoke all on function public.handle_new_auth_user() from public, anon, authenticated;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

-- Backfill users that existed before this migration.
insert into public.profiles (id, username, display_name)
select
  users.id,
  'joueur_' || left(replace(users.id::text, '-', ''), 12),
  coalesce(nullif(left(btrim(users.raw_user_meta_data ->> 'display_name'), 50), ''), 'Joueur')
from auth.users as users
on conflict (id) do nothing;

create or replace function public.is_active_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and role = 'admin'
      and status = 'active'
  );
$$;

revoke all on function public.is_active_admin() from public, anon;
grant execute on function public.is_active_admin() to authenticated;

alter table public.profiles enable row level security;
revoke all on table public.profiles from public, anon, authenticated;
grant select on table public.profiles to authenticated;
grant update (display_name) on table public.profiles to authenticated;
grant all on table public.profiles to service_role;
grant usage, select on all sequences in schema public to service_role;

drop policy if exists "Players can read their own profile" on public.profiles;
create policy "Players can read their own profile"
  on public.profiles
  for select
  to authenticated
  using (id = (select auth.uid()));

drop policy if exists "Admins can read all profiles" on public.profiles;
create policy "Admins can read all profiles"
  on public.profiles
  for select
  to authenticated
  using (public.is_active_admin());

drop policy if exists "Players can update their display name" on public.profiles;
create policy "Players can update their display name"
  on public.profiles
  for update
  to authenticated
  using (id = (select auth.uid()) and status = 'active')
  with check (id = (select auth.uid()) and status = 'active');
