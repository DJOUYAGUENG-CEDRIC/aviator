-- Historique des manches Aviator.
-- Exécuter ce fichier une seule fois depuis Supabase > SQL Editor.

create table public.game_rounds (
  id bigint generated always as identity primary key,
  status text not null default 'waiting'
    check (status in ('waiting', 'flying', 'crashed')),
  crash_multiplier numeric(10, 2)
    check (crash_multiplier is null or crash_multiplier >= 1.00),
  started_at timestamptz,
  finished_at timestamptz,
  created_at timestamptz not null default now(),
  constraint game_rounds_finished_after_start
    check (finished_at is null or started_at is null or finished_at >= started_at),
  constraint game_rounds_crash_result_when_crashed
    check (status <> 'crashed' or crash_multiplier is not null)
);

create index game_rounds_created_at_desc_idx
  on public.game_rounds (created_at desc);

alter table public.game_rounds enable row level security;

-- Les clients Android peuvent lire l'historique, mais ne peuvent pas fabriquer
-- ou modifier les résultats. Les écritures doivent venir d'un serveur fiable.
grant select on table public.game_rounds to anon, authenticated;

drop policy if exists "Anyone can read game rounds" on public.game_rounds;
create policy "Anyone can read game rounds"
  on public.game_rounds
  for select
  to anon, authenticated
  using (true);

-- Permet à l'application d'écouter les changements Realtime.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'game_rounds'
  ) then
    alter publication supabase_realtime add table public.game_rounds;
  end if;
end
$$;
