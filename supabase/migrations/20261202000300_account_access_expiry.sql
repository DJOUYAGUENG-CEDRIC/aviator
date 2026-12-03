-- Optional account expiry. NULL means no automatic expiry; administrators
-- set or extend this timestamp through a trusted server operation.

alter table public.profiles
  add column access_expires_at timestamptz;

comment on column public.profiles.access_expires_at is
  'Access ends at this UTC timestamp; NULL means no scheduled expiry.';

create or replace function public.is_active_account()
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
      and status = 'active'
      and (access_expires_at is null or access_expires_at > now())
  );
$$;

create or replace function public.is_active_player()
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
      and role = 'player'
      and status = 'active'
      and (access_expires_at is null or access_expires_at > now())
  );
$$;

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
      and (access_expires_at is null or access_expires_at > now())
  );
$$;

revoke all on function public.is_active_account() from public, anon;
revoke all on function public.is_active_player() from public, anon;
revoke all on function public.is_active_admin() from public, anon;
grant execute on function public.is_active_account() to authenticated;
grant execute on function public.is_active_player() to authenticated;
grant execute on function public.is_active_admin() to authenticated;

drop policy if exists "Players can update their display name" on public.profiles;
create policy "Players can update their display name"
  on public.profiles
  for update
  to authenticated
  using (id = (select auth.uid()) and public.is_active_account())
  with check (id = (select auth.uid()) and public.is_active_account());

drop policy if exists "Authenticated players can read game rounds" on public.game_rounds;
create policy "Authenticated players can read game rounds"
  on public.game_rounds
  for select
  to authenticated
  using (public.is_active_account());

drop policy if exists "Players can read their own bets" on public.game_bets;
create policy "Players can read their own bets"
  on public.game_bets
  for select
  to authenticated
  using (player_id = (select auth.uid()) and public.is_active_account());

drop policy if exists "Admins can read all bets" on public.game_bets;
create policy "Admins can read all bets"
  on public.game_bets
  for select
  to authenticated
  using (public.is_active_admin());

drop policy if exists "Players can read their own predictions" on public.round_predictions;
create policy "Players can read their own predictions"
  on public.round_predictions
  for select
  to authenticated
  using (player_id = (select auth.uid()) and public.is_active_account());

drop policy if exists "Admins can read all predictions" on public.round_predictions;
create policy "Admins can read all predictions"
  on public.round_predictions
  for select
  to authenticated
  using (public.is_active_admin());

drop policy if exists "Players can submit future predictions" on public.round_predictions;
create policy "Players can submit future predictions"
  on public.round_predictions
  for insert
  to authenticated
  with check (
    player_id = (select auth.uid())
    and public.is_active_player()
    and slot_start > now()
    and slot_start <= now() + interval '30 days'
  );

drop policy if exists "Players can edit their future predictions" on public.round_predictions;
create policy "Players can edit their future predictions"
  on public.round_predictions
  for update
  to authenticated
  using (
    player_id = (select auth.uid())
    and public.is_active_player()
    and slot_start > now()
  )
  with check (
    player_id = (select auth.uid())
    and public.is_active_player()
    and slot_start > now()
    and slot_start <= now() + interval '30 days'
  );

drop policy if exists "Players can withdraw their future predictions" on public.round_predictions;
create policy "Players can withdraw their future predictions"
  on public.round_predictions
  for delete
  to authenticated
  using (
    player_id = (select auth.uid())
    and public.is_active_player()
    and slot_start > now()
  );
