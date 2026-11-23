# 🌿 كشف أمراض النبات: التشغيل على جهازك (Windows + RTX 3050)

TensorFlow بطّل يدعم كرت الشاشة على Windows مباشرة من بعد إصدار 2.10. عشان هيك منشغّل المشروع جوا **WSL2**، وهو Linux (Ubuntu) بيشتغل جوا Windows وبيوصل لكرت الشاشة عادي.

**ملفات المشروع:**

| الملف | شو هو |
|---|---|
| `plant_disease_detection.ipynb` | الـ notebook الكامل: البيانات، التدريب، التقييم، الواجهة |
| `app.py` | واجهة offline بتشغّل الموديل المحفوظ بدون ما تفتح الـ notebook |
| `requirements.txt` | المكتبات المطلوبة |
| `README.md` | هالملف |

---

## 1. حدّث تعريف كرت الشاشة (على Windows)

- نزّل آخر تعريف لكرتك من موقع NVIDIA أو من تطبيق **NVIDIA App** (Game Ready أو Studio، الاتنين بيمشوا). لازم يكون إصداره **528.33 أو أحدث**.
- للتأكد، افتح **PowerShell** واكتب:

```powershell
nvidia-smi
```

لازم يطلعلك اسم الكرت (RTX 3050) ورقم إصدار التعريف.

> ⚠️ لا تثبّت أي تعريف NVIDIA جوا Ubuntu. تعريف Windows بيوصل لـ WSL لحاله.

## 2. ثبّت WSL2 و Ubuntu 24.04

افتح **PowerShell كـ Administrator** (كليك يمين ← Run as administrator):

```powershell
wsl --install -d Ubuntu-24.04
```

- اعمل **Restart** للجهاز إذا طلب منك.
- بعد الـ restart بتفتح نافذة Ubuntu وبتطلب **اسم مستخدم وكلمة سر**. كلمة السر ما بتبيّن وإنت عم تكتبها، وهاد طبيعي. احفظها لأنك رح تحتاجها مع `sudo`.
- إذا كان عندك WSL من قبل، حدّثه بـ `wsl --update`.
- للتأكد إنو النسخة 2: اكتب `wsl -l -v`، ولازم يطلع جنب Ubuntu-24.04 الرقم **2**.

> ليش 24.04 بالذات؟ إصدار Ubuntu الأحدث (26.04) جاي مع Python 3.14، و TensorFlow لسا ما بيدعمه (بيدعم لحد 3.13). أما 24.04 فجاي مع Python 3.12.

## 3. جهّز Ubuntu

افتح **Ubuntu 24.04** من قائمة Start واكتب:

```bash
nvidia-smi
sudo apt update
sudo apt install -y python3-venv python3-pip git
```

أول أمر لازم يطلّع كرت RTX 3050 كمان من جوا Ubuntu.

## 4. اعمل مجلد المشروع وحط فيه الملفات

```bash
mkdir -p ~/plant-disease
cd ~/plant-disease
explorer.exe .
```

رح تفتحلك نافذة Windows Explorer على المجلد. انسخ فيها الملفات الأربعة (بعد ما تفك الـ zip).

> ⚠️ **خلّي المشروع جوا Ubuntu** (`~/plant-disease`)، مش على `C:` (يعني مش تحت `/mnt/c/...`). قراءة 54 ألف صورة من قرص Windows عن طريق WSL أبطأ بكتير.

## 5. البيئة الافتراضية والمكتبات

```bash
cd ~/plant-disease
python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt
```

التحميل كبير (عدة GB، لأنو `tensorflow[and-cuda]` بينزّل مكتبات CUDA معه)، فبياخد وقت.

**كل مرة بتفتح فيها Ubuntu** لتشتغل على المشروع:

```bash
cd ~/plant-disease
source .venv/bin/activate
```

بتعرف إنو البيئة شغالة لما تشوف `(.venv)` ببداية السطر.

## 6. تأكد إنو TensorFlow شايف الكرت

```bash
python -c "import tensorflow as tf; print(tf.config.list_physical_devices('GPU'))"
```

النتيجة الصح:

```
[PhysicalDevice(name='/physical_device:GPU:0', device_type='GPU')]
```

إذا طلع `[]` روح على قسم **المشاكل** تحت.

## 7. شغّل الـ notebook

**الطريقة الأولى: Jupyter Lab**

```bash
jupyter lab
```

رح يطبعلك رابط بيبدأ بـ `http://localhost:8888/lab?token=...`. افتحه بمتصفحك على Windows (Ctrl + كليك عليه).

**الطريقة التانية: VS Code**

1. ثبّت إضافتي **WSL** و **Jupyter** بـ VS Code.
2. من Ubuntu، وإنت بمجلد المشروع، اكتب `code .`
3. افتح الـ notebook، ومن **Select Kernel** اختار **Python Environments ← .venv**.

بعدها شغّل الخلايا بالترتيب. بالخطوة 3 بتنزل البيانات (حوالي 1 GB) لجوا مجلد المشروع.

> 💡 لتشوف استهلاك كرت الشاشة وقت التدريب، افتح نافذة Ubuntu تانية واكتب `watch -n 1 nvidia-smi`.

## 8. شغّل الواجهة offline

بعد الخطوة 11 بالـ notebook، رح يكون بالمجلد `plant_disease_model.keras` و `class_names.json`. بعدها:

```bash
python app.py
```

وافتح `http://localhost:7860` بالمتصفح. بتشتغل **بدون إنترنت**، ولتوقفها اضغط `Ctrl + C`.

> إذا عندك الموديل اللي دربته على Colab، انسخ الملفين لمجلد المشروع وشغّل `app.py` مباشرة بدون ما تعيد التدريب. إذا طلع خطأ بتحميل الموديل (بسبب اختلاف إصدار TensorFlow)، درّبه من جديد على جهازك.

---

## مشاكل شائعة

**TensorFlow ما شايف الكرت (طلع `[]`):**
1. حدّث تعريف NVIDIA على Windows (الخطوة 1).
2. بـ PowerShell: `wsl --update` وبعدين `wsl --shutdown`، ورجّع افتح Ubuntu.
3. تأكد إنك ثبّتت `tensorflow[and-cuda]` مش `tensorflow` بس: `pip list | grep nvidia` لازم يطلّع كذا مكتبة `nvidia-...`.

**خطأ `ResourceExhaustedError` أو `OOM`:** ذاكرة كرت الشاشة خلصت. بالخطوة 2 بالـ notebook خلّي `BATCH_SIZE = 16`، واعمل **Restart Kernel** وشغّل من الأول.

**الـ kernel بيموت (Kernel died) أو الجهاز بيعلّق:** WSL بياخد بشكل افتراضي لحد نص ذاكرة الجهاز (RAM). سكّر البرامج التانية، أو زيد الذاكرة بملف `C:\Users\<اسمك>\.wslconfig`:

```ini
[wsl2]
memory=12GB
```

وبعدين `wsl --shutdown` بـ PowerShell.

**التدريب بطيء والكرت مش مشغول كتير (بـ `nvidia-smi`):** تأكد إنو المشروع جوا `~/plant-disease` مش تحت `/mnt/c`.

**المنفذ مشغول (port already in use):** `python app.py --port 8000`، أو سكّر نسخة الواجهة اللي شغالة بالـ notebook (`demo.close()`).

**وين ملفاتي من Windows؟** بالـ Explorer اكتب `\\wsl$\Ubuntu-24.04\home\<اسم المستخدم بـ Ubuntu>\plant-disease`، أو من Ubuntu اكتب `explorer.exe .`. من هون بتاخد الرسومات والموديل للتقرير.
