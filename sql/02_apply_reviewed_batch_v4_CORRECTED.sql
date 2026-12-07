-- =====================================================================================
-- 02_apply_reviewed_batch.sql — v4 CORRECTED (the reviewed file is NOT adopted as-is)
-- Romany Samy / P1 Lead Management / 2026-12-07
--
-- This file is the reviewed v0.3.8 apply script with FOUR MEASURED DEFECTS FIXED and
-- nothing else changed. The original text is preserved verbatim everywhere except the
-- four points listed below; a diff against the reviewed file shows exactly these hunks.
--
--   D-02/1  The reviewed file shipped the v1 body of verify_apply_batch() while carrying
--           the v3 fix in its own proposed_sql. v1 returns NINE checks and silently omits the
--           four that police an apply: changes_outside_permitted_rows, excluded_rows_changed,
--           updated_rows_match_audit, original_ids_missing. An apply verified by v1 can have
--           rewritten rows outside the permitted set and still report a clean bill of health,
--           because nothing in v1 looks for it. FIX: the v3f body, 13 checks, NOT EXISTS plus
--           an explicit value match for NULL lead_id rows. A/B measured on the same batch and
--           the same data: v1 = 9 rows, v3f = 13 rows, and the four missing checks are exactly
--           the four that can fail on a real apply.
--
--   D-02/2  No REVOKE anywhere, while two of the functions it creates or replaces WRITE.
--           On the restored copy all four were EXECUTE to PUBLIC. FIX: an explicit REVOKE
--           block inside the same transaction; the least-privilege matrix lives in
--           04_acl_hardening.sql and this file leaves nothing PUBLIC-executable behind.
--
--   D-02/3  The two ALTER TABLE ... ADD COLUMN statements sat outside any transaction, so
--           they committed on their own before the function call ever ran: the claim "the
--           whole call is ONE transaction" covered only the function body, and a failure
--           after the DDL left the schema changed. FIX: the whole file runs inside one
--           explicit transaction (BEGIN ... COMMIT), DDL included.
--
--   D-02/4  Step 4 recomputed the hash of EVERY key joined to ANY lead, not just the keys of
--           the rows this batch changed: a full rewrite of idempotency_keys driven by a
--           119-row batch, able to overwrite hashes that belong to other batches or to a
--           different hash-contract version. 157 of 423 keys have lead_id IS NULL and could
--           never be reached by it at all. FIX: scoped to the leads audited 'updated' in
--           THIS batch, with the NULL-lead population explicitly documented as out of scope.
--           MEASURED NOTE: p1_request_hash() normalises its input before hashing, so
--           normalising a lead does NOT invalidate its keys' hashes. Step 4 is therefore a
--           repair path, not a required step: it is a no-op on consistent data and it is the
--           only thing that would silently rewrite a key whose hash drifted for any other
--           reason. Scoping it is what keeps it from turning one batch into a global rewrite.
--
-- APPLY ORDER (see INSTALL.md): 03_canonical_hash_fix_v1.sql must run BEFORE this file.
-- This file does not depend on it, but the hash recompute in step 4 must use the corrected
-- canonical contract (N-09) or it would write character-length hashes over byte-length data.
--
-- Everything else below — the scope-drift guard, the backup table, the audit rows, the run
-- row update, the no-DELETE/no-MERGE rule, the conflict and invalid handling — is the
-- reviewed text, unchanged.
-- =====================================================================================
begin;

-- D-02/3: DDL and functions in ONE transaction.
alter table migration_runs  add column if not exists applied_at timestamptz;
alter table migration_audit add column if not exists pass text default 'dryrun';

create or replace function apply_reviewed_batch(p_batch uuid)
returns table(r_batch uuid, r_mode text, r_total integer, r_updated integer, r_unchanged integer,
              r_skipped_conflict integer, r_skipped_invalid integer, r_backup_table text)
language plpgsql set search_path = pg_catalog, public as $$
declare r record; ne text; np text; nn text; ns text; err text; other bigint; dry text;
        btab text; n_tot int := 0; n_upd int := 0; n_unch int := 0; n_conf int := 0; n_inv int := 0;
        v_mode text; v_applied timestamptz;
