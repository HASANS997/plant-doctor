"""
🌿 واجهة كشف أمراض النبات — بتشتغل على جهازك بدون إنترنت، بثلاث لغات (العربية / English / Türkçe).

بتحتاج بنفس المجلد الملفين اللي بيطلعوا من الخطوة 11 بالـ notebook:
    plant_disease_model.keras
    class_names.json

التشغيل (من جوا البيئة الافتراضية):
    python app.py
وبعدين افتح بالمتصفح:  http://localhost:7860
لتوقفها: Ctrl + C

خيارات:
    python app.py --lang ar                 # لغة البداية: en (الافتراضية) أو ar أو tr
    python app.py --model tl_best.keras     # موديل تاني
    python app.py --port 8000               # منفذ تاني
    python app.py --host 0.0.0.0            # إذا المتصفح طلّع "refused to connect"

    python app.py --data my_data            # مجلد تاني للبيانات (النباتات، الفحوصات، العلاج...)

وإذا حطيت disease_info.json (نفس ملف تطبيق الموبايل) بنفس المجلد، بتطلع معلومات عن كل مرض تحت النتيجة.

مع كل نتيجة بيطلع وقت التحليل، وكل فحص بينحفظ بـ "سجل الفحوصات" تحت الصفحة، بالنبتة تبعه.
البيانات (النباتات، الفحوصات، خطط العلاج، التقدّم، التذكيرات) بداتابيز SQLite بمجلد plant_data_store
جنب app.py، بنفس الجداول اللي بيستعملها تطبيق الموبايل (plant_data/ و db/). السجل القديم (scan_history)
بينتقل لحاله أول مرة.

وتحت الصورة بتطلع خريطة حرارية (Grad-CAM): بتلوّن الأماكن بالورقة اللي اعتمد عليها الموديل بقراره.

فحص "هل هاي ورقة؟" على مرحلتين: لون أخضر كافي، وبعدين فاحص صغير (leaf_detector.json) بيقرأ خصائص الصورة
من جوا الموديل ويقرر إذا بتشبه ورقة. حط leaf_detector.json بنفس المجلد.

واختياري: فيك تضيف لحد 3 صور لأوراق تانية من نفس النبتة، والنتيجة بتنحسب من كل الصور مع بعض.
"""
import argparse
import base64
import hashlib
import html
import inspect
import json
import os
import sys
import time
from datetime import datetime, timedelta

import cv2
import numpy as np

import farm_ui    # حساب المزارع: تجهيز المزرعة (أول تشغيل) و"مزرعتي"
import sync_ui    # مؤشّر المزامنة السحابية ولوحة تسجيل الدخول
import garden_ui  # صفحة "حديقتي": النباتات، العلاج، التقدّم، التذكيرات
import dashboard_ui  # لوحة الكمبيوتر: الأرقام، جدول العناية، الرسومات وتقارير PDF
import ui_style   # شكل الموبايل: الثيم والبطاقات
import notify     # إشعارات ويندوز لتذكيرات العناية (زر الجرس)
from plant_data import PlantDoctorDb, Scan
from plant_data.entities import fit_to_species, plant_title, species_of
from plant_data.cloud_sync import SyncService
from plant_data.legacy import import_legacy

# ------------------------------------------------------------------ النصوص
LANGS = [("العربية", "ar"), ("English", "en"), ("Türkçe", "tr")]

UI = {
    "ar": {
        "title": "🌿 كشف أمراض النبات",
        "desc": "ارفع صورة لورقة نبات وحدة، والموديل بيحدد نوع النبتة وإذا كانت سليمة أو شو المرض اللي فيها. "
                "بيعرف 14 نوع نبات و38 صنف، وبيشتغل على جهازك بدون إنترنت.",
        "lang": "اللغة",
        "image": "صورة الورقة (أو الصق صورة بـ Ctrl+V)",
        "button": "افحص الورقة",
        "pred": "النتيجة",
        "healthy": "✅ الورقة سليمة",
        "disease": "⚠️ في مرض",
        "conf": "الثقة",
        "low": "الثقة منخفضة. جرّب صورة أوضح لورقة وحدة على خلفية بسيطة.",
        "empty": "ارفع صورة ورقة لتشوف النتيجة هون.",
        "not_leaf_title": "ما بيبيّن إنها ورقة نبات",
        "not_leaf_body": "الصورة ما بتشبه ورقة من النباتات اللي بيعرفها التطبيق. صوّر ورقة وحدة من قريب بحيث تعبّي أغلب الصورة، وبضو منيح.",
        "show_anyway": "اعرض النتيجة على كل حال",
        "not_leaf_note": "انتبه: الصورة ما بتشبه ورقة، فالنتيجة ممكن تكون غلط.",
        "about": "عن هالمرض",
        "what_to_do": "شو فيك تعمل؟",
        "care": "نصايح للعناية",
        "timing": "وقت التحليل",
        "model_time": "الموديل",
        "top3": "أعلى 3 احتمالات",
        "history": "📜 سجل الفحوصات",
        "tab_scan": "🔍 الفحص",
        "history_empty": "ما في فحوصات لسا. كل ورقة بتفحصها بتنحفظ هون.",
        "history_hint": "اضغط على أي فحص لتشوف تفاصيله.",
        "delete_one": "🗑️ امسح هالفحص",
        "clear": "امسح السجل",
        "clear_confirm": "أكيد، امسح كل الفحوصات",
        "cancel": "إلغاء",
        "gradcam": "🔥 وين اطّلع الموديل؟ (Grad-CAM)",
        "extras": "➕ صور إضافية لنفس النبتة (اختياري)",
        "extras_hint": "ضيف لحد 3 صور لأوراق تانية من نفس النبتة، والنتيجة بتنحسب من كل الصور مع بعض لتكون أدق.",
        "extras_max": "انحسبت أول 3 صور إضافية بس.",
        "photos": "📷 {k} من {n} صور بتقول نفس النتيجة.",
        "disagree": "الصور مش متفقة كلها. تأكد إنها من نفس النبتة، وجرّب صور أوضح.",
        "skipped": "({s} صورة ما بتشبه ورقة وما انحسبت)",
        "zoom_note": "🔍 زوم تلقائي: الموديل مش متأكد من الصورة كاملة، فانضافت أوضح منطقتين فيها للتحليل (المربعات بالخريطة الحرارية).",
        "manual_note": "✂️ التحليل انعمل على الجزء اللي حددته بس.",
        "pick_tip": "💡 لنتيجة أدق: افتح **حدد الورقة بنفسك** تحت الصورة، واضغط على زاويتين حوالين الورقة المريضة.",
        "auto_zoom": "🔍 زوم تلقائي على أوضح ورقة",
        "pick_title": "✂️ حدد الورقة بنفسك (اختياري)",
        "pick_hint": "اضغط على زاويتين متقابلتين حوالين الورقة اللي بدك تفحصها، والتحليل بيصير على هالجزء بس.",
        "pick_second": "تمام، هلق اضغط على الزاوية المقابلة.",
        "pick_done": "✅ انحدد الجزء. اضغط زاويتين جداد لتغيّره.",
        "pick_clear": "ألغِ التحديد",
        "gradcam_note": "الأحمر والأصفر = الأماكن اللي اعتمد عليها الموديل أكتر ليقرّر **{label}**، والأزرق = أماكن ما أثّرت كتير.",
    },
    "en": {
        "title": "🌿 Plant Disease Detection",
        "desc": "Upload a photo of a single plant leaf. The model identifies the plant and whether the leaf is healthy "
                "or which disease it has. It knows 14 plant species and 38 classes, and runs offline on this computer.",
        "lang": "Language",
        "image": "Leaf photo (or paste one with Ctrl+V)",
        "button": "Analyze leaf",
        "pred": "Prediction",
        "healthy": "✅ Healthy leaf",
        "disease": "⚠️ Disease detected",
        "conf": "Confidence",
        "low": "Low confidence. Try a clearer photo of a single leaf on a plain background.",
        "empty": "Upload a leaf photo to see the result here.",
        "not_leaf_title": "This doesn't look like a plant leaf",
        "not_leaf_body": "This doesn't look like a leaf of the plants the app knows. Take a close photo of a single leaf that fills most of the frame, in good light.",
        "show_anyway": "Show the result anyway",
        "not_leaf_note": "Note: this photo doesn't look like a leaf, so the result may be wrong.",
        "about": "About this disease",
        "what_to_do": "What can you do?",
        "care": "Care tips",
        "timing": "Analysis time",
        "model_time": "Model",
        "top3": "Top 3 predictions",
        "history": "📜 Scan history",
        "tab_scan": "🔍 Diagnose",
        "history_empty": "No scans yet. Every leaf you analyze is saved here.",
        "history_hint": "Click a scan to see its details.",
        "delete_one": "🗑️ Delete this scan",
        "clear": "Clear history",
        "clear_confirm": "Yes, delete all scans",
        "cancel": "Cancel",
        "gradcam": "🔥 Where did the model look? (Grad-CAM)",
        "extras": "➕ More photos of the same plant (optional)",
        "extras_hint": "Add up to 3 photos of other leaves from the same plant; the result is combined from all photos for more accuracy.",
        "extras_max": "Only the first 3 extra photos were used.",
        "photos": "📷 {k} of {n} photos give the same result.",
        "disagree": "The photos don't all agree. Make sure they're from the same plant and try clearer photos.",
        "skipped": "({s} photo(s) didn't look like a leaf and weren't counted)",
        "zoom_note": "🔍 Auto zoom: the model wasn't sure about the whole photo, so its 2 clearest regions were added to the analysis (the boxes on the heatmap).",
        "manual_note": "✂️ Only the part you selected was analyzed.",
        "pick_tip": "💡 For a better result: open **Select the leaf yourself** under the photo and click two corners around the sick leaf.",
        "auto_zoom": "🔍 Auto zoom on the clearest leaf",
        "pick_title": "✂️ Select the leaf yourself (optional)",
        "pick_hint": "Click two opposite corners around the leaf you want to check; only that part will be analyzed.",
        "pick_second": "Good, now click the opposite corner.",
        "pick_done": "✅ Area selected. Click two new corners to change it.",
        "pick_clear": "Clear selection",
        "gradcam_note": "Red and yellow = the areas the model relied on most to decide **{label}**; blue = areas that mattered little.",
    },
    "tr": {
        "title": "🌿 Bitki Hastalığı Tespiti",
        "desc": "Tek bir bitki yaprağının fotoğrafını yükleyin. Model bitkiyi ve yaprağın sağlıklı olup olmadığını "
                "ya da hangi hastalığa sahip olduğunu belirler. 14 bitki türünü ve 38 sınıfı tanır, "
                "internet olmadan bu bilgisayarda çalışır.",
        "lang": "Dil",
        "image": "Yaprak fotoğrafı (veya Ctrl+V ile yapıştırın)",
        "button": "Yaprağı analiz et",
        "pred": "Tahmin",
        "healthy": "✅ Yaprak sağlıklı",
        "disease": "⚠️ Hastalık tespit edildi",
        "conf": "Güven",
        "low": "Güven düşük. Sade bir arka plan üzerinde tek bir yaprağın daha net bir fotoğrafını deneyin.",
        "empty": "Sonucu burada görmek için bir yaprak fotoğrafı yükleyin.",
        "not_leaf_title": "Bu bir bitki yaprağına benzemiyor",
        "not_leaf_body": "Bu, uygulamanın tanıdığı bitkilerden birinin yaprağına benzemiyor. Tek bir yaprağı, karenin çoğunu dolduracak şekilde, iyi ışıkta yakından çekin.",
        "show_anyway": "Sonucu yine de göster",
        "not_leaf_note": "Not: Bu fotoğraf yaprağa benzemiyor, bu yüzden sonuç yanlış olabilir.",
        "about": "Bu hastalık hakkında",
        "what_to_do": "Ne yapabilirsiniz?",
        "care": "Bakım önerileri",
        "timing": "Analiz süresi",
        "model_time": "Model",
        "top3": "En olası 3 sonuç",
        "history": "📜 Tarama geçmişi",
        "tab_scan": "🔍 Teşhis",
        "history_empty": "Henüz tarama yok. Analiz ettiğiniz her yaprak burada saklanır.",
        "history_hint": "Ayrıntılarını görmek için bir taramaya tıklayın.",
        "delete_one": "🗑️ Bu taramayı sil",
        "clear": "Geçmişi temizle",
        "clear_confirm": "Evet, tüm taramaları sil",
        "cancel": "İptal",
        "gradcam": "🔥 Model nereye baktı? (Grad-CAM)",
        "extras": "➕ Aynı bitkiden ek fotoğraflar (isteğe bağlı)",
        "extras_hint": "Aynı bitkinin diğer yapraklarından en fazla 3 fotoğraf ekleyin; daha doğru sonuç için tüm fotoğraflar birlikte değerlendirilir.",
        "extras_max": "Yalnızca ilk 3 ek fotoğraf kullanıldı.",
        "photos": "📷 {n} fotoğraftan {k} tanesi aynı sonucu veriyor.",
        "disagree": "Fotoğrafların hepsi aynı sonucu vermiyor. Aynı bitkiden olduklarından emin olun ve daha net fotoğraflar deneyin.",
        "skipped": "(Yaprağa benzemeyen {s} fotoğraf hesaba katılmadı)",
        "zoom_note": "🔍 Otomatik yakınlaştırma: model fotoğrafın tamamından emin değildi, bu yüzden en net 2 bölgesi de analize eklendi (ısı haritasındaki kutular).",
        "manual_note": "✂️ Yalnızca seçtiğiniz bölüm analiz edildi.",
        "pick_tip": "💡 Daha doğru bir sonuç için: fotoğrafın altındaki **Yaprağı kendiniz seçin** bölümünü açın ve hasta yaprağın etrafında iki köşeye tıklayın.",
        "auto_zoom": "🔍 En net yaprağa otomatik yakınlaştır",
        "pick_title": "✂️ Yaprağı kendiniz seçin (isteğe bağlı)",
        "pick_hint": "İncelemek istediğiniz yaprağın etrafında karşılıklı iki köşeye tıklayın; yalnızca o bölüm analiz edilir.",
        "pick_second": "Tamam, şimdi karşı köşeye tıklayın.",
        "pick_done": "✅ Bölüm seçildi. Değiştirmek için iki yeni köşeye tıklayın.",
        "pick_clear": "Seçimi kaldır",
        "gradcam_note": "Kırmızı ve sarı = modelin **{label}** kararını verirken en çok dayandığı bölgeler; mavi = pek etkisi olmayan bölgeler.",
    },
}

