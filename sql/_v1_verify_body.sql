create or replace function verify_apply_batch_v1(p_batch uuid)
returns table(check_name text, value bigint, expected text, ok boolean)
language plpgsql set search_path = pg_catalog, public as $$
declare r public.migration_runs%rowtype; bk bigint; cur bigint; chg bigint; dr int; ap int; dist int;
begin
  select * into r from public.migration_runs where batch_id = p_batch;
  if not found then raise exception 'unknown batch %', p_batch; end if;

  return query select 'rows_still_unnormalised', count(*), '0 (skipped conflict/invalid rows are excluded on purpose)',
    count(*) = 0
    from public.leads l
   where (l.email <> lower(btrim(l.email)) or l.phone_e164 <> btrim(l.phone_e164)
          or l.name <> btrim(regexp_replace(l.name, '\s+', ' ', 'g'))
          or (l.source is not null and l.source <> lower(btrim(l.source))))
     and l.id not in (select a.lead_id from public.migration_audit a
                       where a.batch_id = p_batch and a.pass = 'apply'
                         and a.action in ('skipped_conflict','skipped_invalid') and a.lead_id is not null);

  return query select 'keys_with_hash_mismatch', count(*), '0', count(*) = 0
    from public.idempotency_keys k join public.leads l on l.id = k.lead_id
   where k.request_hash <> public.p1_request_hash(l.email, l.phone_e164, l.name, l.source);

  select count(*) into dr from public.migration_audit a where a.batch_id = p_batch and a.pass = 'dryrun';
  select count(*) into ap from public.migration_audit a where a.batch_id = p_batch and a.pass = 'apply';
  select count(distinct a.lead_id) into dist from public.migration_audit a where a.batch_id = p_batch and a.pass = 'apply';
  return query select 'dryrun_audit_rows_kept', dr::bigint, 'total_rows of the reviewed dry run', dr = r.total_rows;
  return query select 'apply_audit_rows', ap::bigint, 'total_rows', ap = r.total_rows;
  return query select 'apply_audit_distinct_leads', dist::bigint, 'total_rows', dist = r.total_rows;

  return query select 'conflicts_for_manual_review', count(*), 'same as skipped_conflict', count(*) = r.skipped_conflict
    from public.migration_audit a where a.batch_id = p_batch and a.pass = 'apply' and a.action = 'skipped_conflict';

  if r.backup_table is not null then
    execute format('select count(*) from public.%I', r.backup_table) into bk;
    select count(*) into cur from public.leads;
    execute format('select count(*) from public.%I b join public.leads l on l.id = b.id
                     where (l.email, l.phone_e164, l.name, l.source) is distinct from (b.email, b.phone_e164, b.name, b.source)', r.backup_table) into chg;
    return query select 'backup_rows', bk, 'total_rows', bk = r.total_rows;
    return query select 'leads_now', cur, 'equal to total_rows: nothing deleted', cur = r.total_rows;
    return query select 'rows_changed_vs_backup', chg, 'equal to updated', chg = r.updated;
  end if;
end $$;