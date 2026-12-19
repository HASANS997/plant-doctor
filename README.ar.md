<div dir="rtl">

[English](README.md) | **العربية** | [Türkçe](README.tr.md)

# 🌿 طبيب النبات (Bitki Doktoru)

**تشخيص أمراض النبات بالتعلّم العميق وإدارة الحديقة، على Android وWindows، ويعمل بالكامل بدون إنترنت.**

مشروع تخرّج، جامعة سكاريا للعلوم التطبيقية، كلية التكنولوجيا، قسم هندسة الحاسوب (2026).
Ahmad Al Sahmarany · Hasan Ifreitekh. المشرف: Dr. Öğr. Üyesi A F M Suaib Akhter

![المعمارية](docs/images/architecture.jpg)

## أهم المزايا

- **التعلّم بالنقل باستخدام MobileNetV2**: 38 صنفاً و14 نوعاً من النباتات، الموديل الأول: **دقة اختبار 96.99%**، Macro F1 = 0.964 (PlantVillage، 8,146 صورة اختبار).
- **الموديل الحالي (المستخدم في التطبيقين):** 96.11% على مجموعة اختبار PlantVillage نفسها (Macro F1 = 0.950) و**59.6%** على صور الحقل في PlantDoc (نوع النبات: 79.1%).
- **صور حقيقية من الحقل:** الضبط الدقيق على PlantDoc رفع الدقة على صور الحقل من 31.6% إلى **60.0%** (نوع النبات: من 60.0% إلى 80.4%). الضبط الثاني بصور iNaturalist، المستخدمة كتسمية لنوع النبات فقط، رفع دقة النوع على 407 صور iNaturalist لم تُستخدم في التدريب من 38.6% إلى 67.6%، مع بقاء دقة الأصناف على PlantDoc شبه ثابتة (فرق صورة واحدة من 225).
- **التشخيص على الجهاز نفسه**: TensorFlow Lite على Android وKeras على Windows، بدون إنترنت.
- **كاشف أوراق**، شرح القرار بـ **Grad-CAM**، تكبير تلقائي اختياري، اختيار المنطقة يدوياً، والتصويت بين عدة صور.
- **إدارة الحديقة:** النباتات، خطط العلاج، تذكيرات ذكية، متابعة التحسّن، إحصائيات، رسوم بيانية وتقارير PDF.
- **مزامنة محلية أولاً** بين التطبيقين عبر مشروع Supabase اختياري (مفتاح anon فقط مع أمان على مستوى الصفوف).

| الكمبيوتر (Windows) | الموبايل (Android) |
|---|---|
| ![التشخيص](docs/images/desktop_diagnose.jpg) | ![الرئيسية](docs/images/phone_home.jpg) ![الفحص](docs/images/phone_scan.jpg) |
| ![لوحة المعلومات](docs/images/desktop_dashboard.jpg) | ![العرض الحراري](docs/images/phone_thermal.jpg) ![الحديقة](docs/images/phone_garden.jpg) |

## محتوى المستودع

| المجلد | المحتوى |
|---|---|
| [`mobile/`](mobile) | تطبيق Android بـ Flutter / Dart (الموديل `assets/plant_disease.tflite`، SQLite، الفحص المباشر بالكاميرا، العرض الحراري) |
| [`desktop/`](desktop) | تطبيق Python (واجهة Gradio، TensorFlow/Keras، يعمل داخل WSL2)، دفتر التدريب، سكربتات الضبط الدقيق والتقييم، والاختبارات |
| [`launcher/`](launcher) | مشغّل C# يُبنى منه `Plant Doctor.exe` (يشغّل تطبيق الكمبيوتر داخل WSL ويفتحه في المتصفح) |
| [`docs/`](docs) | تقرير التخرّج (PDF/DOCX بالتركية) والعرض التقديمي |

## التشغيل

- **الكمبيوتر:** راجع [`desktop/README.md`](desktop/README.md) (WSL2 + Ubuntu 24.04، ثم `pip install -r requirements.txt` و`python app.py`). بعدها ابنِ المشغّل بـ [`launcher/build.bat`](launcher/build.bat).
- **الموبايل:** `cd mobile && flutter pub get && flutter run` (أو `flutter build apk --release`).
- **المزامنة السحابية (اختيارية):** راجع [`mobile/SYNC.md`](mobile/SYNC.md). طبّق ملفات `mobile/supabase/migrations/*.sql` على مشروع Supabase خاص بك، وأدخل رابطه ومفتاح **anon** في التطبيق. لا توجد أي مفاتيح في هذا المستودع ولا في ملفات البناء.

## البيانات (غير مرفقة)

- [PlantVillage](https://github.com/spMohanty/PlantVillage-Dataset): 54,305 صورة مختبرية، 38 صنفاً.
- [PlantDoc](https://github.com/pratikkayal/PlantDoc-Dataset): صور حقيقية من الحقل، استُخدمت للضبط الدقيق والتقييم على الواقع.
- [iNaturalist](https://www.inaturalist.org): صور من الحقل استُخدمت لتسمية نوع النبات فقط؛ راجع [`desktop/TRAINING_DATA.md`](desktop/TRAINING_DATA.md).

ضعهما في `desktop/PlantVillage-Dataset/` و`desktop/PlantDoc-Dataset/` لإعادة التدريب أو التقييم.

## الاختبارات

الإصدارات وطريقة الإعداد: [`desktop/TEST_ENVIRONMENT.md`](desktop/TEST_ENVIRONMENT.md).

</div>

```bash
cd desktop && python -m unittest tests.test_plant_data tests.test_desktop   # 56 tests
cd mobile && flutter test                                                    # 104 tests (3 need a sync server and are skipped)
```