# اسم النبتة: الجزء قبل "___" باسم المجلد  →  (عربي، إنجليزي، تركي)
PLANTS = {
    "Apple": ("تفاح", "Apple", "Elma"),
    "Blueberry": ("توت أزرق", "Blueberry", "Yaban mersini"),
    "Cherry_(including_sour)": ("كرز", "Cherry", "Kiraz"),
    "Corn_(maize)": ("ذرة", "Corn", "Mısır"),
    "Grape": ("عنب", "Grape", "Üzüm"),
    "Orange": ("برتقال", "Orange", "Portakal"),
    "Peach": ("دراق", "Peach", "Şeftali"),
    "Pepper,_bell": ("فلفل حلو", "Bell pepper", "Dolmalık biber"),
    "Potato": ("بطاطا", "Potato", "Patates"),
    "Raspberry": ("توت العليق", "Raspberry", "Ahududu"),
    "Soybean": ("فول الصويا", "Soybean", "Soya fasulyesi"),
    "Squash": ("كوسا", "Squash", "Kabak"),
    "Strawberry": ("فراولة", "Strawberry", "Çilek"),
    "Tomato": ("بندورة", "Tomato", "Domates"),
}

# اسم المرض: الجزء بعد "___"  →  (عربي، إنجليزي، تركي)
DISEASES = {
    "healthy": ("سليمة", "Healthy", "Sağlıklı"),
    "Apple_scab": ("جرب التفاح", "Apple scab", "Karaleke"),
    "Black_rot": ("العفن الأسود", "Black rot", "Siyah çürüklük"),
    "Cedar_apple_rust": ("صدأ التفاح الأرزي", "Cedar apple rust", "Sedir-elma pası"),
    "Powdery_mildew": ("البياض الدقيقي", "Powdery mildew", "Külleme"),
    "Cercospora_leaf_spot Gray_leaf_spot": ("تبقع الأوراق الرمادي", "Gray leaf spot (Cercospora)",
                                            "Gri yaprak lekesi (Cercospora)"),
    "Common_rust_": ("الصدأ الشائع", "Common rust", "Yaygın pas"),
    "Northern_Leaf_Blight": ("لفحة الأوراق الشمالية", "Northern leaf blight", "Kuzey yaprak yanıklığı"),
    "Esca_(Black_Measles)": ("مرض الإسكا (الحصبة السوداء)", "Esca (black measles)", "Esca hastalığı"),
    "Leaf_blight_(Isariopsis_Leaf_Spot)": ("تبقع الأوراق (إيزاريوبسيس)", "Leaf blight (Isariopsis leaf spot)",
                                           "Yaprak lekesi (Isariopsis)"),
    "Haunglongbing_(Citrus_greening)": ("اخضرار الحمضيات", "Huanglongbing (citrus greening)",
                                        "Turunçgil yeşillenme hastalığı (HLB)"),
    "Bacterial_spot": ("التبقع البكتيري", "Bacterial spot", "Bakteriyel leke"),
    "Early_blight": ("اللفحة المبكرة", "Early blight", "Erken yanıklık"),
    "Late_blight": ("اللفحة المتأخرة", "Late blight", "Geç yanıklık (mildiyö)"),
    "Leaf_scorch": ("احتراق الأوراق", "Leaf scorch", "Yaprak yanıklığı"),
    "Leaf_Mold": ("عفن الأوراق", "Leaf mold", "Yaprak küfü"),
    "Septoria_leaf_spot": ("تبقع السبتوريا", "Septoria leaf spot", "Septoria yaprak lekesi"),
    "Spider_mites Two-spotted_spider_mite": ("العنكبوت الأحمر", "Spider mites (two-spotted)",
                                             "Kırmızı örümcek (iki noktalı)"),
    "Target_Spot": ("التبقع الهدفي", "Target spot", "Hedef leke"),
    "Tomato_Yellow_Leaf_Curl_Virus": ("فيروس تجعد واصفرار الأوراق", "Yellow leaf curl virus",
                                      "Sarı yaprak kıvırcıklık virüsü"),
    "Tomato_mosaic_virus": ("فيروس الموزاييك", "Mosaic virus", "Mozaik virüsü"),
}
LANG_INDEX = {"ar": 0, "en": 1, "tr": 2}


def class_label(name, lang):
    """اسم الصنف باللغة المختارة، مثلاً Tomato___Late_blight → بندورة — اللفحة المتأخرة"""
    i = LANG_INDEX[lang]
    if "___" not in name:
        return name.replace("_", " ")
    plant, disease = name.split("___", 1)
    plant_txt = PLANTS[plant][i] if plant in PLANTS else plant.replace("_", " ").replace(",", "")
    disease_txt = DISEASES[disease][i] if disease in DISEASES else disease.replace("_", " ").strip()
    return f"{plant_txt} — {disease_txt}"


def wrap_dir(text, lang):
    # العربي من اليمين لليسار
    return f'<div dir="rtl" style="text-align:right">\n\n{text}\n\n</div>' if lang == "ar" else text


# ------------------------------------------------------------------ فحص "هل هاي ورقة؟"
# نفس القاعدة اللي بتطبيق الموبايل بالزبط (lib/classifier.dart):
# بكسل "نباتي" = تشبّع ≥ 0.10، سطوع ≥ 0.12، واللون (Hue) بين 35° و190° (أصفر مخضر لأخضر مزرق).
# معايَرة على 1520 صورة PlantVillage (كلها فوق 8.7%) و20 صورة مش أوراق (كلها تحت 6.6%).
MIN_PLANT_RATIO = 0.08


def plant_ratio(rgb):
    """نسبة البكسلات اللي لونها لون ورقة (0 لـ 1). rgb: صورة uint8 بالشكل (H, W, 3)."""
    x = rgb.astype(np.float32)
    r, g, b = x[..., 0], x[..., 1], x[..., 2]
    mx, mn = x.max(-1), x.min(-1)
    d = mx - mn
    s = np.where(mx > 0, d / np.maximum(mx, 1e-6), 0)
    v = mx / 255.0
    h = np.zeros_like(mx)
    nz = d > 0
    rm = nz & (mx == r)
    gm = nz & (mx == g) & ~rm
    bm = nz & ~rm & ~gm
    h[rm] = 60 * (((g - b)[rm] / d[rm]) % 6)
    h[gm] = 60 * (((b - r)[gm] / d[gm]) + 2)
    h[bm] = 60 * (((r - g)[bm] / d[bm]) + 4)
    plant = nz & (s >= 0.10) & (v >= 0.12) & (h >= 35) & (h <= 190)
    return float(plant.mean())


class LeafDetector:
    """فاحص "ورقة ولا لأ" (leaf_detector.json): logistic regression على الـ 1280 خاصية اللي بتطلع من
    GlobalAveragePooling بالموديل. تدرّب على 1239 صورة أوراق (PlantVillage + صور حقيقية من PlantDoc)
    و1072 صورة مش أوراق (ناس، حيوانات، أغراض، أكل، أماكن...).
    النتيجة = الخصائص · w + b، والصورة بتشبه ورقة إذا النتيجة ≥ threshold."""

    def __init__(self, path):
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        self.w = np.asarray(d["w"], np.float32)
        self.b = float(d["b"])
        self.threshold = float(d["threshold"])
        self.fingerprint = d.get("model_fingerprint")
        # الموديل اللي الفاحص متدرّب على خصائصه، إذا الموديل الأساسي تدرّب تدريب إضافي (finetune_plantdoc.py)
        fm = d.get("feature_model")
        self.feature_model = os.path.join(os.path.dirname(os.path.abspath(path)), fm) if fm else None

    def score(self, features):
        return float(np.dot(np.asarray(features, np.float32), self.w) + self.b)

    def matches(self, dense_kernel):
        """الفاحص متدرّب على موديل معيّن: منتأكد إنو نفس الموديل (من أوزان آخر طبقة)."""
        fp = hashlib.sha1(np.asarray(dense_kernel, np.float32).round(4).tobytes()).hexdigest()[:16]
        return self.fingerprint is None or fp == self.fingerprint


def make_predictor(model, keras):
    """بيرجّع predict(x) → (الاحتمالات، الخصائص) بتشغيلة وحدة. الخصائص = مخرج GlobalAveragePooling.
    x: مصفوفة (n, 224, 224, 3) float32 → (n, 38) و (n, 1280). إذا الموديل مش بهالشكل، بيرجّع None."""
    chain = [l for l in model.layers
             if not isinstance(l, keras.layers.InputLayer) and "augmentation" not in l.name]
    pools = [i for i, l in enumerate(chain) if isinstance(l, keras.layers.GlobalAveragePooling2D)]
    if not pools:
        return None
    feat, head = chain[:pools[-1] + 1], chain[pools[-1] + 1:]

    def predict(x):
        h = x
        for layer in feat:
            h = layer(h, training=False)
        p = h
        for layer in head:
            p = layer(p, training=False)
        return np.asarray(p), np.asarray(h)

    # تأكد إنو التقسيم بيعطي نفس نتيجة الموديل
    size = model.input_shape[1]
    probe = (np.random.default_rng(0).random((2, size, size, 3)) * 255).astype("float32")
    if np.abs(predict(probe)[0] - np.asarray(model(probe, training=False))).max() > 1e-3:
        return None
    return predict


LEAF_CUT = "block_13_project_BN"


def make_leaf_branch(model, feature_model, keras, cut=LEAF_CUT):
    """موديل Keras بمخرجين: [احتمالات model، خصائص feature_model] بتشغيلة وحدة.
    finetune_plantdoc.py بيدرّب بس آخر بلوكات MobileNetV2 (من block_14)، فأول الشبكة نفسه بالموديلين.
    فاحص الأوراق متدرّب على خصائص الموديل القديم، فمنشغّل أول الشبكة مرة وحدة، وبعدين الذيلين:
    الجديد للتشخيص والقديم لفاحص الأوراق. إذا الموديلين مش بهالشكل بيطلّع ValueError."""
    def parts(m):
        chain = [l for l in m.layers
                 if not isinstance(l, keras.layers.InputLayer) and "augmentation" not in l.name]
        bi = next(i for i, l in enumerate(chain) if isinstance(l, keras.Model))
        return chain[:bi], chain[bi], chain[bi + 1:]

    pre, base, post = parts(model)
    _, base_o, post_o = parts(feature_model)
    names = [l.name for l in base.layers]
    if cut not in names or [l.name for l in base_o.layers] != names:
        raise ValueError("الموديلين مش نفس الشبكة")
    for a, b in zip(base.layers[:names.index(cut) + 1], base_o.layers):
        if any(not np.array_equal(np.asarray(x), np.asarray(y)) for x, y in zip(a.weights, b.weights)):
            raise ValueError(f"أول الشبكة مش نفسه بالموديلين ({a.name})")
    if not any(isinstance(l, keras.layers.GlobalAveragePooling2D) for l in post_o):
        raise ValueError("الموديل القديم ما فيه GlobalAveragePooling")
    pool = keras.layers.GlobalAveragePooling2D(name="leaf_pool")   # طبقة جديدة: الاسم القديم مستعمل بالموديل الجديد
    head = keras.Model(base.input, base.get_layer(cut).output, name="shared")
    tail = keras.Model(base.get_layer(cut).output, base.output, name="tail")
    tail_o = keras.Model(base_o.get_layer(cut).output, base_o.output, name="leaf_tail")

    inp = keras.Input(shape=model.input_shape[1:], name="image")
    x = inp
    for layer in pre:
        x = layer(x)
    h = head(x)
    probs = tail(h)
    for layer in post:
        probs = layer(probs)
    feats = pool(tail_o(h))
    branch = keras.Model(inp, [probs, feats], name=f"{model.name}_leaf_branch")

    # تأكد إنو بيعطي نفس النتيجة بالزبط متل الموديلين لحالهم
    size = model.input_shape[1]
    probe = (np.random.default_rng(0).random((2, size, size, 3)) * 255).astype("float32")
    p, f = branch(probe, training=False)
    ref = make_predictor(feature_model, keras)
    if (ref is None or np.abs(np.asarray(p) - np.asarray(model(probe, training=False))).max() > 1e-3
            or np.abs(np.asarray(f) - ref(probe)[1]).max() > 1e-3):
        raise ValueError("النتيجة مش مطابقة للموديلين")
    return branch