begin
  select m.mode, m.applied_at into v_mode, v_applied from public.migration_runs m where m.batch_id = p_batch;
  if not found then
    raise exception 'unknown batch %', p_batch;
  end if;
  if v_mode <> 'dryrun' or v_applied is not null then
    raise exception 'batch % is not an unapplied dry run (mode=%, applied_at=%)', p_batch, v_mode, v_applied;
  end if;
  btab := 'leads_backup_' || replace(p_batch::text, '-', '');
  if to_regclass('public.' || btab) is not null then
    raise exception 'backup table % already exists; refusing to run twice with the same batch id', btab;
  end if;

  -- 1) BACKUP, first statement that touches anything.
  execute format('create table public.%I as select * from public.leads', btab);

  -- 2) Recompute the normalised values for every row, exactly as the dry run did.
  create temp table if not exists apply_calc(lead_id bigint primary key, n_email text, n_phone text,
                                             n_name text, n_source text, err text) on commit drop;
  truncate apply_calc;
  for r in select l.id, l.email, l.phone_e164, l.name, l.source from public.leads l order by l.id loop
    begin
      select * into ne, np, nn, ns from public.p1_normalize_request(r.email, r.phone_e164, r.name, r.source);
      insert into apply_calc values (r.id, ne, np, nn, ns, null);
    exception when others then
      insert into apply_calc values (r.id, null, null, null, null, sqlerrm);
    end;
  end loop;
  select count(*) into n_tot from public.leads;

  -- 3) Same decision tree as the dry run, with the scope-drift guard against the dry-run audit.
  for r in select l.id, l.email, l.phone_e164, l.name, l.source, c.n_email, c.n_phone, c.n_name, c.n_source, c.err
             from public.leads l join apply_calc c on c.lead_id = l.id order by l.id loop
    select a.action into dry from public.migration_audit a
      where a.batch_id = p_batch and a.pass = 'dryrun' and a.lead_id = r.id;
    if r.err is not null then
      if dry is distinct from 'skipped_invalid' then
        raise exception 'scope drift at lead %: dry run recorded %, apply computes skipped_invalid', r.id, dry;
      end if;
      n_inv := n_inv + 1;
      insert into public.migration_audit(batch_id, lead_id, action, old_email, old_phone, old_name, old_source, reason, pass)
        values (p_batch, r.id, 'skipped_invalid', r.email, r.phone_e164, r.name, r.source, r.err, 'apply');
    else
      select c2.lead_id into other from apply_calc c2
        where c2.lead_id <> r.id and c2.err is null and (c2.n_email = r.n_email or c2.n_phone = r.n_phone)
        order by c2.lead_id limit 1;
      if other is not null then
        if dry is distinct from 'skipped_conflict' then
          raise exception 'scope drift at lead %: dry run recorded %, apply computes skipped_conflict', r.id, dry;
        end if;
        n_conf := n_conf + 1;
        insert into public.migration_audit(batch_id, lead_id, action, old_email, new_email, old_phone, new_phone,
                                           old_name, new_name, old_source, new_source, conflict_with, reason, pass)
          values (p_batch, r.id, 'skipped_conflict', r.email, r.n_email, r.phone_e164, r.n_phone,
                  r.name, r.n_name, r.source, r.n_source, other,
                  'normalised email or phone collides with lead ' || other || '; left for manual review, nothing merged or deleted', 'apply');
      elsif r.n_email = r.email and r.n_phone = r.phone_e164 and r.n_name = r.name and r.n_source is not distinct from r.source then
        if dry is distinct from 'unchanged' then
          raise exception 'scope drift at lead %: dry run recorded %, apply computes unchanged', r.id, dry;
        end if;
        n_unch := n_unch + 1;
        insert into public.migration_audit(batch_id, lead_id, action, old_email, new_email, old_phone, new_phone,
                                           old_name, new_name, old_source, new_source, pass)
          values (p_batch, r.id, 'unchanged', r.email, r.n_email, r.phone_e164, r.n_phone, r.name, r.n_name, r.source, r.n_source, 'apply');
      else
        if dry is distinct from 'would_update' then
          raise exception 'scope drift at lead %: dry run recorded %, apply would update', r.id, dry;
        end if;
        update public.leads set email = r.n_email, phone_e164 = r.n_phone, name = r.n_name, source = r.n_source where id = r.id;
        n_upd := n_upd + 1;
        insert into public.migration_audit(batch_id, lead_id, action, old_email, new_email, old_phone, new_phone,
                                           old_name, new_name, old_source, new_source, pass)
          values (p_batch, r.id, 'updated', r.email, r.n_email, r.phone_e164, r.n_phone, r.name, r.n_name, r.source, r.n_source, 'apply');
      end if;
    end if;
  end loop;

  -- 4) Hash recompute, SCOPED TO THE ROWS THIS BATCH ACTUALLY UPDATED.
  --    (v4 fix, defect D-02/4) The reviewed file updated every key joined to ANY lead:
  --    a full-table rewrite of idempotency_keys triggered by a 119-row batch, and one that
  --    could silently overwrite a hash belonging to a different batch or a different contract
  --    version. It now touches only the keys of leads whose action in THIS batch was 'updated',
  --    which is exactly the set whose pre-normalisation values the old hash was computed from.
  --    Keys with lead_id IS NULL are out of scope by construction: they belong to no lead, so no
  --    lead change can invalidate them. They are counted and reported, never rewritten.
  update public.idempotency_keys k
     set request_hash = public.p1_request_hash(l.email, l.phone_e164, l.name, l.source)
    from public.leads l
   where k.lead_id = l.id
     and exists (select 1 from public.migration_audit a
                  where a.batch_id = p_batch and a.pass = 'apply'
                    and a.action = 'updated' and a.lead_id = l.id)
     and k.request_hash <> public.p1_request_hash(l.email, l.phone_e164, l.name, l.source);

  -- 5) The run row keeps its dry-run started_at/finished_at; applied_at records the apply. mode becomes 'apply'.
  update public.migration_runs m
     set mode = 'apply', applied_at = now(), finished_at = now(),
         would_update = 0, updated = n_upd, unchanged = n_unch,
         skipped_conflict = n_conf, skipped_invalid = n_inv, backup_table = btab,
         note = 'normalise leads written before v0.3.5; apply on the reviewed dry-run batch (v0.3.8 integration test on p1leads)'
   where m.batch_id = p_batch;

  return query select p_batch, 'apply'::text, n_tot, n_upd, n_unch, n_conf, n_inv, btab;
