-- Keep a bounded recent round history. Dependent prediction and bet rows are
-- removed before their rounds so the foreign keys do not block cleanup.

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
    where ranked.round_rank > 500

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

  -- These schedules have expired and no longer need to occupy rows.
  delete from public.round_predictions
  where slot_end < now()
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

-- Keep the existing five-minute schedule, recreating it if it is missing.
select cron.unschedule(jobid)
from cron.job
where jobname = 'cleanup-game-rounds';

select cron.schedule(
  'cleanup-game-rounds',
  '*/5 * * * *',
  'select public.cleanup_game_rounds();'
);
