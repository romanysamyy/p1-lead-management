-- =====================================================================================
-- P1 LEAD MANAGEMENT — PREFLIGHT CHECKS (read-only)
-- Run BEFORE any other script, and again after installation.
-- Every check returns one row: check_name, value, expected, ok.
-- Exit criterion: no row with ok = false.
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

with c as (
  select 'server_version_num>=160000' as check_name,
         current_setting('server_version_num') as value,
         '>= 160000 (16.x; production target 17.x)' as expected,
         current_setting('server_version_num')::int >= 160000 as ok
  union all
  select 'db_encoding=UTF8', pg_encoding_to_char(encoding), 'UTF8', pg_encoding_to_char(encoding) = 'UTF8'
    from pg_database where datname = current_database()
  union all
  select 'db_collation_is_C_UTF8', datcollate, 'C.UTF-8 (hash determinism; see N-09)', datcollate = 'C.UTF-8'
    from pg_database where datname = current_database()
  union all
  select 'tables_present', count(*)::text, '6 core tables', count(*) = 6
    from pg_tables where schemaname = 'public'
   and tablename in ('leads','idempotency_keys','error_log','migration_runs','migration_audit','p1_settings')
  union all
  select 'webhook_rate_limit_exists', (to_regclass('public.webhook_rate_limit') is not null)::text, 'true', to_regclass('public.webhook_rate_limit') is not null
  union all
  select 'functions_present', count(*)::text, '>= 8', count(*) >= 8
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('submit_lead','p1_normalize_request','p1_canonical_request','p1_request_hash',
                       'apply_reviewed_batch','verify_apply_batch','migrate_normalize_leads','verify_migration',
                       'purge_error_log','purge_idempotency_keys')
)
select check_name, value, expected, ok from c
union all
-- canonical hash self-test: a fixed input must always produce this exact digest.
-- It fails if the length semantics (bytes vs characters), the collation or the
-- canonical format ever drift. The vector contains an Arabic name on purpose.
select 'hash_self_test_vector',
       public.p1_request_hash('HASH.TEST@example.com', '+201000000000', 'مُحَمَّد عَلِي', 'Web'),
       'the fixed v1 digest (byte-length contract)',
       public.p1_request_hash('HASH.TEST@example.com', '+201000000000', 'مُحَمَّد عَلِي', 'Web')
         = 'd3f252dddb1d7e907e5ed019c953314d594e3d43366fd031c88f92a3775d20ce'
union all
select 'hash_consistency_live_data',
       count(*)::text,
       '0 keys whose stored hash differs from the recomputed one',
       count(*) = 0
  from public.idempotency_keys k join public.leads l on l.id = k.lead_id
 where k.request_hash <> public.p1_request_hash(l.email, l.phone_e164, l.name, l.source)
order by 1;
