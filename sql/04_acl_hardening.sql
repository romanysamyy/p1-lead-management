-- =====================================================================================
-- ACL HARDENING — LEAST PRIVILEGE FOR EVERY ROLE
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- MEASURED BEFORE (on the restored copy):
--   apply_reviewed_batch, migrate_normalize_leads, verify_apply_batch and verify_migration
--   carried the DEFAULT function ACL, which grants EXECUTE to PUBLIC. leads_app therefore
--   inherited EXECUTE on all four. Two of them WRITE (apply_reviewed_batch updates leads
--   and creates a backup table; migrate_normalize_leads rewrites leads). leads_app has no
--   table privilege on leads at all, so it could not exploit them today, but a role that
--   holds EXECUTE on a writer function is one GRANT away from being able to rewrite every
--   lead, and SECURITY DEFINER/invoker semantics must not be the only thing between them.
--
-- WHAT THIS SCRIPT DOES
--   1. revokes EXECUTE from PUBLIC on EVERY function in schema public (future functions
--      included, via default privileges), then
--   2. grants back exactly what each role needs, one function at a time, and
--   3. removes any direct grant that is not in the intended matrix.
--
-- INTENDED MATRIX (after this script)
--   leads_app  : EXECUTE submit_lead(...)        -> the only function on the webhook path
--                INSERT  error_log               -> written by the error-handler workflow
--                nothing else, on any object
--   p1_app     : no object privilege at all (reserved, unused)
--   r10_app    : no object privilege at all (reserved, unused)
--   leads_owner: owner of every object; EXECUTE on everything, by ownership
--   PUBLIC     : nothing
-- =====================================================================================
\set ON_ERROR_STOP on
set search_path = pg_catalog, public;

-- 1) PUBLIC loses EXECUTE on every function that exists now.
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
  loop
    execute format('revoke all on function %s from public', f.sig);
  end loop;
end $$;

-- 2) No future function in this schema is PUBLIC-executable either.
alter default privileges in schema public revoke execute on functions from public;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'leads_owner') then
    execute 'alter default privileges for role leads_owner in schema public revoke execute on functions from public';
  end if;
end $$;

-- 3) Direct grants that are not in the matrix are removed.
do $$
declare r text; f record;
begin
  foreach r in array array['leads_app','p1_app','r10_app'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      for f in
        select p.oid::regprocedure as sig
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname = 'public'
      loop
        execute format('revoke all on function %s from %I', f.sig, r);
      end loop;
    end if;
  end loop;
end $$;

-- 4) The only grant the application role keeps: the webhook entry point.
grant execute on function public.submit_lead(text, text, text, text, text) to leads_app;

-- 5) Table privileges: unchanged by design, asserted here so the intent is in the file.
--    leads_app must never read or write leads directly; it reaches leads only through
--    submit_lead (SECURITY DEFINER, owned by leads_owner) and writes error_log directly.
revoke all on table public.leads from public;
revoke all on table public.leads from leads_app;
revoke all on table public.idempotency_keys from public;
revoke all on table public.idempotency_keys from leads_app;
revoke all on table public.migration_runs from public;
revoke all on table public.migration_audit from public;
revoke all on table public.p1_settings from public;
revoke all on table public.error_log from public;
grant insert on table public.error_log to leads_app;
