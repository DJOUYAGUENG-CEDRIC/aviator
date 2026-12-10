-- Shared server-owned rounds and shared, informational player predictions.
-- Prediction rows are deliberately never consulted when generating a crash result.

create extension if not exists pgcrypto with schema extensions;

alter table public.game_rounds
  add column if not exists scheduled_start_at timestamptz,
  add column if not exists server_seed_private text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.game_rounds'::regclass
      and conname = 'game_rounds_private_seed_format'
  ) then
    alter table public.game_rounds
      add constraint game_rounds_private_seed_format
      check (server_seed_private is null or server_seed_private ~ '^[0-9a-f]{64}$');
  end if;
end;
$$;

create table if not exists public.game_round_states (
  round_id bigint primary key references public.game_rounds(id) on delete cascade,
  round_number bigint not null unique,
  status text not null check (status in ('waiting', 'flying', 'crashed')),
  scheduled_start_at timestamptz not null,
  started_at timestamptz,
  finished_at timestamptz,
  crash_multiplier numeric(10, 2),
  server_seed_hash text,
  server_seed_revealed text,
  updated_at timestamptz not null default now(),
  constraint game_round_states_result_only_after_crash
    check (status = 'crashed' or (crash_multiplier is null and server_seed_revealed is null)),
  constraint game_round_states_revealed_seed_after_crash
    check (server_seed_revealed is null or status = 'crashed')
);

create index if not exists game_round_states_status_updated_idx
  on public.game_round_states (status, updated_at desc);

alter table public.game_round_states enable row level security;
revoke all on table public.game_round_states from public, anon, authenticated;
grant select on table public.game_round_states to authenticated;
grant all on table public.game_round_states to service_role;

drop policy if exists "Active players can read shared round states" on public.game_round_states;
create policy "Active players can read shared round states"
  on public.game_round_states
  for select
  to authenticated
  using (
    exists (
      select 1 from public.profiles
      where id = (select auth.uid()) and status = 'active'
    )
  );

-- The internal table contains the unrevealed result. Clients must only read the
-- redacted realtime mirror in game_round_states.
revoke all on table public.game_rounds from public, anon, authenticated;
grant all on table public.game_rounds to service_role;

insert into public.game_round_states (
  round_id,
  round_number,
  status,
  scheduled_start_at,
  started_at,
  finished_at,
  crash_multiplier,
  server_seed_hash,
  server_seed_revealed
)
select
  rounds.id,
  rounds.round_number,
  rounds.status,
  coalesce(rounds.scheduled_start_at, rounds.started_at, rounds.created_at + interval '5 seconds'),
  rounds.started_at,
  rounds.finished_at,
  case when rounds.status = 'crashed' then rounds.crash_multiplier else null end,
  rounds.server_seed_hash,
  case when rounds.status = 'crashed' then rounds.server_seed_revealed else null end
from public.game_rounds as rounds
on conflict (round_id) do nothing;

