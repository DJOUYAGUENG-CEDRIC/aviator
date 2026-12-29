-- Limit the number of distinct installations that can use a player account.

alter table public.profiles
  add column if not exists max_devices integer not null default 2;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.profiles'::regclass
      and conname = 'profiles_max_devices_range'
  ) then
    alter table public.profiles
      add constraint profiles_max_devices_range check (max_devices between 1 and 10);
  end if;
end;
$$;

comment on column public.profiles.max_devices is
  'Maximum number of registered app/browser installations allowed for this account.';

create table if not exists public.account_devices (
  player_id uuid not null references public.profiles(id) on delete cascade,
  device_id text not null,
  device_label text not null default 'Appareil',
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  primary key (player_id, device_id),
  constraint account_devices_id_format check (device_id ~ '^[a-zA-Z0-9_-]{20,80}$'),
  constraint account_devices_label_length check (char_length(device_label) between 1 and 80)
);

create index if not exists account_devices_player_last_seen_idx
  on public.account_devices (player_id, last_seen_at desc);

alter table public.account_devices enable row level security;
revoke all on table public.account_devices from public, anon, authenticated;
grant all on table public.account_devices to service_role;

create or replace function public.register_my_device(
  p_device_id text,
  p_device_label text default 'Appareil'
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_player uuid := auth.uid();
  v_role text;
  v_limit integer;
  v_count integer;
  v_rank integer;
  v_first_seen timestamptz;
  v_label text := left(coalesce(nullif(btrim(p_device_label), ''), 'Appareil'), 80);
begin
  if v_player is null or not public.is_active_account() then
    raise exception 'Active account required' using errcode = '42501';
  end if;
  if p_device_id is null or p_device_id !~ '^[a-zA-Z0-9_-]{20,80}$' then
    raise exception 'Invalid device identifier' using errcode = '22023';
  end if;

  select profiles.role, profiles.max_devices
    into v_role, v_limit
  from public.profiles
  where profiles.id = v_player and profiles.status = 'active';
  if v_role = 'admin' then
    return jsonb_build_object('allowed', true, 'unlimited', true);
  end if;

  -- Serialize simultaneous logins so two new devices cannot both take the
  -- final available slot.
  perform pg_advisory_xact_lock(hashtextextended(v_player::text, 491027));

  select devices.first_seen_at into v_first_seen
  from public.account_devices as devices
  where devices.player_id = v_player and devices.device_id = p_device_id;
  if found then
    select count(*)::integer into v_rank
    from public.account_devices as devices
    where devices.player_id = v_player
      and (devices.first_seen_at, devices.device_id) <= (v_first_seen, p_device_id);
    if v_rank > v_limit then
      select count(*)::integer into v_count
      from public.account_devices where player_id = v_player;
      raise exception 'DEVICE_LIMIT_REACHED: ce compte est déjà associé à % appareils sur % autorisés.', v_count, v_limit
        using errcode = 'P0001';
    end if;
    update public.account_devices
    set device_label = v_label, last_seen_at = now()
    where player_id = v_player and device_id = p_device_id;
    select count(*)::integer into v_count
    from public.account_devices where player_id = v_player;
    return jsonb_build_object('allowed', true, 'registered', v_count, 'limit', v_limit);
  end if;

  select count(*)::integer into v_count
  from public.account_devices where player_id = v_player;
  if v_count >= v_limit then
    raise exception 'DEVICE_LIMIT_REACHED: ce compte est déjà associé à % appareils sur % autorisés.', v_count, v_limit
      using errcode = 'P0001';
  end if;

  insert into public.account_devices (player_id, device_id, device_label)
  values (v_player, p_device_id, v_label);
  return jsonb_build_object('allowed', true, 'registered', v_count + 1, 'limit', v_limit);
end;
$$;

revoke all on function public.register_my_device(text, text) from public, anon;
grant execute on function public.register_my_device(text, text) to authenticated;

create or replace function public.unregister_my_device(p_device_id text)
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  delete from public.account_devices
  where player_id = auth.uid() and device_id = p_device_id;
$$;

revoke all on function public.unregister_my_device(text) from public, anon;
grant execute on function public.unregister_my_device(text) to authenticated;
