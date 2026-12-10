-- Publish the exact result reserved for the next shared server round.
-- The active round's result remains hidden until it crashes.

alter table public.game_rounds
  add column if not exists next_round_number bigint,
  add column if not exists next_round_multiplier numeric(10, 2),
  add column if not exists next_server_seed_private text,
  add column if not exists next_server_seed_hash text;

alter table public.game_round_states
  add column if not exists next_round_number bigint,
  add column if not exists next_round_multiplier numeric(10, 2);

-- The predictor has no login and performs no writes. Its only database access
-- is a public read of the shared round mirror, including the chosen preview.
revoke all on table public.game_round_states from anon;
grant select on table public.game_round_states to anon;
drop policy if exists "Public can read shared round previews" on public.game_round_states;
create policy "Public can read shared round previews"
  on public.game_round_states
  for select
  to anon
  using (true);

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.game_rounds'::regclass
      and conname = 'game_rounds_next_server_seed_format'
  ) then
    alter table public.game_rounds
      add constraint game_rounds_next_server_seed_format
      check (
        (next_server_seed_private is null or next_server_seed_private ~ '^[0-9a-f]{64}$')
        and (next_server_seed_hash is null or next_server_seed_hash ~ '^[0-9a-f]{64}$')
      );
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.game_rounds'::regclass
      and conname = 'game_rounds_next_outcome_complete'
  ) then
    alter table public.game_rounds
      add constraint game_rounds_next_outcome_complete
      check (
        (next_round_number is null and next_round_multiplier is null
          and next_server_seed_private is null and next_server_seed_hash is null)
        or (next_round_number > round_number
          and next_round_multiplier between 1 and 100
          and next_server_seed_private is not null
          and next_server_seed_hash is not null)
      );
  end if;

  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.game_round_states'::regclass
      and conname = 'game_round_states_next_preview_complete'
  ) then
    alter table public.game_round_states
      add constraint game_round_states_next_preview_complete
      check (
        (next_round_number is null and next_round_multiplier is null)
        or (next_round_number > round_number
          and next_round_multiplier between 1 and 100)
      );
  end if;
end;
$$;

-- Retire the former player-authored prediction schedule and its write RPC.
drop policy if exists "Players can read their own predictions" on public.round_predictions;
drop policy if exists "Admins can read all predictions" on public.round_predictions;
drop policy if exists "Players can submit future predictions" on public.round_predictions;
drop policy if exists "Players can edit their future predictions" on public.round_predictions;
drop policy if exists "Players can withdraw their future predictions" on public.round_predictions;
drop policy if exists "Active players can read shared predictions" on public.round_predictions;
revoke all on table public.round_predictions from public, anon, authenticated;
drop function if exists public.replace_my_future_round_predictions(jsonb);

create or replace function public.prepare_server_round_preview()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, extensions
as $$
declare
  v_previous public.game_rounds%rowtype;
  v_seed text;
  v_hash text;
  v_roll numeric;
begin
  if tg_op = 'INSERT' then
    select * into v_previous
    from public.game_rounds
    where status = 'crashed'
      and round_number < new.round_number
    order by round_number desc
    limit 1;

    -- The result and fairness seed reserved by the previous round become the
    -- actual result of this round. Both are generated together on the server.
    if found and v_previous.next_round_multiplier is not null
      and v_previous.next_server_seed_private is not null
      and v_previous.next_server_seed_hash is not null then
      -- Identity sequences can have gaps after rolled-back inserts. Correct
      -- the public round label to the actual identity while consuming the
      -- reserved outcome regardless of that gap.
      if v_previous.next_round_number is distinct from new.round_number then
        update public.game_rounds
        set next_round_number = new.round_number
        where id = v_previous.id;
      end if;
      new.crash_multiplier := v_previous.next_round_multiplier;
      new.server_seed_private := v_previous.next_server_seed_private;
      new.server_seed_hash := v_previous.next_server_seed_hash;
    end if;
  end if;

  -- Create a complete preview on new rows and repair any incomplete legacy row.
  if new.next_round_number is null
    or new.next_round_multiplier is null
    or new.next_server_seed_private is null
    or new.next_server_seed_hash is null then
    v_seed := encode(extensions.gen_random_bytes(32), 'hex');
    v_hash := encode(extensions.digest(decode(v_seed, 'hex'), 'sha256'), 'hex');
    v_roll := (('x' || substr(v_seed, 1, 13))::bit(52)::bigint)::numeric
      / 4503599627370496::numeric;

    new.next_round_number := new.round_number + 1;
    new.next_round_multiplier := least(
      100::numeric,
      greatest(1::numeric, floor((0.99 / (1 - v_roll)) * 100) / 100)
    );
    new.next_server_seed_private := v_seed;
    new.next_server_seed_hash := v_hash;
  end if;

  return new;