create or replace function public.advance_shared_game_round()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_now timestamptz := clock_timestamp();
  v_round public.game_rounds%rowtype;
  v_state public.game_round_states%rowtype;
  v_previous_finished_at timestamptz;
  v_scheduled_start timestamptz;
  v_seed text;
  v_hash text;
  v_roll numeric;
  v_result numeric(10, 2);
  v_crash_at timestamptz;
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles
    where id = auth.uid() and status = 'active'
  ) then
    raise exception 'Active account required' using errcode = '42501';
  end if;

  -- All connected clients may call this idempotent tick; the transaction lock
  -- ensures only one of them advances or creates a round at a time.
  perform pg_advisory_xact_lock(1819910001, 1);
  v_now := clock_timestamp();

  select * into v_round
  from public.game_rounds
  where status in ('waiting', 'flying')
  order by round_number desc
  limit 1
  for update;

  if not found then
    select finished_at into v_previous_finished_at
    from public.game_rounds
    where status = 'crashed'
    order by round_number desc
    limit 1;

    if v_previous_finished_at is null or v_now >= v_previous_finished_at + interval '5 seconds' then
      v_scheduled_start := case
        when v_previous_finished_at is null then v_now + interval '5 seconds'
        else greatest(v_previous_finished_at + interval '5 seconds', v_now)
      end;

      v_seed := encode(extensions.gen_random_bytes(32), 'hex');
      v_hash := encode(extensions.digest(decode(v_seed, 'hex'), 'sha256'), 'hex');
      v_roll := (('x' || substr(v_seed, 1, 13))::bit(52)::bigint)::numeric
        / 4503599627370496::numeric;
      -- 1% house edge, cap at 100x, and round down to cents.
      v_result := least(100::numeric, greatest(1::numeric, floor((0.99 / (1 - v_roll)) * 100) / 100));

      insert into public.game_rounds (
        status,
        crash_multiplier,
        scheduled_start_at,
        server_seed_hash,
        server_seed_private,
        fairness_algorithm
      ) values (
        'waiting',
        v_result,
        v_scheduled_start,
        v_hash,
        v_seed,
        'v1'
      ) returning * into v_round;

      insert into public.game_round_states (
        round_id,
        round_number,
        status,
        scheduled_start_at,
        server_seed_hash
      ) values (
        v_round.id,
        v_round.round_number,
        'waiting',
        v_scheduled_start,
        v_hash
      );
    end if;
  end if;

  if v_round.id is not null and v_round.status = 'waiting'
    and v_now >= coalesce(v_round.scheduled_start_at, v_round.created_at + interval '5 seconds') then
    v_scheduled_start := coalesce(v_round.scheduled_start_at, v_round.created_at + interval '5 seconds');
    update public.game_rounds
      set status = 'flying', started_at = v_scheduled_start
      where id = v_round.id
      returning * into v_round;

    update public.game_round_states
      set status = 'flying', started_at = v_scheduled_start, updated_at = v_now
      where round_id = v_round.id;

    update public.game_bets
      set status = 'active'
      where round_id = v_round.id and status = 'pending';
  end if;

  if v_round.id is not null and v_round.status = 'flying' then
    v_crash_at := v_round.started_at
      + make_interval(secs => (ln(v_round.crash_multiplier::double precision) / 0.082)::double precision);
    if v_now >= v_crash_at then
      update public.game_rounds
        set status = 'crashed',
            finished_at = v_crash_at,
            server_seed_revealed = server_seed_private
        where id = v_round.id
        returning * into v_round;

      update public.game_round_states
        set status = 'crashed',
            finished_at = v_crash_at,
            crash_multiplier = v_round.crash_multiplier,
            server_seed_revealed = v_round.server_seed_revealed,
            updated_at = v_now
        where round_id = v_round.id;

      update public.game_bets
        set status = 'lost', resolved_at = v_crash_at
        where round_id = v_round.id and status = 'active';

      update public.round_predictions
        set matched_round_id = v_round.id, scored_at = v_crash_at
        where matched_round_id is null
          and slot_start <= v_round.started_at
          and slot_end > v_round.started_at;
    end if;
  end if;

  select * into v_state
  from public.game_round_states
  order by round_number desc
  limit 1;

  if v_state.round_id is null then
    return null;
  end if;

  return jsonb_build_object(
    'round_id', v_state.round_id,
    'round_number', v_state.round_number,
    'status', v_state.status,
    'scheduled_start_at', v_state.scheduled_start_at,
    'started_at', v_state.started_at,
    'finished_at', v_state.finished_at,
    'crash_multiplier', v_state.crash_multiplier,
    'server_seed_hash', v_state.server_seed_hash,
    'server_seed_revealed', v_state.server_seed_revealed,
    'server_now', v_now
  );
end;
$$;

revoke all on function public.advance_shared_game_round() from public, anon;
grant execute on function public.advance_shared_game_round() to authenticated;

create or replace function public.validate_shared_round_cashout(
  p_round_id bigint,
  p_target_multiplier numeric default null
)
returns numeric
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_round public.game_rounds%rowtype;
  v_now timestamptz := clock_timestamp();
  v_crash_at timestamptz;
  v_current numeric(10, 2);
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles
    where id = auth.uid() and status = 'active'
  ) then
    raise exception 'Active account required' using errcode = '42501';
  end if;

  select * into v_round
  from public.game_rounds
  where id = p_round_id and status = 'flying'
  for share;
  if not found or v_round.started_at is null then
    return null;
  end if;

  v_crash_at := v_round.started_at
    + make_interval(secs => (ln(v_round.crash_multiplier::double precision) / 0.082)::double precision);
  if v_now >= v_crash_at then
    return null;
  end if;

  v_current := floor(exp(0.082 * extract(epoch from (v_now - v_round.started_at))) * 100) / 100;
  if p_target_multiplier is null then
    return v_current;
  end if;
  if p_target_multiplier < 1 or p_target_multiplier > v_current
    or p_target_multiplier >= v_round.crash_multiplier then
    return null;
  end if;
  return p_target_multiplier;
