-- Centralized round data, server-owned bets, and player predictions.
-- Predictions are informational: the round engine must never use them as the
-- crash result. Only a trusted server may write round results and bets.

alter table public.game_rounds
  add column round_number bigint generated always as identity,
  add column server_seed_hash text,
  add column server_seed_revealed text,
  add column fairness_algorithm text not null default 'v1';

create unique index game_rounds_round_number_uidx
  on public.game_rounds (round_number);

alter table public.game_rounds
  add constraint game_rounds_seed_hash_format
    check (server_seed_hash is null or server_seed_hash ~ '^[0-9a-f]{64}$'),
  add constraint game_rounds_seed_revealed_after_finish
    check (server_seed_revealed is null or status = 'crashed');

-- Players may read settled/current rounds after authenticating. Client writes
-- remain disabled; the central game service writes through the service role.
revoke all on table public.game_rounds from public, anon, authenticated;
grant select on table public.game_rounds to authenticated;
grant all on table public.game_rounds to service_role;

drop policy if exists "Anyone can read game rounds" on public.game_rounds;
drop policy if exists "Authenticated players can read game rounds" on public.game_rounds;
create policy "Authenticated players can read game rounds"
  on public.game_rounds
  for select
  to authenticated
  using (
    exists (
      select 1
      from public.profiles
      where id = (select auth.uid())
        and status = 'active'
    )
  );

create table public.game_bets (
  id bigint generated always as identity primary key,
  round_id bigint not null references public.game_rounds(id) on delete restrict,
  player_id uuid not null references public.profiles(id) on delete restrict,
  stake numeric(18, 2) not null check (stake > 0),
  currency text not null default 'XAF' check (currency = 'XAF'),
  status text not null default 'pending'
    check (status in ('pending', 'active', 'cashed_out', 'lost', 'cancelled')),
  auto_cashout_multiplier numeric(10, 2)
    check (auto_cashout_multiplier is null or auto_cashout_multiplier >= 1.00),
  cashout_multiplier numeric(10, 2)
    check (cashout_multiplier is null or cashout_multiplier >= 1.00),
  payout numeric(18, 2) not null default 0 check (payout >= 0),
  placed_at timestamptz not null default now(),
  cashout_at timestamptz,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  constraint game_bets_cashout_fields_match_status
    check (
      status <> 'cashed_out'
      or (
        cashout_multiplier is not null
        and cashout_at is not null
        and resolved_at is not null
        and payout >= stake
      )
    ),
  constraint game_bets_pending_payout_is_zero
    check (status = 'cashed_out' or payout = 0)
);

create index game_bets_round_status_idx
  on public.game_bets (round_id, status);

create index game_bets_player_created_idx
  on public.game_bets (player_id, created_at desc);

alter table public.game_bets enable row level security;
revoke all on table public.game_bets from public, anon, authenticated;
grant select on table public.game_bets to authenticated;
grant all on table public.game_bets to service_role;

create policy "Players can read their own bets"
  on public.game_bets
  for select
  to authenticated
  using (player_id = (select auth.uid()));

create policy "Admins can read all bets"
  on public.game_bets
  for select
  to authenticated
  using (public.is_active_admin());

create table public.round_predictions (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.profiles(id) on delete restrict,
  slot_start timestamptz not null,
  slot_end timestamptz not null,
  predicted_multiplier numeric(10, 2) not null
    check (predicted_multiplier >= 1.00),
  matched_round_id bigint references public.game_rounds(id) on delete restrict,
  scored_at timestamptz,
  submitted_at timestamptz not null default now(),
  constraint round_predictions_valid_window
    check (slot_end > slot_start and slot_end <= slot_start + interval '24 hours'),
  constraint round_predictions_unique_player_window
    unique (player_id, slot_start, slot_end)
);

create index round_predictions_window_idx
  on public.round_predictions (slot_start, slot_end);

create index round_predictions_player_submitted_idx
  on public.round_predictions (player_id, submitted_at desc);

alter table public.round_predictions enable row level security;
revoke all on table public.round_predictions from public, anon, authenticated;
grant select on table public.round_predictions to authenticated;
grant insert (player_id, slot_start, slot_end, predicted_multiplier)
  on table public.round_predictions to authenticated;
grant update (slot_start, slot_end, predicted_multiplier)
  on table public.round_predictions to authenticated;
grant delete on table public.round_predictions to authenticated;
grant all on table public.round_predictions to service_role;
grant usage, select on all sequences in schema public to service_role;

create policy "Players can read their own predictions"
  on public.round_predictions
  for select
  to authenticated
  using (player_id = (select auth.uid()));

create policy "Admins can read all predictions"
  on public.round_predictions
  for select
  to authenticated
  using (public.is_active_admin());

create policy "Players can submit future predictions"
  on public.round_predictions
  for insert
  to authenticated
  with check (
    player_id = (select auth.uid())
    and slot_start > now()
    and slot_start <= now() + interval '30 days'
    and exists (
      select 1
      from public.profiles
      where id = (select auth.uid())
        and status = 'active'
    )
  );

create policy "Players can edit their future predictions"
  on public.round_predictions
  for update
  to authenticated
  using (
    player_id = (select auth.uid())
    and slot_start > now()
  )
  with check (
    player_id = (select auth.uid())
    and slot_start > now()
    and slot_start <= now() + interval '30 days'
    and exists (
      select 1
      from public.profiles
      where id = (select auth.uid())
        and status = 'active'
    )
  );

create policy "Players can withdraw their future predictions"
  on public.round_predictions
  for delete
  to authenticated
  using (
    player_id = (select auth.uid())
    and slot_start > now()
  );

-- Keep completed outcomes for verification and bet reconciliation. Only stale
-- unfinished rounds with no associated bet may be removed by the existing job.
create or replace function public.cleanup_game_rounds()
returns bigint
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  deleted_count bigint;
begin
  with stale_unbet_rounds as (
    select rounds.id
    from public.game_rounds as rounds
    where rounds.status in ('waiting', 'flying')
      and rounds.created_at < now() - interval '2 hours'
      and not exists (
        select 1
        from public.game_bets as bets
        where bets.round_id = rounds.id
      )
    order by rounds.id
    limit 1000
  )
  delete from public.game_rounds as rounds
  using stale_unbet_rounds
  where rounds.id = stale_unbet_rounds.id;

  get diagnostics deleted_count = row_count;
  return deleted_count;
end;
$$;

revoke all on function public.cleanup_game_rounds() from public, anon, authenticated;
grant execute on function public.cleanup_game_rounds() to postgres;
