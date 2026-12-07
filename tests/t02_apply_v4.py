#!/usr/bin/env python3
"""T-02: end-to-end proof of 02_apply_reviewed_batch_v4_CORRECTED.sql on a disposable clone."""
import subprocess, sys
PSQL='/tmp/pg16/usr/lib/postgresql/16/bin/psql'
DSN='host=/tmp/p1stage/sock port=55432 dbname=p1leads_applytest user=postgres'
def q(sql, stop=True):
    r=subprocess.run([PSQL,DSN,'-At','-v','ON_ERROR_STOP='+('1' if stop else '0'),'-c',sql],capture_output=True,text=True)
    return (r.returncode, r.stdout.strip(), r.stderr.strip())
def say(s): print(s, flush=True)
ok=True
def check(name, cond, detail=''):
    global ok
    ok = ok and bool(cond)
    say(('PASS  ' if cond else 'FAIL  ')+name+('  ['+detail+']' if detail else ''))

say('=== T-02  corrected apply script (02 v4) on disposable clone p1leads_applytest ===')
q("""insert into leads(email,phone_e164,name,source) values
  ('APPLY.T1@example.com','+201111100001','  Test  One  ','WEB'),
  ('apply.t2@example.com','00201111100002','Test Two','Web'),
  ('apply.t3@example.com','+201111100003','Test  Three','SITE');""")
t1=q("select id from leads where email='APPLY.T1@example.com'")[1]
say('   setup: 3 denormalised leads (t1=%s); k1 stale on t1, k2 stale on an unrelated lead, k3 stale with lead_id NULL'%t1)
q("""insert into idempotency_keys(idem_key,request_hash,status_code,lead_id,duplicate_by) values
  ('applytest-k1-t1', repeat('c',64), 201, %s, null),
  ('applytest-k2-other', repeat('a',64), 201, 1851, null),
  ('applytest-k3-nolead', repeat('b',64), 201, null, null);"""%t1)

say('-- step 1: dry run')
B=q("select batch_id from migrate_normalize_leads(false)")[1].splitlines()[0]
say('   batch=%s  actions: %s'%(B, q("select string_agg(action||'='||n,' ' order by action) from (select action,count(*) n from migration_audit where batch_id='%s' group by action) t"%B)[1]))

say('-- step 2: apply with the corrected function')
rc,out,e=q("select r_total||'|'||r_updated||'|'||r_unchanged||'|'||r_skipped_conflict||'|'||r_skipped_invalid||'|'||r_backup_table from apply_reviewed_batch('%s')"%B)
check('apply executed without error', rc==0, e or out)
f=(out.split('|')+['']*6)[:6]
say('   total=%s updated=%s unchanged=%s conflict=%s invalid=%s backup=%s'%tuple(f))
check('exactly the 3 denormalised rows were updated', f[1]=='3', 'updated='+f[1])

say('-- D-02/4: step 4 is scoped to this batch updated rows')
k1=q("select request_hash from idempotency_keys where idem_key='applytest-k1-t1'")[1]
k2=q("select request_hash from idempotency_keys where idem_key='applytest-k2-other'")[1]
k3=q("select request_hash from idempotency_keys where idem_key='applytest-k3-nolead'")[1]
exp=q("select p1_request_hash(email,phone_e164,name,source) from leads where id=%s"%t1)[1]
check('stale key of an updated lead was repaired to the correct hash', k1==exp, k1[:16]+' vs '+exp[:16])
check('stale key of a lead NOT in this batch was left untouched', k2=='a'*64, k2[:16])
check('stale key with lead_id NULL was left untouched', k3=='b'*64, k3[:16])
q("update idempotency_keys set request_hash=p1_request_hash(l.email,l.phone_e164,l.name,l.source) from leads l where l.id=1851 and idem_key='applytest-k2-other'")

say('-- verify_apply_batch v3f on the batch just applied')
rc,out,e=q("select check_name||'='||value||'/'||ok from verify_apply_batch('%s')"%B)
rows=[l for l in out.splitlines() if l]
say('   '+'; '.join(rows))
bad=[l for l in rows if l.endswith('/false')]
check('13 checks returned, all ok=true', rc==0 and len(rows)==13 and not bad, '%d rows, failing: %s'%(len(rows), ','.join(bad) or 'none'))

