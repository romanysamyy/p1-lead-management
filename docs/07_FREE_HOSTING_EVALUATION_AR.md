# تقييم الاستضافة المجانية — نتائج الفحص (مصادر مؤرخة)

## الخلاصة
لا توجد استضافة مجانية دائمة (24/7، بلا بطاقة، بلا نوم، بقاعدة PostgreSQL دائمة) تحقق الحد الأدنى لتشغيل n8n 2.50.7 + PostgreSQL 16. كل الخيارات المجانية تسقط في واحد من ثلاثة: بطاقة بنكية، أو نوم عند عدم النشاط، أو انتهاء صلاحية قاعدة البيانات المجانية. هذا مذكور صراحةً في مراجعات مستقلة [dev.to/flisk، 2026].

## جدول المقارنة (كل بند من صفحة المزوّد نفسه)
| المزوّد | التكلفة | بطاقة؟ | نوم/توقف | قاعدة مجانية دائمة؟ | يصلح لتشغيل دائم؟ |
|---|---|---|---|---|---|
| Render (free web service) | 0 | لا | يتوقف بعد 15 دقيقة خمول | لا: قاعدة Postgres المجانية تنتهي بعد 30 يومًا | لا — Webhook بارد ~50 ثانية، وقاعدة تنتهي |
| Render (free Docker) | 0 | لا | نفس النوم | لا | لا — نفس السبب |
| Koyeb (free) | 0 | **نعم** (حجز 29$ مؤقت للتحقق) | خدمة واحدة 512MB/0.1 vCPU | لا | لا — بطاقة + موارد غير كافية لـn8n+PG |
| Hugging Face Spaces (Docker) | 0 | لا | نوم عند الخمول | لا (قرص مؤقت) | لا — Docker على cpu-basic يتطلب اشتراك PRO |
| Oracle Cloud Always Free | 0 دائم | **نعم** (تحقق هوية فقط) | لا ينام | نعم (VM دائم، 200GB) | **نعم — الأفضل للتشغيل الدائم** |
| Neon (Postgres) | 0 | لا | compute يتوقف بعد 5 دقائق ويستيقظ عند أول استعلام | نعم (1GB، 100 CU-hour/شهر) | صالح كقاعدة فقط، لا يشغّل n8n |
| Fly.io / Railway / Cloud Run | 0 مؤقت | نعم | — | — | لا — رصيد مؤقت أو بطاقة |

## المصادر (كما ظهرت في البحث)
- https://render.com/docs/free
- https://render.com/changelog/free-postgresql-instances-now-expire-after-30-days-previously-90
- https://render.com/hosting/docker
- https://www.koyeb.com/docs/faqs/pricing
- https://huggingface.co/docs/huggingface_hub/guides/manage-spaces
- https://neon.com/faqs/free-plan-limits-and-quotas
- https://www.oracle.com/cloud/free/
- https://dev.to/flisk/free-docker-hosting-in-2026-10-options-and-the-catch-for-each-1j42

## التوصية
1. **للتشغيل الدائم الحقيقي (موصى به):** Oracle Cloud Always Free — VM ARM 2 OCPU/12GB، 200GB تخزين، 10TB نقل، لا نوم. الشرط الوحيد: بطاقة للتحقق من الهوية (تُحجز مبلغ رمزي ثم يُلغى، ولا تُخصم موارد Always Free). يحتاج إنشاء حسابك أنت.
2. **بديل بلا بطاقة (محدود، ليس Production):** n8n على Render free web service + قاعدة Neon مجانية. يعمل ويستقبل Webhook لكن الخدمة تنام بعد 15 دقيقة خمول (أول طلب بعد النوم يتأخر ~50 ثانية)، والقرص غير دائم، فلا يصلح لاستقبال حقيقي مستمر. يُوصف بدقة: بيئة تجريبية محدودة.

## لماذا لم أُنشر
كل مسار يتطلب إنشاء حساب وتسجيل دخول (Oracle أو Render أو Neon) — وهذا خارج ما أملكه من بيانات. لا توجد طريقة للنشر على استضافة مجانية بدون حساب.