def make_branch_predictor(branch):
    """predict(x) → (الاحتمالات، الخصائص) من make_leaf_branch."""
    def predict(x):
        p, f = branch(x, training=False)
        return np.asarray(p), np.asarray(f)
    return predict


def leaf_from_feature_model(det, model, keras):
    """إذا الفاحص متدرّب على الموديل القديم (det.feature_model) → (det، branch)، وإلا None."""
    if not det.feature_model or not os.path.exists(det.feature_model):
        return None
    try:
        fm = keras.models.load_model(det.feature_model)
        dense = [l for l in fm.layers if isinstance(l, keras.layers.Dense)][-1]
        if not det.matches(dense.kernel):
            return None
        return det, make_leaf_branch(model, fm, keras)
    except Exception as e:
        print(f"ℹ️ ما قدرت شغّل فاحص الأوراق على {det.feature_model}: {e}")
        return None


# ------------------------------------------------------------------ معلومات المرض
def load_disease_info(path):
    """disease_info.json (نفس ملف تطبيق الموبايل). إذا مش موجود، الواجهة بتشتغل بدون معلومات."""
    if not os.path.exists(path):
        print(f"ℹ️ ما لقيت {path}، الواجهة رح تشتغل بدون معلومات الأمراض.")
        return None
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def info_md(info, class_name, lang):
    if not info:
        return ""
    t = UI[lang]
    key = class_name.split("___", 1)[1] if "___" in class_name else class_name
    d = info["diseases"].get(key)
    if not d:
        return ""
    healthy = d["type"] == "healthy"
    lines = [f"#### {t['care'] if healthy else t['about']}"]
    if not healthy:
        type_name = info["types"].get(d["type"], {}).get(lang, d["type"])
        lines.append(f"`{type_name}`")
    lines.append(d["symptoms"].get(lang) or d["symptoms"]["en"])
    if not healthy:
        lines.append(f"**{t['what_to_do']}**")
    lines.append("\n".join(f"- {tip}" for tip in (d["tips"].get(lang) or d["tips"]["en"])))
    return wrap_dir("\n\n".join(lines), lang)




def ltr(text):
    """أرقام وتواريخ جوا نص عربي: منعزلها كنص من اليسار لليمين، وإلا "37 ms" بتطلع "ms 37"."""
    return f"⁦{text}⁩"


def timing_line(lang, total_ms, model_ms, device="", n=1):
    """سطر وقت التحليل: الوقت كامل (تصغير الصور + فحص اللون + الموديل) ووقت الموديل لكل صورة."""
    t = UI[lang]
    dev = f" ({device})" if device else ""
    per = f" × {n}" if n > 1 else ""
    return (f"⏱️ {t['timing']}: {ltr(f'{total_ms:.0f} ms')} · "
            f"{t['model_time']}: {ltr(f'{model_ms:.0f} ms{per}{dev}')}")


MAX_EXTRAS = 3


def to_rgb(img):
    """أي صورة (رمادي، RGBA من PNG...) → RGB uint8."""
    img = np.asarray(img)
    if img.ndim == 2:
        img = np.stack([img] * 3, -1)
    if img.shape[-1] == 4:
        img = img[..., :3]
    return img.astype(np.uint8, copy=False)


def gallery_images(value):
    """قيمة Gallery (قائمة (صورة، وصف)) → قائمة صور RGB."""
    out = []
    for item in value or []:
        img = item[0] if isinstance(item, (list, tuple)) else item
        if isinstance(img, np.ndarray):
            out.append(to_rgb(img))
    return out


# ------------------------------------------------------------------ الزوم
# زوم تلقائي: إذا الموديل مش متأكد (< 60%) أو الصورة مش "ورقة واضحة" (نتيجة الفاحص < 2)، منجرّب
# 13 قطعة من الصورة (4 مربعات بحجم 75% + 9 بحجم 50%)، مناخد أكتر 2 الموديل متأكد فيهن (أعلى احتمال)،
# والنتيجة = 0.3 × الصورة كاملة + 0.7 × متوسط القطعتين (الصورة كاملة دايماً إلها وزن، فالزوم ما بيقدر يقلب
# النتيجة لحالو على قطعة غلط).
# الطريقة القديمة (أكتر 3 بتشبه ورقة حسب الفاحص، بلا وزن للصورة كاملة) كانت بتضر مع الموديل الجديد:
# PlantDoc test (225 صورة): الصنف 53.8% / النبتة 76.4% مقابل 60.0% / 80.4% بدون زوم.
# الإعدادات الجديدة انختارت على validation بس (352 صورة، نفس بلوك finetune_plantdoc.py):
#   validation: بدون زوم 61.6% / 81.0%، القديم 65.1% / 78.4%، الجديد 68.2% / 83.5%
#   test (ما انلمس وقت الاختيار): بدون زوم 60.0% / 80.4%، الجديد 59.6% / 80.4%  → تقريباً متل بدون زوم
#   PlantVillage (600 صورة مختبر): بدون زوم 96.7%، الجديد 97.7% (بيشتغل على 3.8% من الصور بس)
# فبيضل مطفي بالبداية (المربّع بالواجهة)، بس تشغيله ما عاد بينزّل الدقة.
# الصور الصغيرة (ضلعها الأقصر < 300 بكسل) ما منقصّها لنص، لأنو القطعة بتصير مغبّشة لما تتكبّر لـ 224.
ZOOM_CONF = 0.6
ZOOM_LEAF = 2.0
ZOOM_TOP = 2
ZOOM_FULL_WEIGHT = 0.3
ZOOM_MIN_CROP = 150


def zoom_combine(full, crop_probs):
    """الصورة كاملة + احتمالات القطع → (الاحتمالات النهائية، أرقام القطع المختارة ضمن crop_probs)."""
    crop_probs = np.asarray(crop_probs)
    best = np.argsort(-crop_probs.max(1), kind="stable")[:ZOOM_TOP]
    p = ZOOM_FULL_WEIGHT * np.asarray(full) + (1 - ZOOM_FULL_WEIGHT) * crop_probs[best].mean(0)
    return p, best


def zoom_boxes(h, w):
    """مربعات الزوم (x0, y0, x1, y1) بالبكسل: الصورة كاملة + شبكة 2×2 بحجم 75% + شبكة 3×3 بحجم 50% من الضلع الأقصر
    (الشبكة التانية بس إذا القطعة ≥ ZOOM_MIN_CROP بكسل)."""
    s = min(h, w)
    boxes = [(0, 0, w, h)]
    for frac, n in ((0.75, 2), (0.5, 3)):
        c = int(s * frac)
        if n == 3 and c < ZOOM_MIN_CROP:
            continue
        for yi in range(n):
            for xi in range(n):
                y = int((h - c) * yi / (n - 1))
                x = int((w - c) * xi / (n - 1))
                boxes.append((x, y, x + c, y + c))
    return boxes


def crop_box(img, crop):
    """crop = (x0, y0, x1, y1) كنسب من 0 لـ 1 → المربع بالبكسل (مصحّح ليضل جوا الصورة)."""
    h, w = img.shape[:2]
    x0, y0, x1, y1 = crop
    x0, x1 = sorted((int(round(x0 * w)), int(round(x1 * w))))
    y0, y1 = sorted((int(round(y0 * h)), int(round(y1 * h))))
    x0, y0 = max(0, x0), max(0, y0)
    x1, y1 = min(w, max(x1, x0 + 8)), min(h, max(y1, y0 + 8))
    return x0, y0, x1, y1


def focus_overlay(img, cam, cam_box=None, boxes=(), max_side=640):
    """الخريطة الحرارية على الصورة. إذا التحليل كان من جزء من الصورة (زوم أو تحديد يدوي)، الباقي بيغمق
    والجزء بيتلوّن، والمربعات التانية بتنرسم حدودها."""
    h, w = img.shape[:2]
    if cam_box is None or tuple(cam_box) == (0, 0, w, h):
        return heatmap_overlay(img, cam, max_side=max_side)
    scale = min(1.0, max_side / max(h, w))
    base = cv2.resize(img, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA) if scale < 1 else img.copy()
    out = (base.astype("float32") * 0.4).astype("uint8")
    def sc(b):
        return tuple(int(round(v * scale)) for v in b)
    x0, y0, x1, y1 = sc(cam_box)
    if x1 > x0 and y1 > y0:
        out[y0:y1, x0:x1] = heatmap_overlay(base[y0:y1, x0:x1], cam, max_side=10_000)
    for i, bx in reversed(list(enumerate(boxes))):   # الأبيض (الأوضح) آخر شي ليضل فوق الصفر
        bx0, by0, bx1, by1 = sc(bx)
        cv2.rectangle(out, (bx0 + 1, by0 + 1), (bx1 - 2, by1 - 2), (255, 255, 255) if i == 0 else (255, 214, 0), 2)
    return out