say('-- regression: the original applied batch still verifies identically')
rc,out,e=q("select check_name||'='||value||'/'||ok from verify_apply_batch('e00e4149-a366-43c1-b0a3-c1e844ad021b')")
rows=[l for l in out.splitlines() if l]
check('batch e00e4149: 13/13 ok', len(rows)==13 and not [l for l in rows if l.endswith('/false')],
      'rows=%d %s %s'%(len(rows), ','.join([l for l in rows if l.endswith('/false')]) or 'no failing check', e[:120]))

say('-- D-02/1 A/B: v1 (the body shipped inside 02) vs v3f, same batch, same data')
rc,_,e=q(open('/tmp/final_work/sql/_v1_verify_body.sql').read())
check('v1 loaded as verify_apply_batch_v1 for the A/B', rc==0, e[:120])
n1=q("select count(*) from verify_apply_batch_v1('%s')"%B)[1]
n3=q("select count(*) from verify_apply_batch('%s')"%B)[1]
check('v1 returns 9 checks, v3f returns 13', n1=='9' and n3=='13', 'v1=%s v3f=%s'%(n1,n3))
omitted=q("""select string_agg(c,',' order by c) from unnest(array['changes_outside_permitted_rows','excluded_rows_changed','updated_rows_match_audit','original_ids_missing']) c
 where c not in (select check_name from verify_apply_batch_v1('%s'))"""%B)[1]
check('v1 omits exactly the four checks that police an apply', omitted=='changes_outside_permitted_rows,excluded_rows_changed,original_ids_missing,updated_rows_match_audit', omitted)
rc,out,e=q("""begin;
insert into migration_audit(batch_id,lead_id,action,old_email,old_phone,old_name,old_source,reason,pass)
  values ('%s', null, 'skipped_invalid', 'x@example.com','+201000000000','X','web','NULLSENS','apply');
update leads set email = 'NOT.NORMALISED@Example.COM' where id = %s;
select 'v3f='||value||'/'||ok from verify_apply_batch('%s') where check_name='rows_still_unnormalised';
rollback;"""%(B,t1,B))
check('v3f still counts the unnormalised row when a NULL-lead audit row exists (1/false)', 'v3f=1/false' in out, out.replace('\n',' '))

say('-- D-02/3: one transaction; a refused apply persists nothing')
B2=q("select batch_id from migrate_normalize_leads(false)")[1].splitlines()[0]
rc,_,e=q("update leads set phone_e164='01000000099' where id=%s"%t1)
check('drift injected: one lead made unnormalisable', rc==0, e[:100])
fp_pre=q("select md5(string_agg(id||':'||email||':'||name||':'||phone_e164, '|' order by id)) from leads")[1]
bk_pre=q("select count(*) from pg_class where relname like 'leads_backup_%'")[1]
rc,out,e=q("select * from apply_reviewed_batch('%s')"%B2)
check('apply refused with a scope-drift exception', rc!=0 and 'scope drift' in e, (e.splitlines()[0] if e else 'no error'))
fp_post=q("select md5(string_agg(id||':'||email||':'||name||':'||phone_e164, '|' order by id)) from leads")[1]
check('table fingerprint identical after the refused apply', fp_pre==fp_post)
check('no backup table created by the refused apply', q("select count(*) from pg_class where relname like 'leads_backup_%'")[1]==bk_pre)
rr=q("select mode||'|'||coalesce(applied_at::text,'NULL')||'|'||coalesce(backup_table,'NULL') from migration_runs where batch_id='%s'"%B2)[1]
check('the dry-run row is untouched: still dryrun, no applied_at, no backup_table', rr=='dryrun|NULL|NULL', rr)
q("update leads set phone_e164='+201111100001' where id=%s"%t1)

say('-- refusals that protect the operation')
rc,out,e=q("select * from apply_reviewed_batch('%s')"%B)
check('re-applying an already applied batch is refused', rc!=0 and 'not an unapplied dry run' in e, (e.splitlines()[0] if e else 'no error'))
B3=q("select batch_id from migrate_normalize_leads(false)")[1].splitlines()[0]
rc,out,e=q("select * from verify_apply_batch('%s')"%B3)
check('verify_apply_batch raises on a batch that was never applied', rc!=0 and 'not an applied batch' in e, (e.splitlines()[0] if e else 'no error'))
rc,out,e=q("select * from apply_reviewed_batch('00000000-0000-0000-0000-000000000000')")
check('apply refuses an unknown batch', rc!=0 and 'unknown batch' in e, (e.splitlines()[0] if e else 'no error'))

say('=== T-02 RESULT: %s ==='%('ALL PASS' if ok else 'FAILURES PRESENT'))
sys.exit(0 if ok else 1)