end;
$$;

revoke all on function public.validate_shared_round_cashout(bigint, numeric) from public, anon;
grant execute on function public.validate_shared_round_cashout(bigint, numeric) to authenticated;

create or replace function public.replace_my_future_round_predictions(p_items jsonb)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_player uuid := auth.uid();
  v_item jsonb;
  v_start timestamptz;
  v_end timestamptz;
  v_multiplier numeric(10, 2);
  v_count integer := 0;
begin
  if v_player is null or not exists (
    select 1 from public.profiles
    where id = v_player and status = 'active'
  ) then
    raise exception 'Active account required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1
    or jsonb_array_length(p_items) > 500 then
    raise exception 'Provide between 1 and 500 forecasts' using errcode = '22023';
  end if;

  -- Validate every row before deleting the player's previous future schedule.
  for v_item in select value from jsonb_array_elements(p_items) as item(value) loop
    v_start := (v_item ->> 'slot_start')::timestamptz;
    v_end := (v_item ->> 'slot_end')::timestamptz;
    v_multiplier := (v_item ->> 'predicted_multiplier')::numeric;
    if v_start <= now() or v_start > now() + interval '30 days'
      or v_end <= v_start or v_end > v_start + interval '24 hours'
      or v_multiplier < 1 or v_multiplier > 100 then
      raise exception 'Forecast window or multiplier is out of range' using errcode = '22023';
    end if;
  end loop;

  delete from public.round_predictions
  where player_id = v_player
    and slot_start > now()
    and matched_round_id is null;

  for v_item in select value from jsonb_array_elements(p_items) as item(value) loop
    insert into public.round_predictions (
      player_id,
      slot_start,
      slot_end,
      predicted_multiplier
    ) values (
      v_player,
      (v_item ->> 'slot_start')::timestamptz,
      (v_item ->> 'slot_end')::timestamptz,
      (v_item ->> 'predicted_multiplier')::numeric
    );
    v_count := v_count + 1;
  end loop;

  return jsonb_build_object('saved', v_count);
end;
$$;

revoke all on function public.replace_my_future_round_predictions(jsonb) from public, anon;
grant execute on function public.replace_my_future_round_predictions(jsonb) to authenticated;

drop policy if exists "Active players can read shared predictions" on public.round_predictions;
create policy "Active players can read shared predictions"
  on public.round_predictions
  for select
  to authenticated
  using (
    exists (
      select 1 from public.profiles
      where id = (select auth.uid()) and status = 'active'
    )
  );

-- Bound database growth: keep the 100 most recent completed rounds, remove
-- their dependent mock bet/prediction records when pruned, and expire forecasts
-- after 30 days. The existing pg_cron job runs this function every five minutes.
create index if not exists round_predictions_slot_end_idx
  on public.round_predictions (slot_end);

create or replace function public.cleanup_game_rounds()
returns bigint
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_prune_round_ids bigint[];
  v_deleted_rounds bigint := 0;
begin
  with candidates as (
    select ranked.id
    from (
      select rounds.id,
        row_number() over (order by rounds.round_number desc) as round_rank
      from public.game_rounds as rounds
      where rounds.status = 'crashed'
    ) as ranked
    where ranked.round_rank > 100

    union

    select rounds.id
    from public.game_rounds as rounds
    where rounds.status in ('waiting', 'flying')
      and rounds.created_at < now() - interval '2 hours'
  ), batch as (
    select candidates.id
    from candidates
    order by candidates.id
    limit 1000
  )
  select coalesce(array_agg(prunable.id), array[]::bigint[])
    into v_prune_round_ids
  from batch as prunable;

  delete from public.round_predictions
  where slot_end < now() - interval '30 days'
    or matched_round_id = any(v_prune_round_ids);

  delete from public.game_bets
  where round_id = any(v_prune_round_ids);

  delete from public.game_rounds
  where id = any(v_prune_round_ids);
  get diagnostics v_deleted_rounds = row_count;

  return v_deleted_rounds;
end;
$$;

revoke all on function public.cleanup_game_rounds() from public, anon, authenticated;
grant execute on function public.cleanup_game_rounds() to postgres;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'game_round_states'
  ) then
    alter publication supabase_realtime add table public.game_round_states;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'round_predictions'
  ) then
    alter publication supabase_realtime add table public.round_predictions;
  end if;
end;
$$;
