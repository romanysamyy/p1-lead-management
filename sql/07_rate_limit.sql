-- =====================================================================================
-- WEBHOOK RATE LIMIT — FIXED WINDOW, PER BUCKET, ENFORCED INSIDE THE DATABASE
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- WHY
--   The hardened workflow calls a rate-limit node BEFORE validation, and that node shipped
--   with an inline INSERT ... ON CONFLICT against public.webhook_rate_limit — a table that
--   exists in no migration, in no backup and in no package. Imported as-is the workflow 500s
--   on every single request. This file creates the object the workflow actually needs, and
--   moves the write behind a SECURITY DEFINER function so the webhook role never gets table
--   access (it keeps exactly one table privilege: INSERT on error_log).
--
-- SEMANTICS
--   Fixed window of one minute, bucket = caller identity supplied by the workflow
--   (x-forwarded-for first hop, or 'local' when there is none). The counter increments
--   atomically under the primary key, so concurrent requests cannot lose a hit. The limit is
--   read from p1_settings('rate_limit_per_minute'), default 30.
--   A limited request still increments: the window is a rate, not a quota, and a caller that
--   keeps hammering keeps being limited until the window rolls.
--   Rows are pruned by p1_run_maintenance() (kept for one hour: enough for any window plus
--   the observability of a burst).
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

create table if not exists public.webhook_rate_limit(
  bucket        text        not null,
  window_start  timestamptz not null,
  hits          integer     not null default 0,
  primary key (bucket, window_start)
);
create index if not exists webhook_rate_limit_window_idx on public.webhook_rate_limit(window_start);

insert into public.p1_settings(key, value) values ('rate_limit_per_minute', '30')
  on conflict (key) do nothing;

create or replace function public.p1_rate_limit(p_bucket text)
returns table(hits integer, limited boolean)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_limit integer; v_hits integer;
begin
  select coalesce((select s.value::integer from public.p1_settings s where s.key = 'rate_limit_per_minute'), 30)
    into v_limit;
  insert into public.webhook_rate_limit(bucket, window_start, hits)
       values (coalesce(nullif(btrim(p_bucket), ''), 'local'), date_trunc('minute', now()), 1)
  on conflict (bucket, window_start)
    do update set hits = public.webhook_rate_limit.hits + 1
    returning public.webhook_rate_limit.hits into v_hits;
  return query select v_hits, v_hits > v_limit;
end $$;

comment on function public.p1_rate_limit(text) is
  'Fixed-window (1 minute) rate limiter for the leads webhook. Limit from p1_settings.rate_limit_per_minute (default 30). '
  'SECURITY DEFINER so the webhook role needs no table privilege on webhook_rate_limit.';

revoke all on function public.p1_rate_limit(text) from public;
grant execute on function public.p1_rate_limit(text) to leads_app;
revoke all on table public.webhook_rate_limit from public;
revoke all on table public.webhook_rate_limit from leads_app;
