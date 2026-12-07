# P1 Lead Management — دليل التشغيل والتثبيت والإعداد

## 1) المكوّنات والإصدارات المقيسة
- Node.js 24.23.0 (إلزامي: n8n 2.50.7 يرفض ما دونه)
- pnpm 12.26.0 عبر corepack
- n8n 2.50.7 (حزمة npm)
- PostgreSQL 16 (نسخة الاختبار: 16.x محلية، socket فقط)
- مكتبة JS خارجية: libphonenumber-js (max) — عبر NODE_FUNCTION_ALLOW_EXTERNAL

## 2) متغيّرات البيئة (بدون أي سرّ مكتوب هنا)
N8N_USER_FOLDER=<مسار بيانات n8n>
DB_TYPE=postgresdb
DB_POSTGRESDB_HOST=<socket أو host>
DB_POSTGRESDB_PORT=<port>
DB_POSTGRESDB_DATABASE=<db>
DB_POSTGRESDB_USER=<user>
DB_POSTGRESDB_SCHEMA=public
N8N_ENCRYPTION_KEY=<من مخزن أسرار — لا يُغيَّر بعد أول تشغيل>
N8N_PORT=5678
NODE_PATH=<node_modules التي تحوي libphonenumber-js>
NODE_FUNCTION_ALLOW_EXTERNAL=libphonenumber-js,libphonenumber-js/max

## 3) ترتيب التشغيل
1. شغّل PostgreSQL وتأكد: pg_isready -h <host> -p <port>
2. شغّل n8n: n8n start
3. **مهم:** /healthz يرجع 200 قبل تسجيل الـwebhooks. لا تعتبر الخدمة جاهزة إلا بعد نجاح طلب فعلي:
   curl -s -o /dev/null -w '%{http_code}' -X POST http://<host>:5678/webhook/leads -H 'X-P1-Token: <token>' -H 'Idempotency-Key: ready-00000001' -H 'Content-Type: application/json' -d '{"name":"ready","email":"ready@example.com","phone":"+201000000001","source":"ready"}'
   مقيس: أول طلب بعد الإقلاع قد يرجع 404 لمدة ثوانٍ ثم يعمل. القيمة المقبولة: 201 أو 422 (لا 404).

## 4) استيراد الـworkflows وتفعيلها
1. استورد معالج الأخطاء أولًا ثم السير الرئيسي (لاستيعاب معرّف معالج الأخطاء في errorWorkflow).
2. التفعيل لا يكفي بـimport. التسلسل المعتمد والمقيس:
   n8n import:workflow --input=...
   n8n unpublish:workflow --id=<id>
   n8n publish:workflow --id=<id>
   ثم انتظر ~10 ثوانٍ (n8n يطبّق التغيير على العملية الجارية) أو أعد التشغيل.
3. تحقّق من قاعدة n8n: workflow_entity.active=true و"activeVersionId" غير فارغ، وwebhook_entity يحوي (leads, POST, <workflowId>).
4. `update:workflow --active=true` وحده **لا** يسجّل معالج الأخطاء — مقيس أكثر من مرة.

## 5) الإعدادات التشغيلية (جدول p1_settings في قاعدة P1)
- rate_limit_per_minute (الافتراضي 30)
- idempotency_ttl_hours (72)
- error_log_retention_days (30)

## 6) الصيانة
- select public.p1_run_maintenance();  — تنظيف المفاتيح القديمة وسجل الأخطاء حسب الإعدادات
- purge_idempotency_keys(hours), purge_error_log(days) — يدويًا عند الحاجة

## 7) استكشاف الأعطال
| العرض | السبب المقيس | الحل |
|---|---|---|
| 404 "webhook is not registered" | لم يُنشر الـworkflow أو العملية لم تُطبّق النشر بعد | unpublish ثم publish، انتظر أو أعد التشغيل |
| 403 "Authorization data is wrong!" | رأس X-P1-Token غير مطابق للاعتماد | تحقق من قيمة الاعتماد dAdwQGYLG0Tsdqte |
| 503 "Database is not ready!" | PostgreSQL متوقف | أعد تشغيل PG؛ لا يُسجَّل صف في error_log أثناء الانقطاع الكامل |
| 500 "Error in workflow" مع صف في error_log | فشل داخلي (صلاحية/استعلام) | اقرأ failed_node وerror_message من error_log |
| 429 rate_limited | تجاوز الحد لكل IP/دقيقة | ارفع rate_limit_per_minute أو أبطئ العميل |