end;
$$;

revoke all on function public.prepare_server_round_preview() from public, anon, authenticated;

create or replace function public.sync_server_round_preview()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.next_round_number is distinct from old.next_round_number
    or new.next_round_multiplier is distinct from old.next_round_multiplier then
    update public.game_round_states
    set next_round_number = new.next_round_number,
        next_round_multiplier = new.next_round_multiplier,
        updated_at = now()
    where round_id = new.id;
  end if;
  return null;
end;
$$;

revoke all on function public.sync_server_round_preview() from public, anon, authenticated;

create or replace function public.copy_preview_to_round_state()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  select rounds.next_round_number, rounds.next_round_multiplier
    into new.next_round_number, new.next_round_multiplier
  from public.game_rounds as rounds
  where rounds.id = new.round_id;
  return new;
end;
$$;

revoke all on function public.copy_preview_to_round_state() from public, anon, authenticated;

drop trigger if exists game_rounds_prepare_preview_on_insert on public.game_rounds;
create trigger game_rounds_prepare_preview_on_insert
  before insert on public.game_rounds
  for each row execute function public.prepare_server_round_preview();

drop trigger if exists game_rounds_prepare_preview_on_state_change on public.game_rounds;
create trigger game_rounds_prepare_preview_on_state_change
  before update of status on public.game_rounds
  for each row execute function public.prepare_server_round_preview();

drop trigger if exists game_rounds_sync_preview_to_public_state on public.game_rounds;
create trigger game_rounds_sync_preview_to_public_state
  after update on public.game_rounds
  for each row execute function public.sync_server_round_preview();

drop trigger if exists game_round_states_copy_server_preview on public.game_round_states;
create trigger game_round_states_copy_server_preview
  before insert on public.game_round_states
  for each row execute function public.copy_preview_to_round_state();

-- Backfill legacy/current rounds with a matching seed, hash, and multiplier.
-- The calculation matches advance_shared_game_round() in the previous migration.
do $$
declare
  v_round record;
  v_seed text;
  v_hash text;
  v_roll numeric;
  v_multiplier numeric(10, 2);
begin
  for v_round in
    select id, round_number
    from public.game_rounds
    where next_round_number is null
      or next_round_multiplier is null
      or next_server_seed_private is null
      or next_server_seed_hash is null
    order by round_number
  loop
    v_seed := encode(extensions.gen_random_bytes(32), 'hex');
    v_hash := encode(extensions.digest(decode(v_seed, 'hex'), 'sha256'), 'hex');
    v_roll := (('x' || substr(v_seed, 1, 13))::bit(52)::bigint)::numeric
      / 4503599627370496::numeric;
    v_multiplier := least(
      100::numeric,
      greatest(1::numeric, floor((0.99 / (1 - v_roll)) * 100) / 100)
    );

    update public.game_rounds
    set next_round_number = v_round.round_number + 1,
        next_round_multiplier = v_multiplier,
        next_server_seed_private = v_seed,
        next_server_seed_hash = v_hash
    where id = v_round.id;
  end loop;
end;
$$;

-- Ensure the read-only mirror contains the generated preview for every round.
update public.game_round_states as states
set next_round_number = rounds.next_round_number,
    next_round_multiplier = rounds.next_round_multiplier,
    updated_at = now()
from public.game_rounds as rounds
where states.round_id = rounds.id
  and (states.next_round_number is distinct from rounds.next_round_number
    or states.next_round_multiplier is distinct from rounds.next_round_multiplier);
