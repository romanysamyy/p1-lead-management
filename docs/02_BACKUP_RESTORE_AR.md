# النسخ الاحتياطي والاستعادة — إجراء ونتائج مقيسة

## 1) النسخ الاحتياطي
pg_dump -h <host> -p <port> -U <user> -Fc -d p1leads_final -f p1leads_final_<TS>.dump
sha256sum p1leads_final_<TS>.dump > BACKUP.sha256

مقيس في هذه الجولة:
- الملف: p1leads_final_20261207T2350.dump — 102,828 بايت
- sha256: 7bdf8b65ced46c58006e34168541c6d1b9b650d97a2832d5592c24d09843e33b

## 2) الاستعادة (على قاعدة جديدة دائمًا)
createdb p1leads_restoretest
pg_restore -h <host> -p <port> -U <user> -d p1leads_restoretest <dump>
ملاحظة مقيسة: استخدام --no-owner --no-privileges يُسقط الصلاحيات، فلا تستخدمه للاستعادة الحقيقية.

## 3) التحقق بعد الاستعادة (مقيس، مطابق للمصدر)
| العنصر | المصدر p1leads_final | المستعاد p1leads_restoretest |
|---|---|---|
| leads | 335 | 335 |
| error_log | 60 | 60 |
| الدوال | 12 | 12 |
| قيود CHECK | 10 | 10 |
| p1_settings | 3 | 3 |
| EXECUTE لـPUBLIC على الدوال | 0 | 0 |
| leads_app → submit_lead | t | t |
| leads_app → p1_rate_limit | t | t |
| leads_app → apply_reviewed_batch | f | f |
| leads_app → SELECT على leads | f | f |
| leads_app → INSERT على error_log | t | t |

## 4) استعلامات التحقق السريعة
select count(*) from public.leads;
select count(*) from public.error_log;
select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and has_function_privilege('public',p.oid,'EXECUTE');  -- يجب 0
select has_table_privilege('leads_app','public.leads','SELECT');  -- يجب f

## 5) السياسة
- نسخة يومية + نسخة قبل أي تغيير SQL.
- الاحتفاظ 30 يومًا على الأقل، والنسخة اليومية تُخزَّن خارج نفس الخادم.
- اختبار استعادة شهري على قاعدة منفصلة (هذا المستند هو النموذج).