end $$;

create or replace function verify_apply_batch(p_batch uuid)
returns table(check_name text, value bigint, expected text, ok boolean)
language plpgsql set search_path = pg_catalog, public as $$
declare r public.migration_runs%rowtype;
        bk bigint; cur bigint; chg bigint; dr int; ap int; dist int;
        missing bigint; outside bigint; excluded_changed bigint; mismatch bigint;
begin
  select * into r from public.migration_runs where batch_id = p_batch;
  if not found then raise exception 'unknown batch %', p_batch; end if;

  -- F3-a: refuse to verify something that was never applied, or whose backup is gone.
  if r.mode <> 'apply' or r.applied_at is null then
    raise exception 'verify_apply_batch: batch % is not an applied batch (mode=%, applied_at=%)',
      p_batch, r.mode, r.applied_at;
  end if;
  if r.backup_table is null then
    raise exception 'verify_apply_batch: batch % has no backup_table recorded', p_batch;
  end if;
  if to_regclass('public.' || r.backup_table) is null then
    raise exception 'verify_apply_batch: backup table public.% recorded for batch % does not exist',
      r.backup_table, p_batch;
  end if;

  return query select 'rows_still_unnormalised', count(*), '0 (skipped conflict/invalid rows are excluded on purpose)',
    count(*) = 0
    from public.leads l
   where (l.email <> lower(btrim(l.email)) or l.phone_e164 <> btrim(l.phone_e164)
          or l.name <> btrim(regexp_replace(l.name, '\s+', ' ', 'g'))
          or (l.source is not null and l.source <> lower(btrim(l.source))))
     and not exists (select 1 from public.migration_audit a
                      where a.batch_id = p_batch and a.pass = 'apply'
                        and a.action in ('skipped_conflict','skipped_invalid')
                        and a.lead_id = l.id);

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

  execute format('select count(*) from public.%I', r.backup_table) into bk;

  -- 1) every original id still present in leads
  execute format('select count(*) from public.%I b left join public.leads l on l.id = b.id where l.id is null',
                 r.backup_table) into missing;

  -- current rows that differ from the backup
  execute format('select count(*) from public.%I b join public.leads l on l.id = b.id
                   where (l.email, l.phone_e164, l.name, l.source) is distinct from (b.email, b.phone_e164, b.name, b.source)',
                 r.backup_table) into chg;

  -- 2) of those, how many are NOT the audited 'updated' rows  (F2-b: NOT EXISTS, NULL-safe)
  execute format('select count(*) from public.%I b join public.leads l on l.id = b.id
                   where (l.email, l.phone_e164, l.name, l.source) is distinct from (b.email, b.phone_e164, b.name, b.source)
                     and not exists (select 1 from public.migration_audit a
                                      where a.batch_id = $1 and a.pass = ''apply'' and a.action = ''updated''
                                        and ( a.lead_id = l.id
                                              or ( a.lead_id is null
                                                   and (b.email, b.phone_e164, b.name, b.source) is not distinct from (a.old_email, a.old_phone, a.old_name, a.old_source)
                                                   and (l.email, l.phone_e164, l.name, l.source) is not distinct from (a.new_email, a.new_phone, a.new_name, a.new_source) ) ) )',
                 r.backup_table) into outside using p_batch;

  -- 3) excluded rows that differ from the backup
  execute format('select count(*) from public.%I b join public.leads l on l.id = b.id
                   where (l.email, l.phone_e164, l.name, l.source) is distinct from (b.email, b.phone_e164, b.name, b.source)
                     and l.id in (select a.lead_id from public.migration_audit a
                                   where a.batch_id = $1 and a.pass = ''apply''
                                     and a.action in (''skipped_conflict'',''skipped_invalid''))',
                 r.backup_table) into excluded_changed using p_batch;

  -- 4) audited 'updated' rows whose current values are not the audited new values
  select count(*) into mismatch
    from public.migration_audit a join public.leads l on l.id = a.lead_id
   where a.batch_id = p_batch and a.pass = 'apply' and a.action = 'updated'
     and (l.email, l.phone_e164, l.name, l.source)
         is distinct from (a.new_email, a.new_phone, a.new_name, a.new_source);

  select count(*) into cur from public.leads;

  return query select 'backup_rows', bk, 'total_rows', bk = r.total_rows;
  return query select 'original_ids_missing', missing, '0 (no original row deleted)', missing = 0;
  return query select 'rows_changed_vs_backup', chg, 'equal to updated', chg = r.updated;
  return query select 'changes_outside_permitted_rows', outside, '0', outside = 0;
  return query select 'excluded_rows_changed', excluded_changed, '0 (skipped rows untouched)', excluded_changed = 0;
  return query select 'updated_rows_match_audit', mismatch, '0', mismatch = 0;
  return query select 'leads_total_now', cur,
    'informational only: rows created after the migration are not a failure (must be >= total_rows)',
    cur >= r.total_rows;
end $$;

-- -------------------------------------------------------------------------------------
-- D-02/2: nothing created above is PUBLIC-executable.
-- The full matrix (and the default privileges that keep it that way) is in
-- 04_acl_hardening.sql; these two lines make this file safe on its own.
revoke all on function public.apply_reviewed_batch(uuid) from public;
revoke all on function public.verify_apply_batch(uuid)  from public;
grant execute on function public.apply_reviewed_batch(uuid) to leads_owner;
grant execute on function public.verify_apply_batch(uuid)  to leads_owner;

commit;
