-- =====================================================================================
-- MAINTENANCE — RETENTION WITHOUT A HIDDEN SCHEDULER
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- REVIEW FINDING
--   purge_error_log() and purge_idempotency_keys() existed but nothing ever called them, and
--   p1_settings carried the retention values. Without a caller, error_log grows forever and
--   idempotency_keys never expires, which also means the "expired key is forgotten" branch in
--   submit_lead is only reachable by luck. The rate-limit table (07_rate_limit.sql) adds a
--   third population that must not grow forever either.
--
-- WHAT THIS FILE ADDS
--   One callable entry point, owned by leads_owner, EXECUTE only for leads_owner (never
--   PUBLIC, never leads_app). It is deliberately NOT scheduled inside the database: the
--   project has no pg_cron and installing one is an operational decision, not a code change.
--   Schedule it from whatever the host already runs (cron, systemd timer, an n8n Schedule
--   Trigger workflow), once a day, outside business hours. INSTALL.md carries the exact line.
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

create or replace function public.p1_run_maintenance()
returns table(metric text, value bigint)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare n_err bigint; n_key bigint; n_rl bigint;
begin
  select public.purge_error_log() into n_err;
  select public.purge_idempotency_keys() into n_key;
  delete from public.webhook_rate_limit where window_start < now() - interval '1 hour';
  get diagnostics n_rl = row_count;
  return query select 'error_log_rows_deleted'::text, n_err
         union all select 'idempotency_keys_deleted'::text, n_key
         union all select 'rate_limit_rows_deleted'::text, n_rl
         union all select 'leads_total'::text, (select count(*) from public.leads)
         union all select 'idempotency_keys_total'::text, (select count(*) from public.idempotency_keys)
         union all select 'error_log_total'::text, (select count(*) from public.error_log)
         union all select 'rate_limit_rows_total'::text, (select count(*) from public.webhook_rate_limit);
end $$;

comment on function public.p1_run_maintenance() is
  'Retention entry point: applies error_log_retention_days and idempotency_ttl_hours from p1_settings and prunes the rate-limit table. '
  'Call once a day from the host scheduler. Never exposed to the webhook role.';

revoke all on function public.p1_run_maintenance() from public;