# ------------------------------------------------------------------ التنبؤ
def make_analyzer(model, class_names, img_size, info=None, top_k=5, device="", predictor=None, leaf=None):
    """predictor: من make_predictor (بيرجّع الاحتمالات والخصائص). leaf: LeafDetector أو None (بس فحص اللون)."""
    def predict(smalls):
        m0 = time.perf_counter()
        x = np.stack(smalls).astype("float32")
        if predictor is not None:
            probs, feats = predictor(x)
        else:
            # model(...) أسرع من model.predict(...) لصور قليلة، و np.asarray بيستنى الكرت يخلّص
            probs, feats = np.asarray(model(x, training=False)), None
        return probs, feats, (time.perf_counter() - m0) * 1000

    def resize(img):
        # صورة كبيرة (ضعف حجم الموديل أو أكتر): INTER_AREA بيحسب متوسط البكسلات، فبيشيل التشويش والتعرّج
        # اللي بيطلع لما نصغّر صورة موبايل كبيرة لـ 224. على صور الحقل الكبيرة: النبتة الصح من 37.8% لـ 39.9%.
        # (جرّبنا فلاتر إزالة تشويش كمان: median و NL-means خرّبوا النتيجة، و bilateral ما فرق.)
        big = min(img.shape[:2]) >= 2 * img_size
        return cv2.resize(img, (img_size, img_size), interpolation=cv2.INTER_AREA if big else cv2.INTER_LINEAR)

    def analyze(images, lang, show_anyway=False, crop=None, auto_zoom=True):
        """images: صورة وحدة، أو قائمة صور لأوراق من نفس النبتة (الأولى هي الأساسية).
        crop: مربع حدده المستخدم على الصورة الأساسية (x0, y0, x1, y1 كنسب من 0 لـ 1) أو None.
        auto_zoom: زوم تلقائي على أوضح الأوراق لما الصورة مش واضحة.
        بيرجّع dict فيه: scores (للـ Label)، status و info (Markdown)، not_leaf (True/False).
        ولما في نتيجة كمان: top، plant_ratio، model_ms (لكل تشغيلة)، total_ms، hash، main_hash، input و source
        (اللي منعمل عليه Grad-CAM)، focus (المناطق اللي انحللت)، best_index، photos، agree."""
        t = UI[lang]
        if images is None or isinstance(images, np.ndarray):
            images = [] if images is None else [images]
        images = [to_rgb(im) for im in images if im is not None]
        if not images:
            return {"scores": None, "status": wrap_dir(t["empty"], lang), "info": "", "not_leaf": False}
        start = time.perf_counter()
        main_hash = hashlib.md5(resize(images[0]).tobytes()).hexdigest()[:16]
        # الصورة الأساسية: إذا في مربع محدد، منحلل جوّاته بس
        offsets = [(0, 0)] * len(images)
        manual = None
        if crop is not None:
            manual = crop_box(images[0], crop)
            x0, y0, x1, y1 = manual
            images = [images[0][y0:y1, x0:x1].copy()] + images[1:]
            offsets[0] = (x0, y0)
        smalls = [resize(im) for im in images]
        ratios = [plant_ratio(sm) for sm in smalls]
        probs_full, feats_full, ms = predict(smalls)
        runs, run_ms = len(smalls), ms
        leaf_scores = [leaf.score(f) if (leaf is not None and feats_full is not None) else None
                       for f in (feats_full if feats_full is not None else [None] * len(smalls))]
        # هل بتشبه ورقة؟ لون أخضر كافي، وفاحص الأوراق (إذا موجود) موافق
        leafy = [ratios[i] >= MIN_PLANT_RATIO and (leaf_scores[i] is None or leaf_scores[i] >= leaf.threshold)
                 for i in range(len(images))]
        # منحسب بس الصور اللي بتشبه أوراق. إذا ولا وحدة، منسأل "اعرض النتيجة على كل حال"
        used = [i for i in range(len(images)) if leafy[i]]
        not_leaf = not used
        if not_leaf and not show_anyway:
            status = f"### 🍂 {t['not_leaf_title']}\n{t['not_leaf_body']}"
            return {"scores": None, "status": wrap_dir(status, lang), "info": "", "not_leaf": True}
        if not_leaf:
            used = list(range(len(images)))

        per_image, focus = [], {}
        for i in used:
            p = probs_full[i]
            h, w = images[i].shape[:2]
            ox, oy = offsets[i]
            f = {"mode": "manual" if (i == 0 and manual is not None) else "whole", "boxes": [], "input": smalls[i],
                 "cam_box": manual if (i == 0 and manual is not None) else None}
            if i == 0 and manual is not None:
                f["boxes"] = [manual]
            elif (auto_zoom and leaf is not None and feats_full is not None
                  and (p.max() < ZOOM_CONF or leaf_scores[i] < ZOOM_LEAF)):
                boxes = zoom_boxes(h, w)
                crops = [smalls[i]] + [resize(images[i][y0:y1, x0:x1]) for x0, y0, x1, y1 in boxes[1:]]
                cp, cf, ms = predict(crops[1:])
                runs, run_ms = runs + len(crops) - 1, run_ms + ms
                p, best = zoom_combine(p, cp)
                best = best + 1                      # أرقام ضمن boxes / crops (0 = الصورة كاملة)
                shift = lambda b: (b[0] + ox, b[1] + oy, b[2] + ox, b[3] + oy)
                f = {"mode": "zoom", "boxes": [shift(boxes[k]) for k in best], "input": crops[best[0]],
                     "cam_box": shift(boxes[best[0]])}
            per_image.append(p)
            focus[i] = f
        all_probs = per_image
        probs = np.mean(all_probs, axis=0)          # متوسط احتمالات كل الصور
        model_ms = run_ms / max(1, runs)
        top = probs.argsort()[::-1][:top_k]
        scores = {class_label(class_names[i], lang): float(probs[i]) for i in top}
        best, conf = class_names[top[0]], float(probs[top[0]])
        agree = sum(int(p.argmax()) == int(top[0]) for p in all_probs)
        total_ms = (time.perf_counter() - start) * 1000

        verdict = t["healthy"] if best.endswith("___healthy") else t["disease"]
        headline = f"### {verdict}\n**{class_label(best, lang)}** — {t['conf']}: {conf:.1%}"
        status = headline
        src = used[0]
        mode = focus[src]["mode"]
        if mode == "zoom":
            status += "\n\n" + t["zoom_note"]
        elif mode == "manual":
            status += "\n\n" + t["manual_note"]
        skipped = len(images) - len(used)
        if len(used) > 1 or skipped:
            line = t["photos"].format(k=ltr(agree), n=ltr(len(used)))
            if skipped:
                line += " " + t["skipped"].format(s=ltr(skipped))
            status += "\n\n" + line
        if agree < len(used):
            status += f"\n\n> {t['disagree']}"
        if conf < 0.6:
            status += f"\n\n> {t['low']}"
            if mode != "manual" and src == 0:
                status += "\n\n" + t["pick_tip"]
        if not_leaf:
            status = f"> {t['not_leaf_note']}\n\n" + status
        status += "\n\n" + timing_line(lang, total_ms, model_ms, device, n=runs)
        # notes = نفس status بدون السطر الأول (التشخيص بيطلع ببطاقة التشخيص فوق)
        notes = status.replace(headline, "", 1).strip()
        return {"scores": scores, "status": wrap_dir(status, lang), "notes": wrap_dir(notes, lang),
                "verdict": verdict, "label": class_label(best, lang), "info": info_md(info, best, lang),
                "not_leaf": not_leaf, "top": [(class_names[i], float(probs[i])) for i in top],
                "plant_ratio": ratios[src], "leaf_score": leaf_scores[src], "leaf": leafy[src],
                "model_ms": model_ms, "total_ms": total_ms,
                "hash": hashlib.md5(b"".join(smalls[i].tobytes() for i in used)
                                    + repr((crop, auto_zoom)).encode()).hexdigest()[:16],
                "main_hash": main_hash,
                "input": focus[src]["input"], "source": src, "best_index": int(top[0]),
                "focus": {"mode": mode, "boxes": focus[src]["boxes"], "cam_box": focus[src]["cam_box"]},
                "region": images[src] if (src == 0 and manual is not None) else None,
                "photos": len(used), "agree": agree}
    return analyze


# ------------------------------------------------------------------ Grad-CAM (الخريطة الحرارية)
def make_gradcam(model, tf, keras):
    """Grad-CAM: أي أماكن بالصورة أثّرت أكتر على قرار الموديل؟

    منقسم الموديل لقسمين:
      1) لحد آخر طبقة بتطلّع خريطة مكانية H×W×C (بـ MobileNetV2 هي آخر طبقة منه: 7×7×1280،
         وبالموديل البسيط هي آخر بلوك Conv: 14×14×256).
      2) الباقي: GlobalAveragePooling → Dropout → Dense.
    منحسب مشتقة نتيجة الصنف بالنسبة للخريطة، ومتوسطها لكل قناة هو "أهمية" القناة.
    الخريطة النهائية = مجموع القنوات × أهميتها، بس الموجب (ReLU)، وبعدين منكبّرها لحجم الصورة.
    بيرجّع دالة gradcam(صورة 224×224 RGB، رقم الصنف) → مصفوفة H×W قيمها بين 0 و1."""
    chain = [l for l in model.layers
             if not isinstance(l, keras.layers.InputLayer) and "augmentation" not in l.name]
    size = model.input_shape[1]

    # منلاقي آخر طبقة بتطلّع خريطة مكانية (4 أبعاد) بتشغيل تجريبي
    x = tf.zeros((1, size, size, 3))
    last = None
    for i, layer in enumerate(chain):
        x = layer(x, training=False)
        if len(x.shape) == 4:
            last, feat_shape = i, tuple(x.shape[1:])
    if last is None or last == len(chain) - 1:
        raise ValueError("ما في طبقة مكانية قبل آخر الموديل")
    feat_layers, head_layers = chain[:last + 1], chain[last + 1:]
    final = head_layers[-1]
    # منستعمل القيمة قبل الـ softmax: لما الثقة 99.9% مشتقات الـ softmax بتصير شبه صفر
    use_logits = (isinstance(final, keras.layers.Dense)
                  and getattr(final.activation, "__name__", "") == "softmax")

    def features(x):
        for layer in feat_layers:
            x = layer(x, training=False)
        return x

    def head(f):
        for layer in head_layers[:-1]:
            f = layer(f, training=False)
        if use_logits:
            return tf.matmul(f, final.kernel) + (final.bias if final.use_bias else 0.0)
        return final(f, training=False)

    # تأكد إنو التقسيم بيعطي نفس نتيجة الموديل الأصلي
    probe = tf.constant(np.random.default_rng(0).random((1, size, size, 3)) * 255, tf.float32)
    out = head(features(probe))
    if use_logits:
        out = tf.nn.softmax(out)
    diff = float(np.abs(np.asarray(out) - np.asarray(model(probe, training=False))).max())
    if diff > 1e-3:
        raise ValueError(f"التقسيم مش مطابق للموديل (فرق {diff:.1e})")

    def gradcam(img224, class_index):
        f = features(tf.convert_to_tensor(img224[None].astype("float32")))
        with tf.GradientTape() as tape:
            tape.watch(f)
            score = head(f)[:, class_index]
        grads = tape.gradient(score, f)[0]                       # H×W×C
        weights = tf.reduce_mean(grads, axis=(0, 1))             # أهمية كل قناة
        cam = tf.nn.relu(tf.reduce_sum(f[0] * weights, axis=-1)).numpy()
        return cam / cam.max() if cam.max() > 0 else cam

    print(f"🔥 Grad-CAM على الطبقة: {feat_layers[-1].name} {feat_shape}")
    return gradcam


def heatmap_overlay(rgb, cam, max_side=640):
    """بيلوّن الصورة الأصلية حسب الخريطة: أحمر = أثّر كتير بالقرار، أزرق = ما أثّر.
    الأماكن الباردة بتضل شبه واضحة، والسخنة بتتلوّن أقوى."""
    h, w = rgb.shape[:2]
    scale = min(1.0, max_side / max(h, w))
    base = cv2.resize(rgb, (round(w * scale), round(h * scale)), interpolation=cv2.INTER_AREA) if scale < 1 else rgb
    # الموديل شاف الصورة كلها مصغّرة لـ 224×224، فمنرجّع الخريطة لنفس أبعاد الصورة
    cam = np.nan_to_num(np.asarray(cam, dtype="float32"))
    hm = np.clip(cv2.resize(cam, (base.shape[1], base.shape[0]), interpolation=cv2.INTER_CUBIC), 0, 1)
    # 0.88 بدل 1: آخر لون بـ JET أحمر غامق شبه بنّي، وهيك بيطلع أحمر فاتح
    colored = cv2.applyColorMap((hm * 0.88 * 255).astype("uint8"), cv2.COLORMAP_JET)
    colored = cv2.cvtColor(colored, cv2.COLOR_BGR2RGB).astype("float32")
    alpha = (0.22 + 0.5 * hm)[..., None]
    return (base.astype("float32") * (1 - alpha) + colored * alpha).astype("uint8")


# ------------------------------------------------------------------ سجل الفحوصات
def square_thumbnail(rgb, size=192):
    """مربع من نص الصورة، مصغّر لـ size×size."""
    h, w = rgb.shape[:2]
    s = min(h, w)
    y, x = (h - s) // 2, (w - s) // 2
    return cv2.resize(rgb[y:y + s, x:x + s], (size, size), interpolation=cv2.INTER_AREA)


def format_time(d):
    """وقت (datetime أو نص ISO) → 2026-10-22  16:28 بالوقت المحلي."""
    try:
        if isinstance(d, str):
            d = datetime.fromisoformat(d.replace("Z", "+00:00"))
        if d.tzinfo:
            d = d.astimezone()
        return d.strftime("%Y-%m-%d  %H:%M")
    except (TypeError, ValueError):
        return str(d)


def plant_label(species, lang):
    """اسم نوع النبتة (Tomato → بندورة)."""
    return PLANTS[species][LANG_INDEX[lang]] if species in PLANTS else species.replace("_", " ").replace(",", "")


def ptitle(p, lang):
    """اسم النبتة اللي بيبيّن: "تفاح #2" أو "تفاح #2 · جنب البير"."""
    return plant_title(p, plant_label(p.species, lang), PLANTS.get(p.species, ()))


def species_note(scan, plant, lang, texts):
    """تنبيه إذا نتيجة الفحص انعدّلت حسب نوع النبتة، أو إذا ولا تخمين من نوعها (plant_data.fit_to_species)."""
    if plant is None or texts is None or not scan.looks_like_leaf:
        return ""
    s = plant_label(plant.species, lang)
    if not fit_to_species(scan.predictions, plant.species)[1]:
        return f"⚠️ {texts(lang, 'speciesMismatch', s=s)}"
    if scan.adjusted:  # فحوصات قديمة (قبل هالقاعدة) بتترتّب أول ما تنحفظ مرة تانية
        m, p = scan.model_top
        return f"ℹ️ {texts(lang, 'speciesAdjusted', m=class_label(m, lang), p=f'{p * 100:.1f}%', s=s)}"
    return ""


def jpeg_bytes(rgb):
    ok, buf = cv2.imencode(".jpg", cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR), [cv2.IMWRITE_JPEG_QUALITY, 85])
    if not ok:
        raise OSError("JPEG encoding failed")
    return buf.tobytes()


def symptoms_en(info, class_name):
    """الأعراض بالإنجليزي (لغة واحدة بالداتابيز، والواجهة بتعرض معلومات المرض بلغتها)."""
    if not info or class_name.endswith("___healthy"):
        return None
    key = class_name.split("___", 1)[1] if "___" in class_name else class_name
    return info["diseases"].get(key, {}).get("symptoms", {}).get("en")


def scan_from_result(r, plant_id, image_path, device, info, scan_id=None, scan_date=None):
    """نتيجة analyze() → Scan بالداتابيز المشتركة (نفس الحقول اللي بيعبيها الموبايل)."""
    kw = {} if scan_id is None else {"scan_id": scan_id}
    if scan_date is not None:
        kw["scan_date"] = scan_date
    preds = [(c, min(1.0, max(0.0, float(p)))) for c, p in r["top"][:3]]
    return Scan(plant_id=plant_id, image_path=image_path, predictions=preds, symptoms=symptoms_en(info, preds[0][0]),
                plant_ratio=min(1.0, max(0.0, float(r["plant_ratio"]))), looks_like_leaf=bool(r.get("leaf", True)),
                photo_count=int(r.get("photos", 1)), agree_count=int(r.get("agree", 1)),
                model_ms=round(float(r["model_ms"]), 2), total_ms=round(float(r["total_ms"]), 2), device=device or None,
                image_hash=r.get("hash") or None, session_hash=r.get("main_hash") or None, **kw)


