# 🌿 طبيب النبات (Plant Doctor)

تطبيق Android بيصوّر ورقة نبات وبيحدد إذا كانت سليمة أو شو المرض اللي فيها، **بدون إنترنت**. بيستعمل موديل MobileNetV2 اللي دربناه على PlantVillage (38 صنف) بعد ما حوّلناه لـ TensorFlow Lite.

## الملفات

| الملف | شو هو |
|---|---|
| `lib/main.dart` | الواجهة: الكاميرا والمعرض، النتيجة، أعلى 3 احتمالات، اختيار اللغة |
| `lib/classifier.dart` | تحميل الموديل وتجهيز الصورة (224×224) وتشغيل التنبؤ |
| `lib/strings.dart` | نصوص الواجهة بالعربي والإنجليزي والتركي |
| `assets/plant_disease.tflite` | الموديل (بيطلع من `convert_tflite.py`) |
| `assets/labels.json` | أسماء الأصناف بالثلاث لغات (بيطلع من `convert_tflite.py`) |

## التشغيل

### 1. جهّز الموديل (بـ Ubuntu)

```bash
cd ~/plant-disease
source .venv/bin/activate
cp /mnt/c/Users/Owner/Downloads/convert_tflite.py .
python convert_tflite.py --out /mnt/c/Users/Owner/AndroidStudioProjects/plant_doctor/assets
```

لازم يطلع بالآخر إنو دقة موديل الموبايل قريبة كتير من دقة الموديل الأصلي.

### 2. كمّل المشروع (بـ PowerShell)

```powershell
cd C:\Users\Owner\AndroidStudioProjects\plant_doctor
flutter create --platforms=android --org com.plantdoctor .
(Get-Content android\app\build.gradle.kts) -replace 'minSdk = flutter.minSdkVersion', 'minSdk = 26' | Set-Content android\app\build.gradle.kts
flutter pub get
```

- `flutter create .` بيضيف ملفات Android الناقصة، وما بيلمس الملفات الموجودة.
- السطر التالت بيخلي أقل نسخة Android هي 8.0 (API 26)، لأنو مكتبة `tflite_flutter` بتحتاجها.

### 3. شغّل على الموبايل

1. على الموبايل: **Settings ← About phone** واضغط 7 مرات على **Build number** لتفتح **Developer options**.
2. من **Developer options** فعّل **USB debugging**.
3. وصّل الموبايل بالكابل ووافق على رسالة السماح.
4. بـ PowerShell:

```powershell
flutter devices
flutter run
```

أول تشغيل بياخد كم دقيقة لأنو Gradle بينزّل المكتبات.

### أو اعمل ملف APK

```powershell
flutter build apk --release
```

الملف بيطلع بـ `build\app\outputs\flutter-apk\app-release.apk`، وفيك تبعته لموبايلك وتثبّته.

## مشاكل ممكنة

- **`flutter` is not recognized**: ضيف `C:\Users\Owner\Downloads\flutter_windows_3.47.4-stable\flutter\bin` للـ PATH، أو شغّل الأوامر من `flutter_console.bat` اللي بنفس المجلد.
- **`minSdkVersion 21 cannot be smaller than version 26`**: السطر التالت بالخطوة 2 ما اشتغل. افتح `android\app\build.gradle.kts` وغيّر `minSdk = flutter.minSdkVersion` لـ `minSdk = 26`.
- **`Unable to load asset: assets/plant_disease.tflite`**: الخطوة 1 ما انعملت، أو الملفات مش بمجلد `assets`.
- **خطأ بتحميل الموديل على الموبايل** (بيظهر "ما قدرت حمّل الموديل"): شغّل `flutter run` وابعت الرسالة اللي بتطلع بالـ terminal.
