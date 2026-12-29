-- Per-account programmed multipliers for the predictor. These schedules never
-- update the shared game_rounds or game_round_states tables.

create table if not exists public.player_control_schedules (
  player_id uuid primary key references public.profiles(id) on delete cascade,
  schedule_type text not null check (schedule_type in ('duration', 'period')),
  starts_at timestamptz not null,
  start_round_number bigint check (start_round_number is null or start_round_number > 0),
  multipliers jsonb not null,
  duration_hours integer not null check (duration_hours between 1 and 24),
  duration_ends_at timestamptz not null check (duration_ends_at > starts_at),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint player_control_schedules_multipliers_array
    check (case when jsonb_typeof(multipliers) = 'array'
      then jsonb_array_length(multipliers) between 1 and 500
      else false end)
);

alter table public.player_control_schedules enable row level security;
revoke all on table public.player_control_schedules from public, anon, authenticated;
grant select on table public.player_control_schedules to authenticated;
grant all on table public.player_control_schedules to service_role;

drop policy if exists "Players can read their own control schedule" on public.player_control_schedules;
create policy "Players can read their own control schedule"
  on public.player_control_schedules
  for select
  to authenticated
  using (player_id = (select auth.uid()) and public.is_active_account());

create or replace function public.assign_pending_control_schedule_round()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  update public.player_control_schedules
  set start_round_number = new.round_number, updated_at = now()
  where start_round_number is null
    and starts_at <= new.scheduled_start_at;
  return null;
end;
$$;

revoke all on function public.assign_pending_control_schedule_round() from public, anon, authenticated;
drop trigger if exists game_round_states_assign_control_schedule on public.game_round_states;
create trigger game_round_states_assign_control_schedule
  after insert on public.game_round_states
  for each row execute function public.assign_pending_control_schedule_round();

create or replace function public.save_my_control_schedule(
  p_multipliers jsonb,
  p_schedule_type text,
  p_starts_at timestamptz,
  p_ends_at timestamptz
)
returns public.player_control_schedules
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_player uuid := auth.uid();
  v_start_round bigint;
  v_item jsonb;
  v_multiplier numeric;
  v_duration_hours integer;
  v_schedule public.player_control_schedules%rowtype;
begin
  if v_player is null or not public.is_active_account() then
    raise exception 'Active account required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_multipliers) is distinct from 'array' then
    raise exception 'Provide between 1 and 500 multipliers' using errcode = '22023';
  end if;
  if jsonb_array_length(p_multipliers) < 1 or jsonb_array_length(p_multipliers) > 500 then
    raise exception 'Provide between 1 and 500 multipliers' using errcode = '22023';
  end if;
  if p_schedule_type is null or p_schedule_type not in ('duration', 'period')
    or p_starts_at is null or p_ends_at is null
    or p_starts_at < now() - interval '1 minute'
    or p_starts_at > now() + interval '30 days'
    or p_ends_at <= now()
    or p_ends_at <= p_starts_at
    or p_ends_at - p_starts_at > interval '24 hours' then
    raise exception 'Schedule period is invalid; use a window up to 24 hours within the next 30 days' using errcode = '22023';
  end if;
  v_duration_hours := greatest(1, ceil(extract(epoch from (p_ends_at - p_starts_at)) / 3600)::integer);

  for v_item in select value from jsonb_array_elements(p_multipliers) as item(value) loop
    if jsonb_typeof(v_item) <> 'number' then
      raise exception 'Every multiplier must be a number' using errcode = '22023';
    end if;
    v_multiplier := (v_item #>> '{}')::numeric;
    if v_multiplier < 1 or v_multiplier > 100 or v_multiplier <> round(v_multiplier, 2) then
      raise exception 'Multipliers must be between 1.00 and 100.00 with at most two decimals' using errcode = '22023';
    end if;
  end loop;

  select states.round_number into v_start_round
  from public.game_round_states as states
  where states.status = 'waiting'
    and states.scheduled_start_at >= p_starts_at
  order by states.scheduled_start_at, states.round_number
  limit 1;
  if v_start_round is null and p_starts_at <= now() then
    select coalesce(states.next_round_number, states.round_number + 1)
      into v_start_round
    from public.game_round_states as states
    order by states.round_number desc
    limit 1;
    v_start_round := coalesce(v_start_round, 1);
  end if;

  insert into public.player_control_schedules (
    player_id, schedule_type, starts_at, start_round_number, multipliers,
    duration_hours, duration_ends_at, updated_at
  ) values (
    v_player, p_schedule_type, p_starts_at, v_start_round, p_multipliers,
    v_duration_hours, p_ends_at, now()
  )
  on conflict (player_id) do update set
    schedule_type = excluded.schedule_type,
    starts_at = excluded.starts_at,
    start_round_number = excluded.start_round_number,
    multipliers = excluded.multipliers,
    duration_hours = excluded.duration_hours,
    duration_ends_at = excluded.duration_ends_at,
    created_at = now(),
    updated_at = now()
  returning * into v_schedule;

  return v_schedule;
end;
$$;

revoke all on function public.save_my_control_schedule(jsonb, text, timestamptz, timestamptz) from public, anon;
grant execute on function public.save_my_control_schedule(jsonb, text, timestamptz, timestamptz) to authenticated;

create or replace function public.activate_my_control_schedule()
returns public.player_control_schedules
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_schedule public.player_control_schedules%rowtype;
  v_start_round bigint;
begin
  if auth.uid() is null or not public.is_active_account() then
    raise exception 'Active account required' using errcode = '42501';
  end if;

  select * into v_schedule
  from public.player_control_schedules
  where player_id = auth.uid()
  for update;
  if not found or v_schedule.start_round_number is not null or v_schedule.starts_at > now() then
    return v_schedule;
  end if;

  select states.round_number into v_start_round
  from public.game_round_states as states
  where states.scheduled_start_at >= v_schedule.starts_at
  order by states.scheduled_start_at, states.round_number
  limit 1;
  if v_start_round is null then
    select coalesce(states.next_round_number, states.round_number + 1)
      into v_start_round
    from public.game_round_states as states
    order by states.round_number desc
    limit 1;
  end if;
  v_start_round := coalesce(v_start_round, 1);

  update public.player_control_schedules
  set start_round_number = v_start_round, updated_at = now()
  where player_id = auth.uid()
  returning * into v_schedule;
  return v_schedule;
end;
$$;

revoke all on function public.activate_my_control_schedule() from public, anon;
grant execute on function public.activate_my_control_schedule() to authenticated;

create or replace function public.delete_my_control_schedule()
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  delete from public.player_control_schedules
  where player_id = auth.uid() and public.is_active_account();
$$;

revoke all on function public.delete_my_control_schedule() from public, anon;
grant execute on function public.delete_my_control_schedule() to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'player_control_schedules'
  ) then
    alter publication supabase_realtime add table public.player_control_schedules;
  end if;
end;
$$;