def save_scan(pd, r, thumb_rgb, device, info, lang):
    """بيحفظ نتيجة بالسجل، بالنبتة تبعها (آخر نبتة من نفس النوع أو وحدة جديدة). صور إضافية لنفس الصورة
    الأساسية بتحدّث نفس الفحص بدل ما تزيد واحد جديد. بيرجّع الفحص."""
    jpeg = jpeg_bytes(square_thumbnail(thumb_rgb))
    latest = pd.scans.latest()
    if latest is not None and latest.session_hash and latest.session_hash == r.get("main_hash"):
        return pd.scans.replace(latest, lambda rel: scan_from_result(
            r, latest.plant_id, rel, device, info, latest.scan_id, latest.scan_date), jpeg)
    species = r["top"][0][0].split("___")[0]
    plant = pd.plants.for_species(species, plant_label(species, lang))
    return pd.scans.create(lambda sid, rel: scan_from_result(r, plant.plant_id, rel, device, info, sid), jpeg)


def placeholder_image(pd):
    """مربع رمادي مكان صورة ناقصة (برّا images/ عشان التنظيف ما يمسحه)."""
    path = os.path.join(pd.dir, "missing.jpg")
    if not os.path.exists(path):
        cv2.imwrite(path, np.full((192, 192, 3), 200, np.uint8))
    return path


def image_or_placeholder(pd, rel):
    path = pd.images.file(rel) if rel else None
    return path if path and os.path.exists(path) else placeholder_image(pd)


def gallery_items(pd, lang, scans=None):
    """(مسار الصورة، الوصف) لكل فحص بالسجل (أو [scans] بس)، للـ Gallery."""
    items = []
    for s in (pd.scans.all() if scans is None else scans):
        when = f"{s.confidence:.0%} · {format_time(s.scan_date)}"
        items.append((image_or_placeholder(pd, s.image_path), f"{class_label(s.disease_name, lang)}\n{ltr(when)}"))
    return items


ALL, NO_PLANT, ARCHIVE = "__all__", "__none__", "__archive__"


def filter_scans(scans, plant=ALL, disease=ALL, archived=frozenset()):
    """فلتر السجل: حسب النبتة (NO_PLANT = فحوصات بدون نبتة) وحسب المرض (disease_name).
    archived: نباتات الأرشيف (من قبل ما تتجهّز المزرعة)، فحوصاتها بتبيّن بس مع ARCHIVE."""
    out = []
    for s in scans:
        if (plant == ARCHIVE) != (s.plant_id in archived):
            continue
        if plant not in (None, ALL, ARCHIVE) and (s.plant_id or NO_PLANT) != plant:
            continue
        if disease not in (None, ALL) and s.disease_name != disease:
            continue
        out.append(s)
    return out


def filter_choices(pd, scans, plant, lang, tx):
    """خيارات الفلترين مع العدد: كل نبتة (اسمها ونوعها) قديش إلها فحوصات، وكل مرض قديش تكرّر عندها."""
    archived = archived_ids(pd)
    archive = [s for s in scans if s.plant_id in archived]
    scans = [s for s in scans if s.plant_id not in archived]
    counts = {}
    for s in scans:
        counts[s.plant_id or NO_PLANT] = counts.get(s.plant_id or NO_PLANT, 0) + 1
    plants = [(f"{tx(lang, 'filterAll')} ({len(scans)})", ALL)]
    for p in sorted(pd.plants.all(), key=lambda p: (plant_label(p.species, lang).lower(), p.plant_no or 10 ** 6)):
        if p.plant_id in counts:
            plants.append((f"🪴 {ptitle(p, lang)} ({counts[p.plant_id]})", p.plant_id))
    if NO_PLANT in counts:
        plants.append((f"{tx(lang, 'filterNoPlant')} ({counts[NO_PLANT]})", NO_PLANT))
    if archive:
        plants.append((f"{tx(lang, 'filterArchive')} ({len(archive)})", ARCHIVE))
    if plant not in {v for _, v in plants}:
        plant = ALL
    of_plant = archive if plant == ARCHIVE else filter_scans(scans, plant)
    dis = {}
    for s in of_plant:
        dis[s.disease_name] = dis.get(s.disease_name, 0) + 1
    diseases = [(f"{tx(lang, 'filterAll')} ({len(of_plant)})", ALL)] + [
        (f"{'✅' if d.endswith('___healthy') else '⚠️'} {class_label(d, lang)} ({n})", d)
        for d, n in sorted(dis.items(), key=lambda kv: (-kv[1], kv[0]))]
    return plants, diseases, plant


def archived_ids(pd):
    return frozenset(p.plant_id for p in pd.plants.archived())


def record_md(scan, lang, info=None, plant_name=None, texts=None):
    """تفاصيل فحص محفوظ (Markdown)."""
    t = UI[lang]
    verdict = t["healthy"] if scan.disease_name.endswith("___healthy") else t["disease"]
    head = f"#### 🕒 {ltr(format_time(scan.scan_date))}"
    if plant_name:
        head += f"  ·  🪴 {plant_name}"
    lines = [head]
    if texts:
        lines.append(f"`{garden_ui.status_label(texts, lang, scan.status)}`")
    if not scan.looks_like_leaf or (scan.plant_ratio if scan.plant_ratio is not None else 1.0) < MIN_PLANT_RATIO:
        lines.append(f"> {t['not_leaf_note']}")
    lines.append(f"### {verdict}\n**{class_label(scan.disease_name, lang)}** — {t['conf']}: {scan.confidence:.1%}")
    n, k = scan.photo_count, scan.agree_count
    if n > 1:
        lines.append(t["photos"].format(k=ltr(k), n=ltr(n)) + (f"\n\n> {t['disagree']}" if k < n else ""))
    if scan.model_ms:
        lines.append(timing_line(lang, scan.total_ms or 0, scan.model_ms, scan.device or "", n=n))
    lines.append(f"**{t['top3']}**")
    lines.append("\n".join(f"{i}. {class_label(c, lang)} — {p:.1%}" for i, (c, p) in enumerate(scan.predictions, 1)))
    if scan.diagnosis_notes:
        lines.append(f"📝 {scan.diagnosis_notes}")
    return wrap_dir("\n\n".join(lines), lang) + "\n\n" + info_md(info, scan.disease_name, lang)


# ------------------------------------------------------------------ الواجهة
# وصف صور السجل على سطرين (النتيجة، وتحتها النسبة والتاريخ) بدل ما ينقطع بـ "..."
HISTORY_CSS = (".caption-label { white-space: pre-line !important; text-overflow: clip !important; unicode-bidi: plaintext; }"
               " .pd-hidden { display: none !important; }")

# التبويبات أيقونات بس (الفحص، اللوحة، حديقتي). الاسم بيطلع كتلميح لما توقف عليها بالماوس.
TAB_ICONS = ("🔍", "📊", "🌱")
# بالتطبيق في مجموعة تبويبات وحدة بس، فالستايل عام على أزرار التبويبات
TABS_CSS = """
button[role="tab"] { font-size: 22px !important; line-height: 1.1; min-width: 68px; padding: 8px 20px !important;
  border-radius: 12px 12px 0 0 !important; transition: background .15s, transform .15s; }
button[role="tab"]:hover { background: rgba(127,127,127,.12); transform: translateY(-1px); }
button[role="tab"].selected { background: rgba(76,175,80,.16); }
/* الأزرار الصغيرة بعرض كلامها بدل ما تتمدّد على كل السطر (زر "حلّل الورقة" الكبير بيضل عريض) */
button.sm.primary, button.sm.secondary, button.sm.stop {
  flex: 0 0 auto !important; width: auto !important; min-width: 120px !important; max-width: 100%;
  padding: 7px 22px !important; align-self: flex-start; }
/* الصفحة بالنص وبعرض محدود، بدل ما تكون لازقة عاليسار */
.gradio-container { max-width: 1320px !important; margin-left: auto !important; margin-right: auto !important; }
/* خانات الأرقام ما بتحتاج عرض كبير */
.pd-narrow { flex-grow: 0 !important; min-width: 140px !important; max-width: 200px; }
/* بسطر فيه خانات: الزر بمستوى الخانة مش بمستوى عنوانها */
.row > button.sm.primary, .row > button.sm.secondary, .row > button.sm.stop { align-self: flex-end; margin-bottom: 4px; }
"""


def tab_names_html(lg, tx):
    """أسماء التبويبات (بلغة الواجهة) بعنصر مخفي، منه بياخدها TABS_JS."""
    names = [UI[lg]["tab_scan"].split(" ", 1)[-1], tx(lg, "dashboardTab"), tx(lg, "myGarden")]
    return f'<span data-names="{html.escape("|".join(names))}"></span>'


TABS_JS = """
() => {
  if (window.__pdTabs) return;
  window.__pdTabs = true;
  function apply() {
    const box = document.querySelector("#pd_tabnames [data-names]");
    if (!box) return;
    const names = box.getAttribute("data-names").split("|");
    const list = document.querySelector('[role="tablist"]');
    if (!list) return;
    list.querySelectorAll('button[role="tab"]').forEach((b, i) => {
      if (names[i] && b.title !== names[i]) { b.title = names[i]; b.setAttribute("aria-label", names[i]); }
    });
  }
  new MutationObserver(apply).observe(document.body,
    { subtree: true, childList: true, attributes: true, attributeFilter: ["data-names"] });
  apply();
}
"""

# لصق صورة بـ Ctrl+V بأي مكان بالصفحة. زر اللصق تبع Gradio بيحتاج عنوان آمن (127.0.0.1 أو localhost)،
# أما حدث اللصق (paste) فبيوصله محتوى الحافظة على أي عنوان. منصغّر الصورة (أكبر ضلع 2048) ومنبعتها
# كنص (data URL) لصندوق مخفي، وبايثون بيحطها بخانة الصورة.
PASTE_JS = """
() => {
  if (window.__pdPaste) return;
  window.__pdPaste = true;
  const MAX = 2048;
  function pickImage(dt) {
    if (!dt) return null;
    for (const f of dt.files || []) if (f.type && f.type.startsWith("image/")) return f;
    for (const it of dt.items || []) {
      if (it.kind === "file" && it.type.startsWith("image/")) return it.getAsFile();
    }
    return null;
  }
  function toDataUrl(file) {
    return new Promise((resolve, reject) => {
      const url = URL.createObjectURL(file);
      const img = new Image();
      img.onload = () => {
        const s = Math.min(1, MAX / Math.max(img.naturalWidth, img.naturalHeight));
        const c = document.createElement("canvas");
        c.width = Math.max(1, Math.round(img.naturalWidth * s));
        c.height = Math.max(1, Math.round(img.naturalHeight * s));
        const ctx = c.getContext("2d");
        ctx.fillStyle = "#ffffff";
        ctx.fillRect(0, 0, c.width, c.height);
        ctx.drawImage(img, 0, 0, c.width, c.height);
        URL.revokeObjectURL(url);
        resolve(c.toDataURL("image/jpeg", 0.92));
      };
      img.onerror = (e) => { URL.revokeObjectURL(url); reject(e); };
      img.src = url;
    });
  }
  document.addEventListener("paste", async (e) => {
    const file = pickImage(e.clipboardData);
    if (!file) return;
    const box = document.querySelector("#pd_paste textarea, #pd_paste input");
    if (!box) return;
    e.preventDefault();
    try {
      const data = await toDataUrl(file);
      box.value = Date.now() + "|" + data;
      box.dispatchEvent(new Event("input", { bubbles: true }));
    } catch (err) {
      console.error("Plant Doctor: paste failed", err);
    }
  });
}
"""


def app_css():
    return HISTORY_CSS + TABS_CSS + ui_style.CSS + sync_ui.CSS


def app_js():
    """Gradio بياخد دالة JS وحدة: منشغّل اللصق وتلميحات التبويبات سوا."""
    return f"() => {{ ({PASTE_JS.strip()})(); ({TABS_JS.strip()})(); }}"


def decode_pasted(value):
    """نص اللصق ("وقت|data:image/...;base64,...") → صورة RGB، أو None."""
    if not value or "," not in value:
        return None
    try:
        raw = base64.b64decode(value.split(",", 1)[1])
        bgr = cv2.imdecode(np.frombuffer(raw, np.uint8), cv2.IMREAD_COLOR)
    except (ValueError, cv2.error):
        return None
    return None if bgr is None else cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)


def gradio_major(gr):
    try:
        return int(gr.__version__.split(".")[0])
    except (AttributeError, ValueError):
        return 6


def disease_type(info, class_name):
    """نوع المرض من disease_info.json (fungus، virus...) أو None للسليمة."""
    if not info or class_name.endswith("___healthy"):
        return None
    key = class_name.split("___", 1)[1] if "___" in class_name else class_name
    return info["diseases"].get(key, {}).get("type")


