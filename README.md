# xray-gcp-deploy

[![Platform](https://img.shields.io/badge/platform-Google%20Cloud-blue)](https://cloud.google.com)
[![Deploy](https://img.shields.io/badge/deploy-Cloud%20Run%20%7C%20App%20Engine-green)](#)
[![Shell](https://img.shields.io/badge/shell-bash-lightgrey)](#)
[![License](https://img.shields.io/badge/license-MIT-yellow)](#-الرخصة)

**المستودع:** [github.com/sghirahmed105/xray-gcp-deploy](https://github.com/sghirahmed105/xray-gcp-deploy)
**صاحب المستودع:** [@sghirahmed105](https://github.com/sghirahmed105)

نشر Xray-core (VLESS / VMESS / TROJAN) على Google Cloud — يدعم طريقتين:

- **Cloud Run** (`install.sh`) — الأرخص، scale-to-zero، region مختلف لكل service.
- **App Engine Flexible** (`deploy_appengine.sh`) — VM خدامة 24/7، region واحد **نهائي** لكل مشروع GCP.

> 📌 راجع قسم "Cloud Run ولا App Engine؟" تحت باش تختار الأنسب لك.

## ✨ المميزات

- VLESS / VMESS / TROJAN
- UUID / Password مخصص
- WebSocket Path مخصص
- Domain مخصص (اختياري)
- جميع معاملات الأداء اختيارية قابلة للتخصيص

## 📋 المتطلبات

- حساب Google Cloud (مشروع فيه فوترة فعالة — **ماشي** Qwiklabs/lab مؤقت)
- `gcloud` CLI مثبت ومسجل الدخول (`gcloud auth login`)

## 🚀 الطريقة 1: Cloud Run (موصى بها، أرخص)

```bash
git clone https://github.com/sghirahmed105/xray-gcp-deploy.git
cd xray-gcp-deploy
chmod +x install.sh
./install.sh
```

السكربت كيسولك على البروتوكول، الـ region (من لائحة قارات)، والإعدادات الأخرى خطوة بخطوة.

### متغيرات البيئة مباشرة

```bash
PROTO=vless WSPATH=/ws SERVICE=xray REGION=us-central1 \
MEMORY=512 CPU=1 MAX_INSTANCES=10 CONCURRENCY=100 \
./install.sh
```

### gcloud مباشرة

```bash
gcloud run deploy xray \
  --source . \
  --region us-central1 \
  --platform managed \
  --allow-unauthenticated \
  --memory 512Mi \
  --cpu 1
```

## 🚀 الطريقة 2: App Engine Flexible

```bash
git clone https://github.com/sghirahmed105/xray-gcp-deploy.git
cd xray-gcp-deploy
chmod +x deploy_appengine.sh
./deploy_appengine.sh
```

**مهم جداً:**
- الـ **region** هنا يتختار مرة وحدة بركة لكل مشروع GCP، وما يتبدلش بعد ذلك.
- باش تعرض عدة "دول/servers"، خاصك **مشروع GCP منفصل لكل دولة** (كرر السكربت على مشروع جديد لكل region بغيتي).
- السكربت كيدير **جوج deploys** تلقائياً: الأول باش يخلق السيرفيس، الثاني باش يصحح `HOST` بالدومين الحقيقي (`PROJECT_ID.REGION_ID.r.appspot.com`) — حيت `REGION_ID` (مثلاً `ew`, `uc`) كود عشوائي مخصص من Google ما يتحسبش من اسم الـ region.

## 🤔 Cloud Run ولا App Engine؟

| | Cloud Run | App Engine Flexible |
|---|---|---|
| التكلفة | تخلص غير على الاستعمال (scale-to-zero) | VM خدامة 24/7 |
| عدة دول/regions | service جديد لكل region، نفس المشروع | مشروع GCP منفصل لكل دولة |
| WebSocket | مدعوم | مدعوم |
| تبديل الـ region من بعد | ممكن (service جديد) | ❌ مستحيل (نهائي) |

## 📁 بنية المشروع

```
├── install.sh              # نشر Cloud Run (تفاعلي)
├── deploy_appengine.sh     # نشر App Engine Flexible
├── lib_protocols.sh        # مكتبة مشتركة: اختيار البروتوكول + بناء الروابط
├── app.yaml                # إعدادات App Engine Flexible
├── Dockerfile              # صورة xray-core + configgen (مشتركة بين الطريقتين)
├── config.json.tpl         # قالب إعدادات xray
├── main.go / monitor.go    # configgen: كيبني config.json وكيشغل xray
└── scripts/, systemd/      # أدوات تشغيل إضافية (nohup, systemd service)
```

## 📝 سجل التغييرات (Changelog)

### `deploy_appengine.sh` — إصلاحات تمت مراجعتها واختبارها (dry-run)

| # | المشكلة | الإصلاح |
|---|---|---|
| 1 | `PRESET_MODE` ما كانتحددش → `select_protocol_interactive()` كانطيح بخطأ `unbound variable` (أو كيختار VLESS بصمت بلا ما يسول) | تحديد `PRESET_MODE="custom"` صراحة قبل النداء |
| 2 | `get_region_name()` و `REGION_NAMES` معرّفين غير فـ `install.sh`، وأسماء regions ديال App Engine (`europe-west`) مختلفة عن Cloud Run (`europe-west1`) | إضافة `APPENGINE_REGION_NAMES` و `get_appengine_region_name()` خاصين بـ App Engine |
| 3 | متغيرات ألوان ناقصة (`DIM`, `BRIGHT_BLUE`) كانت كتستعملهم `lib_protocols.sh` | زيادتهم فـ بلوك الألوان |

✅ تم اختبار السكربت end-to-end بـ `gcloud` مزيفة (dry-run) على 3 سيناريوهات: مشروع جديد (VLESS)، مشروع فيه App Engine من قبل، وبروتوكول VMESS — الروابط طلعت صحيحة وبنفس ترتيب query params ديال `install.sh`.

> ملاحظة: `build_config_text()` فـ `lib_protocols.sh` (مشتركة بين الطريقتين) فيها bug تجميلي بسيط موروث (كتطبع `\n` حرفية بدل سطر جديد فبعض الأسطر) — ماشي خاص بـ App Engine، وموجود حتى فـ Cloud Run.

## ⚠️ تنبيه

هاد الأداة كتخلق proxy server شخصي (VLESS/VMESS/TROJAN) لاستعمال الخصوصية والـ self-hosting. الاستعمال ديالها من مسؤوليتك، وخاصك تحترم شروط الخدمة ديال Google Cloud وقوانين البلد ديالك.

## 📄 الرخصة

MIT License — استعملو، بدلو، وزّعو بحرية مع ذكر المصدر.
