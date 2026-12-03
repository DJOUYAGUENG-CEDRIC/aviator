-- Borne la table des manches et supprime les lignes anciennes par lots.
-- Conserve les 100 dernières manches terminées. Les manches restées bloquées
-- en attente/en vol plus de 2 heures sont également supprimées.

create extension if not exists pg_cron with schema pg_catalog;

create or replace function public.cleanup_game_rounds()
returns bigint
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  deleted_count bigint;
begin
  with completed_ranked as materialized (
    select
      id,
      row_number() over (order by id desc) as round_rank
    from public.game_rounds
    where status = 'crashed'
  ),
  stale_completed as (
    select id
    from completed_ranked
    where round_rank > 100
  ),
  stale_incomplete as (
    select id
    from public.game_rounds
    where status in ('waiting', 'flying')
      and created_at < now() - interval '2 hours'
  ),
  delete_batch as (
    select id from stale_completed
    union all
    select id from stale_incomplete
    limit 1000
  )
  delete from public.game_rounds as rounds
  using delete_batch
  where rounds.id = delete_batch.id;

  get diagnostics deleted_count = row_count;
  return deleted_count;
end;
$$;

revoke all on function public.cleanup_game_rounds() from public;
grant execute on function public.cleanup_game_rounds() to postgres;

-- Remplace un éventuel job du même nom, puis le programme toutes les 5 minutes.
select cron.unschedule(jobid)
from cron.job
where jobname = 'cleanup-game-rounds';

select cron.schedule(
  'cleanup-game-rounds',
  '*/5 * * * *',
  'select public.cleanup_game_rounds();'
);