def build_demo(analyze, pd, info=None, start="en", device="", gradcam=None, texts=None, sync=None, notifier=None):
    import gradio as gr

    texts = texts or ui_style.PhoneTexts("")

    def hero(lg):
        # نفس اسم تطبيق الموبايل ("طبيب النبات")، والوصف تبع الكمبيوتر
        title = f"🌿 {texts(lg, 'appTitle')}" if texts else UI[lg]["title"]
        return ui_style.hero_html(texts, lg, title, UI[lg]["desc"], pd.stats.dashboard())

    def result_cards(r, lg):
        """بطاقات الموبايل: (التشخيص + خطر المرض، خطوات العلاج)."""
        if r["scores"] is None:
            return "", ""
        return (ui_style.diagnosis_html(texts, lg, r["top"], r["label"], r["verdict"]),
                ui_style.treatment_html(texts, lg, disease_type(info, r["top"][0][0])))

    # Gradio 6 بياخد الـ CSS والثيم بـ launch()، والإصدارات الأقدم بـ Blocks()
    blocks_kw = ({"css": app_css(), "js": app_js(), "theme": ui_style.make_theme(gr)}
                 if gradio_major(gr) < 6 else {})
    def tx(lg, key, **fmt):
        return texts(lg, key, **fmt) if texts else key

    def bell_variant():
        return "primary" if notifier and notifier.enabled else "secondary"

    def bell_label(lg):
        on = bool(notifier and notifier.enabled)
        return f"{'🔔' if on else '🔕'} {tx(lg, 'reminders')}"

    with gr.Blocks(title="Plant Doctor", **blocks_kw) as demo:
        with gr.Row(equal_height=False):
            with gr.Column(scale=5):
                # الراس متل الشاشة الرئيسية بالموبايل: تحية، صحة الحديقة، نصيحة الموسم
                header = gr.HTML(hero(start), elem_classes=["pd-html"])
            with gr.Column(scale=1, min_width=170):
                # قائمة منسدلة لاختيار اللغة
                lang = gr.Dropdown(choices=LANGS, value=start, label=UI[start]["lang"],
                                   interactive=True, filterable=False)
                # زر الجرس: إشعارات ويندوز لتذكيرات العناية (notify.py)
                bell = gr.Button(bell_label(start), size="sm", variant=bell_variant(),
                                 visible=notifier is not None)
                # المزامنة السحابية: الحالة، آخر مزامنة، التغييرات المستنية
                sync_panel = sync_ui.SyncPanel(gr, sync, texts, start) if sync else None
                # حساب المزارع: زر "مزرعتي" (أو "جهّز مزرعتك" إذا لسا)
                farm = farm_ui.FarmSetup(gr, pd, texts, sync, PLANTS, plant_label)
                farm.build_button(start)
        # لوحة المزامنة فوق التبويبات (مسكّرة لحد ما تكبس عليها)
        if sync_panel:
            sync_panel.build_panel(start)
        # تجهيز المزرعة: بيبيّن لحاله إذا المزرعة لسا ما تجهّزت
        farm.build_panel(start)
        # أسماء التبويبات مخفية هون، والـ JS بيحطها كتلميح (title) على أيقونات التبويبات
        tab_names = gr.HTML(tab_names_html(start, tx), elem_id="pd_tabnames", elem_classes=["pd-hidden"])
        with gr.Tab(TAB_ICONS[0]) as scan_tab:
            with gr.Row():
                with gr.Column():
                    image = gr.Image(type="numpy", image_mode="RGB", label=UI[start]["image"])
                    # صندوق مخفي بيوصله اللصق بـ Ctrl+V (من PASTE_JS)
                    paste_box = gr.Textbox(elem_id="pd_paste", elem_classes=["pd-hidden"], show_label=False,
                                           container=False, max_lines=1)
                    auto_zoom = gr.Checkbox(value=False, label=UI[start]["auto_zoom"])
                    # تحديد الورقة يدوياً: ضغطتين على زاويتين متقابلتين
                    with gr.Accordion(label=UI[start]["pick_title"], open=False) as pick_acc:
                        pick_note = gr.Markdown(wrap_dir(UI[start]["pick_hint"], start))
                        pick_img = gr.Image(type="numpy", interactive=False, show_label=False, label=UI[start]["pick_title"])
                        pick_clear = gr.Button(UI[start]["pick_clear"], size="sm")
                    crop_state = gr.State(None)    # المربع المحدد (x0, y0, x1, y1) كنسب، أو None
                    corner_state = gr.State(None)  # أول زاوية (x, y) كنسب، أو None
                    # صور إضافية لأوراق تانية من نفس النبتة (اختياري) — النتيجة بتنحسب منهم كلهم
                    with gr.Accordion(label=UI[start]["extras"], open=False) as extras_acc:
                        extras_note = gr.Markdown(wrap_dir(UI[start]["extras_hint"], start))
                        extras = gr.Gallery(type="numpy", file_types=["image"], interactive=True, show_label=False,
                                            label=UI[start]["extras"], columns=3, height=240, object_fit="cover")
                    button = gr.Button(UI[start]["button"], variant="primary")
                    # الخريطة الحرارية (Grad-CAM) — بتبيّن بعد كل نتيجة
                    cam_img = gr.Image(label=UI[start]["gradcam"], type="numpy", interactive=False, visible=False)
                    cam_note = gr.Markdown("")
                with gr.Column():
                    # نفس ترتيب شاشة النتيجة بالموبايل: التشخيص، الخطر، الاحتمالات، العلاج، معلومات المرض
                    diag = gr.HTML("", elem_classes=["pd-html"])
                    # فحص تاني: مُستحسن (بارز مع ملاحظة) إذا التأكيد أقل من 50%، وبغير هيك زر عادي اختياري
                    rescan_note = gr.Markdown("", visible=False)
                    rescan_btn = gr.Button(tx(start, "scanAgain"), size="sm", visible=False)
                    result = gr.Label(num_top_classes=3, label=UI[start]["pred"])
                    status = gr.Markdown(wrap_dir(UI[start]["empty"], start))
                    # بيبيّن بس لما الصورة ما بتشبه ورقة
                    show_box = gr.Checkbox(value=False, label=UI[start]["show_anyway"], visible=False)
                    treat = gr.HTML("", elem_classes=["pd-html"])
                    info_box = gr.Markdown("")

            # سجل الفحوصات
            has = bool(pd.scans.latest())
            with gr.Accordion(label=UI[start]["history"], open=True) as hist_acc:
                with gr.Row():
                    with gr.Column(scale=3):
                        hist_note = gr.Markdown(wrap_dir(UI[start]["history_hint" if has else "history_empty"], start))
                        # فلتر السجل: حسب النبتة (مع عدد فحوصات كل وحدة)، وحسب المرض عند هالنبتة
                        plant_ch, disease_ch, _ = filter_choices(pd, pd.scans.all(), ALL, start, tx)
                        with gr.Row(visible=has) as filter_row:
                            f_plant = gr.Dropdown(choices=plant_ch, value=ALL, label=tx(start, "filterPlant"),
                                                  interactive=True, filterable=False)
                            f_disease = gr.Dropdown(choices=disease_ch, value=ALL, label=tx(start, "filterDisease"),
                                                    interactive=True, filterable=False)
                        # Gradio 6: بدون fit_columns فحص واحد بياخد عرض السجل كله
                        fit = {"fit_columns": False} if "fit_columns" in inspect.signature(gr.Gallery.__init__).parameters else {}
                        gallery = gr.Gallery(value=gallery_items(pd, start), label=UI[start]["history"],
                                             show_label=False, columns=3, allow_preview=False,
                                             object_fit="cover", interactive=False, visible=has, **fit)
                        with gr.Row():
                            clear_btn = gr.Button(UI[start]["clear"], size="sm", visible=has)
                            confirm_btn = gr.Button(UI[start]["clear_confirm"], size="sm", variant="stop", visible=False)
                            cancel_btn = gr.Button(UI[start]["cancel"], size="sm", visible=False)
                    with gr.Column(scale=2):
                        detail = gr.Markdown("")
                        # النبتة تبع الفحص، خطة علاج، للتقدّم (نفس أزرار تفاصيل الفحص بالموبايل)
                        scan_plant = gr.Dropdown(choices=[], label=tx(start, "changePlant"), visible=False,
                                                 interactive=True, filterable=False)
                        with gr.Row():
                            treat_btn = gr.Button(tx(start, "startTreatment"), size="sm", visible=False)
                            progress_btn = gr.Button(tx(start, "addToProgress"), size="sm", visible=False)
                        action_note = gr.Markdown("")
                        # نفس الصورة من جديد: بتنحط فوق بمكان الصورة، والنتيجة الكاملة بتطلع (زوم، حراري، صور تأكيد)
                        reanalyze_btn = gr.Button(tx(start, "reanalyzeHere"), size="sm", visible=False)
                        del_btn = gr.Button(UI[start]["delete_one"], size="sm", variant="stop", visible=False)
                # "تراجع" لـ 5 ثواني بعد مسح فحص (متل الموبايل): الفحص بيضل بالداتابيز لحد ما يخلص الوقت
                with gr.Row():
                    undo_note = gr.Markdown("", visible=False)
                    undo_btn = gr.Button(f"↩️ {tx(start, 'undo')}", size="sm", visible=False)
        selected = gr.State(None)  # رقم الفحص المفتوح بالتفاصيل
        undo_state = gr.State(None)  # الفحص اللي مستني "تراجع"
        undo_timer = gr.Timer(1.0, active=False)

        # صفحة "حديقتي": النباتات، الإحصائيات، العلاج، التقدّم، التذكيرات
        # لوحة الكمبيوتر: الأرقام، جدول العناية، الإحصائيات والرسومات، تقارير PDF
        with gr.Tab(TAB_ICONS[1]) as dash_tab:
            dash = dashboard_ui.build(gr, pd, texts, start, class_label, plant_label, info, disease_type)
        with gr.Tab(TAB_ICONS[2]) as garden_tab:
            garden = garden_ui.build(gr, pd, texts, start, class_label, plant_label, info, disease_type,
                                     species=list(PLANTS))

        # ---------------- السجل
        # الفلتر المختار (تطبيق محلي لمستخدم واحد، فمنحفظه هون)
        hist_filter = {"plant": ALL, "disease": ALL}

        def shown_scans():
            return filter_scans(pd.scans.all(), hist_filter["plant"], hist_filter["disease"], archived_ids(pd))

        def hist_refresh(lg):
            t = UI[lg]
            every = pd.scans.all()
            plants, diseases, hist_filter["plant"] = filter_choices(pd, every, hist_filter["plant"], lg, tx)
            if hist_filter["disease"] not in {v for _, v in diseases}:
                hist_filter["disease"] = ALL
            scans = filter_scans(every, hist_filter["plant"], hist_filter["disease"], archived_ids(pd))
            any_ = bool(every)
            note = t["history_hint"] if scans else (tx(lg, "filterEmpty") if any_ else t["history_empty"])
            return (gr.update(value=gallery_items(pd, lg, scans), visible=bool(scans), label=t["history"]),
                    wrap_dir(note, lg),
                    gr.update(value=t["clear"], visible=any_),
                    gr.update(value=t["clear_confirm"], visible=False),
                    gr.update(value=t["cancel"], visible=False),
                    hero(lg),  # الراس فيه عدد الفحوصات وصحة الحديقة
                    gr.update(visible=any_),
                    gr.update(choices=plants, value=hist_filter["plant"], label=tx(lg, "filterPlant")),
                    gr.update(choices=diseases, value=hist_filter["disease"], label=tx(lg, "filterDisease")))

        hist_outputs = [gallery, hist_note, clear_btn, confirm_btn, cancel_btn, header, filter_row, f_plant, f_disease]
        no_hist_change = tuple(gr.update() for _ in hist_outputs)

        def detail_view(rid, lg, note=""):
            scan = pd.scans.get(rid) if rid else None
            if scan is None or scan.deleted_at is not None:
                hide = gr.update(visible=False)
                return ("", hide, hide, hide, "", gr.update(value=UI[lg]["delete_one"], visible=False), None, hide)
            plant = pd.plants.get(scan.plant_id)
            # كل النباتات (نفس نوع الموديل أول): إذا الموديل غلط بالنوع، بتقدر تنقل الفحص للنبتة الصح،
            # والنتيجة بتتعدّل لحالها حسب نوعها (plant_data.fit_to_species)
            top_species = species_of(scan.model_top[0])
            # نفس النوع أول وبالرقم (تفاح #1، #2، #3)، وبعدين الباقي
            ordered = sorted(pd.plants.all(), key=lambda p: (p.species != top_species, plant_label(p.species, lg).lower(),
                                                              p.plant_no or 10 ** 6))
            choices = [(ptitle(p, lg), p.plant_id) for p in ordered] + [(f"＋ {tx(lg, 'newPlant')}", "__new__")]
            sick = not scan.disease_name.endswith("___healthy") and scan.status != "uncertain"
            can_treat = sick and not any(t.is_active for t in pd.treatments.for_scan(scan.scan_id))
            warn = species_note(scan, plant, lg, texts)
            pname = ptitle(plant, lg) if plant else None
            # عند المزارع أكتر من نبتة من هالنوع: منذكّره يختار أي وحدة (تفاح #1، #2...)
            several = plant is not None and len(pd.plants.of_species(plant.species)) > 1
            label = (tx(lg, "whichPlantOf", s=plant_label(plant.species, lg)) if several else tx(lg, "changePlant"))
            return (wrap_dir(warn, lg) + "\n\n" + record_md(scan, lg, info, pname, texts)
                    if warn else record_md(scan, lg, info, pname, texts),
                    gr.update(choices=choices, value=scan.plant_id, visible=True, label=label,
                              info=tx(lg, "whichPlantHint") if several else None),
                    gr.update(value=tx(lg, "startTreatment"), visible=can_treat),
                    gr.update(value=tx(lg, "addToProgress"), visible=True),
                    note,
                    gr.update(value=UI[lg]["delete_one"], visible=True), rid,
                    gr.update(value=tx(lg, "reanalyzeHere"),
                              visible=bool(scan.image_path) and os.path.exists(pd.images.file(scan.image_path))))

        detail_outputs = [detail, scan_plant, treat_btn, progress_btn, action_note, del_btn, selected, reanalyze_btn]

        def show_latest(lg):
            """بعد فحص جديد: تفاصيله بتنفتح جنب السجل (مع النبتة وخطة العلاج)."""
            latest = pd.scans.latest()
            return detail_view(latest.scan_id if latest else None, lg)

        def on_select(lg, evt: gr.SelectData):
            i = evt.index[0] if isinstance(evt.index, (list, tuple)) else evt.index
            scans = shown_scans()  # نفس ترتيب السجل المفلتر
            scan = scans[i] if isinstance(i, int) and 0 <= i < len(scans) else None
            return detail_view(scan.scan_id if scan else None, lg)

        def on_scan_plant(rid, value, lg):
            scan = pd.scans.get(rid) if rid else None
            if scan is None or not value or value == scan.plant_id:
                return detail_view(rid, lg) + hist_refresh(lg)
            try:
                if value == "__new__":
                    value = pd.plants.insert(garden_ui.Plant(name=plant_label(scan.species, lg), species=scan.species)).plant_id
                scan.plant_id = value
                pd.scans.update(scan)
                plant = pd.plants.get(value)
                note = f"✅ {tx(lg, 'savedToPlant', p=ptitle(plant, lg))}"
            except Exception as e:
                print(f"⚠️ {e}")
                note = f"⚠️ {tx(lg, 'dataError')}"
            return detail_view(rid, lg, note) + hist_refresh(lg)

        def on_treat(rid, lg):
            scan = pd.scans.get(rid) if rid else None
            note = ""
            if scan is not None:
                note = garden_ui.start_treatment(pd, texts, lg, scan, class_label, disease_type(info, scan.disease_name))
            return detail_view(rid, lg, note) + hist_refresh(lg)

        def on_progress(rid, lg):
            scan = pd.scans.get(rid) if rid else None
            note = ""
            if scan is not None:
                try:
                    pd.progress.add_from_scan(scan)
                    note = f"✅ {tx(lg, 'addedToProgress')}"
                except Exception as e:
                    print(f"⚠️ {e}")
                    note = f"⚠️ {tx(lg, 'dataError')}"
            return detail_view(rid, lg, note)

        undo_outputs = [undo_note, undo_btn, undo_state, undo_timer]

        def undo_shown(lg, rid):
            return (gr.update(value=f"🗑️ {tx(lg, 'scanDeleted')}", visible=True),
                    gr.update(value=f"↩️ {tx(lg, 'undo')}", visible=True), rid, gr.Timer(active=True))

        def undo_hidden():
            return gr.update(visible=False), gr.update(visible=False), None, gr.Timer(active=False)

        def on_delete(rid, pending, lg):
            # الفحص بيختفي فوراً، والصف والصورة بيضلّوا لحد ما يخلص وقت "تراجع"
            if pending:
                pd.scans.purge(pending)  # مسح قبله: خلص وقته هلق
            if rid:
                pd.scans.mark_deleted(rid)
            return detail_view(None, lg) + hist_refresh(lg) + (undo_shown(lg, rid) if rid else undo_hidden())

        def on_undo(pending, lg):
            if pending:
                pd.scans.restore(pending)
            return detail_view(pending, lg) + hist_refresh(lg) + undo_hidden()

        def on_undo_tick(pending):
            # خلص الوقت: مسح نهائي (الصور اللي سجل تاني بيستعملها بتضل)
            if pending and pd.scans.purge_expired(timedelta(seconds=pd.undo_seconds)) == 0 \
                    and pd.scans.get(pending) is not None:
                return gr.update(), gr.update(), pending, gr.Timer(active=True)
            return undo_hidden()

        def on_clear(lg):
            pd.scans.clear()
            return detail_view(None, lg) + hist_refresh(lg)

        def ask_clear():
            return gr.update(visible=False), gr.update(visible=True), gr.update(visible=True)

        def cancel_clear():
            return gr.update(visible=True), gr.update(visible=False), gr.update(visible=False)

        # ---------------- تحديد الورقة يدوياً
        def draw_pick(img, corner=None, crop=None):
            """الصورة مع المربع المحدد (والباقي أغمق)، أو نقطة أول زاوية."""
            if img is None:
                return None
            out = to_rgb(img).copy()
            h, w = out.shape[:2]
            th = max(2, round(max(h, w) / 300))
            if crop is not None:
                x0, y0, x1, y1 = crop_box(out, crop)
                dim = (out.astype("float32") * 0.45).astype("uint8")
                dim[y0:y1, x0:x1] = out[y0:y1, x0:x1]
                out = dim
                cv2.rectangle(out, (x0, y0), (x1 - 1, y1 - 1), (255, 214, 0), th)
            if corner is not None:
                c = (int(corner[0] * w), int(corner[1] * h))
                cv2.circle(out, c, th * 5, (255, 214, 0), -1)
                cv2.circle(out, c, th * 5, (0, 0, 0), max(1, th // 2))
            return out

        def pick_text(lg, corner, crop):
            key = "pick_done" if crop is not None else ("pick_second" if corner is not None else "pick_hint")
            return wrap_dir(UI[lg][key], lg)

        # ---------------- Grad-CAM
        cam_cache = {}  # آخر خريطة، عشان تغيير اللغة أو "افحص" مرة تانية ما يعيدوا حسابها

        def cam_view(images, r, lg):
            t = UI[lg]
            hidden = (gr.update(value=None, visible=False, label=t["gradcam"]), "")
            if gradcam is None or r["scores"] is None:
                return hidden
            focus = r["focus"]
            key = (hashlib.md5(r["input"].tobytes()).hexdigest(), r["best_index"], repr(focus["cam_box"]), repr(focus["boxes"]))
            if cam_cache.get("key") != key:
                try:
                    t0 = time.perf_counter()
                    cam = gradcam(r["input"], r["best_index"])
                    ms = (time.perf_counter() - t0) * 1000
                    overlay = focus_overlay(images[r["source"]], cam, focus["cam_box"], focus["boxes"])
                    cam_cache.update(key=key, overlay=overlay, ms=ms)
                except Exception as e:  # الخريطة إضافة، فما منخلّيها توقّف التحليل
                    print(f"⚠️ Grad-CAM ما زبط: {e}")
                    return hidden
            cam_ms = f"{cam_cache['ms']:.0f} ms"
            note = (t["gradcam_note"].format(label=class_label(r["top"][0][0], lg))
                    + f"\n\n⏱️ Grad-CAM: {ltr(cam_ms)}")
            return gr.update(value=cam_cache["overlay"], visible=True, label=t["gradcam"]), wrap_dir(note, lg)

        # ---------------- الفحص
        def run(img, extra_val, lg, show_anyway, crop=None, zoom=True, reset=False, save=True):
            extra_imgs = gallery_images(extra_val)
            images = [] if img is None else [to_rgb(img)] + extra_imgs[:MAX_EXTRAS]
            r = analyze(images, lg, show_anyway=False if reset else show_anyway, crop=crop, auto_zoom=bool(zoom))
            if r["scores"] is not None and img is not None and len(extra_imgs) > MAX_EXTRAS:
                r["status"] += "\n\n" + wrap_dir(f"> {UI[lg]['extras_max']}", lg)
            box = gr.update(visible=r["not_leaf"], label=UI[lg]["show_anyway"])
            if reset:
                box = gr.update(visible=r["not_leaf"], label=UI[lg]["show_anyway"], value=False)
            hist = no_hist_change
            latest = pd.scans.latest()
            if save and r["scores"] is not None and not (latest and latest.image_hash == r["hash"]):
                try:
                    # صور إضافية لنفس الصورة الأساسية؟ منحدّث نفس الفحص بدل ما نزيد واحد جديد
                    thumb = r["region"] if r.get("region") is not None else images[r["source"]]
                    save_scan(pd, r, thumb, device, info, lg)
                    hist = hist_refresh(lg)
                except Exception as e:  # الحفظ إضافة: النتيجة بتطلع حتى لو ما انحفظت
                    print(f"⚠️ ما قدرت احفظ الفحص بالسجل: {e}")
            cards = result_cards(r, lg)
            stat = r["notes"] if cards[0] else r["status"]  # التشخيص نفسه صار ببطاقة التشخيص
            return (r["scores"], stat, r["info"], box) + cam_view(images, r, lg) + cards + hist + rescan_view(r, lg)

        def rescan_view(r, lg):
            """زر الفحص التاني: مُستحسن تحت 50% تأكيد، وبغير هيك عادي واختياري."""
            if r["scores"] is None or not r["top"]:
                return gr.update(visible=False), gr.update(visible=False)
            low = r["top"][0][1] < 0.5
            note = gr.update(value=wrap_dir(f"> 🔁 {tx(lg, 'lowConfidenceRescan')}", lg), visible=low)
            btn = gr.update(value=f"🔁 {tx(lg, 'rescanRecommended' if low else 'scanAgain')}", visible=True,
                            variant="primary" if low else "secondary")
            return note, btn

        def on_new_image(img, lg, zoom):
            # صورة أساسية جديدة = نبتة جديدة، فمنفضّي الصور الإضافية والتحديد
            return (run(img, None, lg, False, None, zoom, reset=True)
                    + (gr.update(value=None), draw_pick(img), pick_text(lg, None, None), None, None))

        def on_paste(value):
            img = decode_pasted(value)
            # الصورة الجديدة بتشغّل image.change، يعني نفس اللي بيصير لما ترفع صورة
            return gr.update() if img is None else img

        def on_extras(img, extra_val, lg, show_anyway, crop, zoom):
            return run(img, extra_val, lg, show_anyway, crop, zoom)

        def on_pick(img, extra_val, lg, show_anyway, crop, corner, zoom, evt: gr.SelectData):
            no_change = tuple(gr.update() for _ in outputs)
            if img is None or not isinstance(evt.index, (list, tuple)) or len(evt.index) < 2:
                return no_change + (gr.update(), gr.update(), crop, corner)
            h, w = img.shape[:2]
            x = min(max(evt.index[0] / w, 0.0), 1.0)
            y = min(max(evt.index[1] / h, 0.0), 1.0)
            if corner is not None:
                new = (min(corner[0], x), min(corner[1], y), max(corner[0], x), max(corner[1], y))
                if (new[2] - new[0]) * w >= 16 and (new[3] - new[1]) * h >= 16:
                    return run(img, extra_val, lg, show_anyway, new, zoom) + (
                        draw_pick(img, None, new), pick_text(lg, None, new), new, None)
            # أول زاوية (أو المربع صغير كتير): مننطر الزاوية التانية
            return no_change + (draw_pick(img, (x, y)), pick_text(lg, (x, y), None), crop, (x, y))

        def on_pick_clear(img, extra_val, lg, show_anyway, zoom):
            return run(img, extra_val, lg, show_anyway, None, zoom) + (
                draw_pick(img), pick_text(lg, None, None), None, None)

        def switch_language(img, extra_val, lg, show_anyway, rid, crop, corner, zoom):
            t = UI[lg]
            ran = run(img, extra_val, lg, show_anyway, crop, zoom, save=False)
            scores, stat, inf, box, cam, note, dg, tr = ran[:8]
            return ((gr.update(label=t["lang"]), gr.update(label=t["image"]),
                     gr.update(value=t["button"]), gr.update(value=scores, label=t["pred"]), stat, inf, box,
                     cam, note, dg, tr, gr.update(label=t["extras"]), wrap_dir(t["extras_hint"], lg), gr.update(label=t["extras"]),
                     gr.update(label=t["auto_zoom"]), gr.update(label=t["pick_title"]), pick_text(lg, corner, crop),
                     gr.update(value=t["pick_clear"]), gr.update(label=t["history"]),
                     gr.update(label=TAB_ICONS[0]), gr.update(label=TAB_ICONS[1]),
                     gr.update(label=TAB_ICONS[2]), tab_names_html(lg, tx))
                    + hist_refresh(lg) + detail_view(rid, lg) + tuple(ran[-2:]))

        outputs = [result, status, info_box, show_box, cam_img, cam_note, diag, treat] + hist_outputs + [rescan_note, rescan_btn]
        pick_outputs = [pick_img, pick_note, crop_state, corner_state]
        state_inputs = [image, extras, lang, show_box, crop_state, auto_zoom]
        lang.change(switch_language, inputs=[image, extras, lang, show_box, selected, crop_state, corner_state, auto_zoom],
                    outputs=[lang, image, button, result, status, info_box, show_box, cam_img, cam_note,
                             diag, treat, extras_acc, extras_note, extras, auto_zoom, pick_acc, pick_note, pick_clear, hist_acc,
                             scan_tab, dash_tab, garden_tab, tab_names]
                    + hist_outputs + detail_outputs + [rescan_note, rescan_btn])
        garden.wire(lang, garden_tab, refresh_also=[(hist_refresh, hist_outputs)])
        dash.wire(lang, dash_tab, refresh_also=[(hist_refresh, hist_outputs)])
        farm_relabel = farm.wire(lang, refresh_also=[(hist_refresh, hist_outputs)])
        if sync_panel:
            # تغييرات وصلت من جهاز تاني: السجل والراس (وزر المزرعة) بيتحدّثوا لحالهم
            sync_panel.wire(lang, on_remote_change=[(hist_refresh, hist_outputs), (farm_relabel, farm.outputs())])
        image.change(on_new_image, inputs=[image, lang, auto_zoom], outputs=outputs + [extras] + pick_outputs
                     ).then(show_latest, inputs=[lang], outputs=detail_outputs)
        paste_box.change(on_paste, inputs=[paste_box], outputs=[image])
        extras.change(on_extras, inputs=state_inputs, outputs=outputs).then(show_latest, inputs=[lang], outputs=detail_outputs)
        button.click(run, inputs=state_inputs, outputs=outputs).then(show_latest, inputs=[lang], outputs=detail_outputs)
        show_box.input(run, inputs=state_inputs, outputs=outputs)
        # فحص تاني: منفضّي الصورة (image.change بينضّف النتيجة) ومنستنّى صورة جديدة
        rescan_btn.click(lambda: None, outputs=[image])

        def on_filter_plant(value, lg):
            hist_filter["plant"], hist_filter["disease"] = value or ALL, ALL
            return hist_refresh(lg)

        def on_filter_disease(value, lg):
            hist_filter["disease"] = value or ALL
            return hist_refresh(lg)

        f_plant.input(on_filter_plant, inputs=[f_plant, lang], outputs=hist_outputs)
        f_disease.input(on_filter_disease, inputs=[f_disease, lang], outputs=hist_outputs)

        def on_reanalyze(rid):
            """صورة الفحص المحفوظ بتنحط بمكان الصورة فوق (image.change بيحلّلها وبيحفظ فحص جديد)."""
            scan = pd.scans.get(rid) if rid else None
            path = pd.images.file(scan.image_path) if scan and scan.image_path else None
            img = cv2.imread(path) if path and os.path.exists(path) else None
            return gr.update() if img is None else cv2.cvtColor(img, cv2.COLOR_BGR2RGB)

        reanalyze_btn.click(on_reanalyze, inputs=[selected], outputs=[image]).then(
            None, js="() => window.scrollTo({top: 0, behavior: 'smooth'})")

        def on_bell(lg):
            gr.Info(notifier.toggle(lg))
            return gr.update(value=bell_label(lg), variant=bell_variant())

        def on_lang_bell(lg):
            if notifier:
                notifier.lang = lg
            return gr.update(value=bell_label(lg))

        if notifier:
            bell.click(on_bell, inputs=[lang], outputs=[bell])
            lang.change(on_lang_bell, inputs=[lang], outputs=[bell])
        auto_zoom.input(run, inputs=state_inputs, outputs=outputs)
        pick_img.select(on_pick, inputs=[image, extras, lang, show_box, crop_state, corner_state, auto_zoom],
                        outputs=outputs + pick_outputs)
        pick_clear.click(on_pick_clear, inputs=[image, extras, lang, show_box, auto_zoom], outputs=outputs + pick_outputs)

        gallery.select(on_select, inputs=[lang], outputs=detail_outputs)
        del_btn.click(on_delete, inputs=[selected, undo_state, lang], outputs=detail_outputs + hist_outputs + undo_outputs)
        undo_btn.click(on_undo, inputs=[undo_state, lang], outputs=detail_outputs + hist_outputs + undo_outputs)
        undo_timer.tick(on_undo_tick, inputs=[undo_state], outputs=undo_outputs)
        # select مش input: input بينبعت مرتين (عند الاختيار وعند الـ blur)، و"نبتة جديدة" كانت تنعمل مرتين
        scan_plant.select(on_scan_plant, inputs=[selected, scan_plant, lang], outputs=detail_outputs + hist_outputs)
        treat_btn.click(on_treat, inputs=[selected, lang], outputs=detail_outputs + hist_outputs)
        progress_btn.click(on_progress, inputs=[selected, lang], outputs=detail_outputs)
        clear_btn.click(ask_clear, outputs=[clear_btn, confirm_btn, cancel_btn])
        cancel_btn.click(cancel_clear, outputs=[clear_btn, confirm_btn, cancel_btn])
        confirm_btn.click(on_clear, inputs=[lang], outputs=detail_outputs + hist_outputs)
        # لما تفتح الصفحة من جديد (F5)، منجيب السجل من الملف
        demo.load(hist_refresh, inputs=[lang], outputs=hist_outputs)
    return demo


def launch_demo(demo, pd, host="127.0.0.1", port=7860, **kw):
    import gradio as gr

    if gradio_major(gr) >= 6:
        kw["css"] = app_css()
        kw["js"] = app_js()
        kw["theme"] = ui_style.make_theme(gr)
    # allowed_paths: عشان المتصفح يقدر يعرض صور السجل
    return demo.launch(server_name=host, server_port=port, allowed_paths=[pd.dir], **kw)


def main():
    ap = argparse.ArgumentParser(description="Plant disease detection — offline web demo")
    ap.add_argument("--model", default="plant_disease_model.keras")
    ap.add_argument("--classes", default="class_names.json")
    ap.add_argument("--info", default="disease_info.json", help="معلومات الأمراض (نفس ملف تطبيق الموبايل)")
    ap.add_argument("--leaf", default="leaf_detector.json", help="فاحص \"ورقة ولا لأ\"")
    ap.add_argument("--data", default="plant_data_store",
                    help="مجلد البيانات (plant_doctor.db + images/)، نفس شكل بيانات الموبايل")
    ap.add_argument("--history", default="scan_history", help="السجل القديم (JSON) اللي بينتقل للداتابيز أول مرة")
    ap.add_argument("--port", type=int, default=7860)
    ap.add_argument("--host", default="127.0.0.1", help="استعمل 0.0.0.0 إذا المتصفح ما قدر يتصل")
    ap.add_argument("--lang", choices=list(UI), default="en", help="لغة البداية: en / ar / tr")
    ap.add_argument("--texts", default="phone_texts.json",
                    help="نصوص تطبيق الموبايل (نصيحة الموسم، العلاج) من sync_phone_texts.py")
    args = ap.parse_args()

    for path in (args.model, args.classes):
        if not os.path.exists(path):
            sys.exit(f"❌ ما لقيت الملف: {os.path.abspath(path)}\n"
                     "   شغّل الخطوة 11 بالـ notebook (حفظ الموديل)، أو انسخ الملف لهالمجلد.")

    print("⏳ عم حمّل الموديل...")
    import tensorflow as tf               # بعد فحص الملفات، لأنو استيراد TensorFlow بياخد وقت
    from tensorflow import keras

    model = keras.models.load_model(args.model)
    with open(args.classes, encoding="utf-8") as f:
        class_names = json.load(f)
    img_size = model.input_shape[1]
    n_out = model.output_shape[-1]
    if n_out != len(class_names):
        sys.exit(f"❌ الموديل بيطلّع {n_out} صنف بس class_names.json فيه {len(class_names)}. "
                 "تأكد إنو الملفين من نفس التدريب.")
    missing = [c for c in class_names if "___" in c and
               (c.split("___")[0] not in PLANTS or c.split("___")[1] not in DISEASES)]
    if missing:
        print("ℹ️ أصناف بدون ترجمة (رح تظهر بالإنجليزي):", ", ".join(missing))
    device = "GPU" if tf.config.list_physical_devices("GPU") else "CPU"
    print(f"✅ {args.model}: {n_out} صنف، حجم الصورة {img_size}×{img_size}، على {device}")

    # تسخين: أول تشغيل دايماً أبطأ بكتير (تجهيز الكرت)، فمنعمله هلق عشان ما يدخل بوقت أول فحص
    dummy = np.zeros((1, img_size, img_size, 3), "float32")
    t0 = time.perf_counter()
    for _ in range(2):
        np.asarray(model(dummy, training=False))
    print(f"🔥 تسخين الموديل خلص ({time.perf_counter() - t0:.1f} s)")

    info = load_disease_info(args.info)
    pd = PlantDoctorDb.open(args.data)
    if os.path.exists(os.path.join(args.history, "history.json")):
        rep = import_legacy(pd, args.history, lambda species: plant_label(species, args.lang))
        print(f"📦 السجل القديم انتقل للداتابيز: {rep['scans']} فحص ({rep['skipped']} ما زبطوا). "
              f"الملفات القديمة ضلّت بـ {args.history}")
    pd.images.clean_orphans()
    problems = [p for p in pd.integrity_problems() if not p.startswith("missing image")]
    if problems:
        print("⚠️ مشاكل بالداتابيز:", "; ".join(problems[:5]))
    st = pd.stats.dashboard()
    print(f"📜 البيانات: {pd.dir} ({st['total_plants']} نبتة، {st['total_scans']} فحص)")
    # المزامنة السحابية بالخلفية (إذا في حساب). الإعدادات بـ sync_config.json أو
    # PLANT_DOCTOR_SUPABASE_URL / PLANT_DOCTOR_SUPABASE_ANON_KEY، أو من لوحة "المزامنة السحابية" بالواجهة.
    sync = SyncService(pd).start()
    s0 = sync.status()
    print(f"☁️ المزامنة: {s0['email'] or ('مش مسجّل دخول' if s0['configured'] else 'مش معدّة')}"
          f" ({s0['pending']} تغيير مستني)")

    gradcam = None
    try:
        gradcam = make_gradcam(model, tf, keras)
        gradcam(np.zeros((img_size, img_size, 3), np.uint8), 0)  # تسخين
    except Exception as e:
        gradcam = None
        print(f"ℹ️ الخريطة الحرارية (Grad-CAM) مش متاحة لهالموديل ({e}). الواجهة رح تشتغل بدونها.")

    predictor, leaf = None, None
    try:
        predictor = make_predictor(model, keras)
    except Exception as e:
        print(f"ℹ️ ما قدرت جهّز قراءة الخصائص: {e}")
    if not os.path.exists(args.leaf):
        print(f"ℹ️ ما لقيت {args.leaf}، فحص \"هل هاي ورقة؟\" رح يكون باللون الأخضر بس.")
    else:
        try:
            det = LeafDetector(args.leaf)
            dense = [l for l in model.layers if isinstance(l, keras.layers.Dense)][-1]
            if predictor is None:
                print("ℹ️ فاحص الأوراق ما بيشتغل مع هالموديل، رح نفحص باللون الأخضر بس.")
            elif not det.matches(dense.kernel):
                leaf = leaf_from_feature_model(det, model, keras)
                if leaf is not None:
                    predictor = make_branch_predictor(leaf[1])
                    leaf = det
                    print(f"🍃 فاحص الأوراق جاهز على خصائص {os.path.basename(det.feature_model)} "
                          f"(الحد {det.threshold:+.2f})")
                else:
                    print(f"ℹ️ {args.leaf} متدرّب على موديل تاني، رح نفحص باللون الأخضر بس.")
            else:
                leaf = det
                print(f"🍃 فاحص الأوراق جاهز (الحد {det.threshold:+.2f})")
        except Exception as e:
            print(f"ℹ️ ما قدرت إقرا {args.leaf}: {e}")

    analyze = make_analyzer(model, class_names, img_size, info=info, device=device, predictor=predictor, leaf=leaf)
    texts = ui_style.PhoneTexts(args.texts)
    # إشعارات ويندوز لتذكيرات العناية (زر الجرس)
    notifier = notify.Notifier(pd, texts, lang=args.lang, name_of=ptitle)
    notifier.start()
    dashboard_ui.NAME_OF = ptitle  # "تفاح #2" بلوحة الأرقام
    demo = build_demo(analyze, pd, info=info, start=args.lang, device=device, gradcam=gradcam, texts=texts, sync=sync,
                      notifier=notifier)
    try:
        launch_demo(demo, pd, host=args.host, port=args.port)
    finally:
        notifier.stop()
        sync.stop()


if __name__ == "__main__":
    main()
