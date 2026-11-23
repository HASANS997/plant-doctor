"""
تحويل الموديل لـ TensorFlow Lite (لتطبيق الموبايل) + التأكد إنو دقته نفس دقة الموديل الأصلي.

التشغيل (من جوا ~/plant-disease والبيئة مفعّلة):
    python convert_tflite.py --out /mnt/c/Users/Owner/AndroidStudioProjects/plant_doctor/assets

بيطلّع بمجلد --out:
    plant_disease.tflite   الموديل للموبايل
    labels.json            أسماء الأصناف بالعربي والإنجليزي والتركي

وإذا في leaf_detector.json بنفس المجلد (فاحص "ورقة ولا لأ")، بينضاف للموديل كمخرج 39:
مخرج الموديل بيصير [38 احتمال + نتيجة الفاحص]، و labels.json فيه "leaf_threshold".

خيارات:
    --check 1000      عدد صور الـ test اللي منقارن عليها (0 = بدون فحص)
    --quantize        موديل أصغر (تقريباً 4 مرات) بس ممكن ما يشتغل على كل نسخ مكتبة الموبايل
"""
import argparse
import hashlib
import json
import os
import random
import shutil
import sys
import time

import cv2
import numpy as np

IMG_EXTS = (".jpg", ".jpeg", ".png")


def test_split(data_dir, seed=42):
    """نفس تقسيم الـ notebook بالزبط (الخطوة 6) → صور الـ test وأرقام أصنافها."""
    from sklearn.model_selection import train_test_split
    classes = sorted(d for d in os.listdir(data_dir) if os.path.isdir(os.path.join(data_dir, d)))
    paths, labels = [], []
    for i, c in enumerate(classes):
        for f in sorted(os.listdir(os.path.join(data_dir, c))):
            if f.lower().endswith(IMG_EXTS):
                paths.append(os.path.join(data_dir, c, f))
                labels.append(i)
    labels = np.array(labels)
    _, tp, _, ty = train_test_split(paths, labels, test_size=0.30, stratify=labels, random_state=seed)
    _, test_p, _, test_y = train_test_split(tp, ty, test_size=0.50, stratify=ty, random_state=seed)
    return classes, list(test_p), np.asarray(test_y)


def load_rgb(path, size):
    img = cv2.cvtColor(cv2.imread(path), cv2.COLOR_BGR2RGB)
    return cv2.resize(img, (size, size), interpolation=cv2.INTER_LINEAR).astype("float32")


def inference_model(model, keras):
    """نسخة من الموديل بدون طبقات الـ augmentation.
    هاي الطبقات بتشتغل وقت التدريب بس، و TFLite ما بيدعم عملياتها العشوائية."""
    chain = [l for l in model.layers if not isinstance(l, keras.layers.InputLayer)]
    aug = [l for l in chain if "augmentation" in l.name]
    if not aug:
        return model
    inp = keras.Input(shape=model.input_shape[1:], name="image")
    x = inp
    for layer in chain:
        if any(layer is a for a in aug):
            continue
        x = layer(x)
    inf = keras.Model(inp, x, name=f"{model.name}_inference")
    # تأكد إنو النسخة الجديدة بتعطي نفس النتيجة بالزبط
    probe = (np.random.default_rng(0).random((2,) + tuple(model.input_shape[1:])) * 255).astype("float32")
    diff = float(np.abs(np.asarray(model(probe, training=False)) - np.asarray(inf(probe))).max())
    if diff > 1e-4:
        sys.exit(f"❌ النسخة بدون augmentation مش مطابقة للأصلية (فرق {diff:.2e}). ابعت هالرسالة لـ Claude.")
    print(f"✅ شلت طبقات الـ augmentation ({', '.join(a.name for a in aug)}) — النتيجة مطابقة")
    return inf


def add_leaf_output(model, keras, det):
    """بيضيف فاحص "ورقة ولا لأ" للموديل: المخرج بيصير [الاحتمالات..., نتيجة الفاحص]."""
    chain = [l for l in model.layers if not isinstance(l, keras.layers.InputLayer)]
    pools = [i for i, l in enumerate(chain) if isinstance(l, keras.layers.GlobalAveragePooling2D)]
    dense = [l for l in chain if isinstance(l, keras.layers.Dense)][-1]
    fp = hashlib.sha1(np.asarray(dense.kernel, np.float32).round(4).tobytes()).hexdigest()[:16]
    inp = keras.Input(shape=model.input_shape[1:], name="image")
    if pools and det.get("model_fingerprint") in (None, fp):
        x = inp
        for layer in chain[:pools[-1] + 1]:
            x = layer(x)
        probs = x
        for layer in chain[pools[-1] + 1:]:
            probs = layer(probs)
    else:
        # موديل متدرّب تدريب إضافي: الفاحص بيقرأ خصائص الموديل القديم (ذيل تاني من نفس أول الشبكة)
        from app import LeafDetector, leaf_from_feature_model
        found = leaf_from_feature_model(LeafDetector(det["_path"]), model, keras)
        if found is None:
            print("⚠️ leaf_detector.json مش لهالموديل، رح نحوّل بدونه.")
            return model, False
        probs, x = found[1](inp)
        print(f"🌿 فاحص الأوراق على ذيل {det['feature_model']} (أول الشبكة مشترك)")
    leaf = keras.layers.Dense(1, name="leaf_score")
    score = leaf(x)
    leaf.set_weights([np.asarray(det["w"], np.float32)[:, None], np.asarray([det["b"]], np.float32)])
    out = keras.layers.Concatenate(name="probs_and_leaf_score")([probs, score])
    print(f"🍃 انضاف فاحص الأوراق للموديل (الحد {det['threshold']:+.2f})")
    return keras.Model(inp, out, name=f"{model.name}_with_leaf_check"), True


def make_interpreter(model_path):
    try:                                   # LiteRT (البديل الجديد لـ tf.lite)
        from ai_edge_litert.interpreter import Interpreter
        source = "ai_edge_litert"
    except ImportError:
        import tensorflow as tf
        Interpreter = tf.lite.Interpreter
        source = "tf.lite"
    it = Interpreter(model_path=model_path)
    it.allocate_tensors()
    return it, source


def main():
    ap = argparse.ArgumentParser(description="Convert the plant disease model to TensorFlow Lite")
    ap.add_argument("--model", default="plant_disease_model.keras")
    ap.add_argument("--classes", default="class_names.json")
    ap.add_argument("--data", default="PlantVillage-Dataset/raw/color")
    ap.add_argument("--out", default="mobile_assets")
    ap.add_argument("--check", type=int, default=1000)
    ap.add_argument("--quantize", action="store_true")
    ap.add_argument("--leaf", default="leaf_detector.json", help="فاحص \"ورقة ولا لأ\" (إذا موجود بينضاف للموديل)")
    args = ap.parse_args()

    for p in (args.model, args.classes):
        if not os.path.exists(p):
            sys.exit(f"❌ ما لقيت {os.path.abspath(p)} — شغّل السكربت من مجلد ~/plant-disease")
    os.makedirs(args.out, exist_ok=True)

    import tensorflow as tf
    from tensorflow import keras
    if not hasattr(tf, "lite") or not hasattr(tf.lite, "TFLiteConverter"):
        sys.exit("❌ نسخة TensorFlow هاي ما فيها محوّل TFLite. ابعت هالرسالة لـ Claude.")

    with open(args.classes, encoding="utf-8") as f:
        class_names = json.load(f)
    model = keras.models.load_model(args.model)
    size = model.input_shape[1]
    print(f"✅ الموديل: {len(class_names)} صنف، {size}×{size}")

    # ---------------------------------------------------------------- 1) التحويل
    print("⏳ عم حوّل لـ TFLite...")
    export_dir = "tflite_export_tmp"
    shutil.rmtree(export_dir, ignore_errors=True)
    mobile_model = inference_model(model, keras)
    det, with_leaf = None, False
    if os.path.exists(args.leaf):
        with open(args.leaf, encoding="utf-8") as f:
            det = json.load(f)
        det["_path"] = args.leaf
        mobile_model, with_leaf = add_leaf_output(mobile_model, keras, det)
    if hasattr(mobile_model, "export"):    # Keras 3
        try:
            mobile_model.export(export_dir, verbose=False)
        except TypeError:
            mobile_model.export(export_dir)
    else:                                  # Keras 2
        tf.saved_model.save(mobile_model, export_dir)
    converter = tf.lite.TFLiteConverter.from_saved_model(export_dir)
    if args.quantize:
        converter.optimizations = [tf.lite.Optimize.DEFAULT]
    tflite_bytes = converter.convert()
    shutil.rmtree(export_dir, ignore_errors=True)
    tflite_path = os.path.join(args.out, "plant_disease.tflite")
    with open(tflite_path, "wb") as f:
        f.write(tflite_bytes)
    print(f"✅ {tflite_path} — {len(tflite_bytes) / 1e6:.1f} MB")

    # ---------------------------------------------------------------- 2) أسماء الأصناف
    from app import PLANTS, DISEASES        # نفس ترجمات واجهة app.py
    labels = []
    for c in class_names:
        plant, disease = c.split("___", 1) if "___" in c else (c, "")
        p = PLANTS.get(plant, (plant,) * 3)
        d = DISEASES.get(disease, (disease.replace("_", " ").strip(),) * 3)
        labels.append({
            "id": c,
            "healthy": disease == "healthy",
            "plant": {"ar": p[0], "en": p[1], "tr": p[2]},
            "disease": {"ar": d[0], "en": d[1], "tr": d[2]},
        })
    labels_path = os.path.join(args.out, "labels.json")
    with open(labels_path, "w", encoding="utf-8") as f:
        meta = {"input_size": size, "classes": labels}
        if with_leaf:
            meta["leaf_threshold"] = det["threshold"]
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print(f"✅ {labels_path}")

    # ---------------------------------------------------------------- 3) المقارنة
    if args.check <= 0:
        return
    if not os.path.isdir(args.data):
        print(f"⚠️ ما لقيت البيانات بـ {args.data}، تخطّيت المقارنة.")
        return
    classes, test_p, test_y = test_split(args.data)
    if classes != class_names:
        print("⚠️ أسماء الأصناف بالبيانات مش مطابقة لـ class_names.json، تخطّيت المقارنة.")
        return
    idx = random.Random(0).sample(range(len(test_p)), min(args.check, len(test_p)))
    print(f"⏳ عم قارن الموديلين على {len(idx)} صورة test...")

    interp, source = make_interpreter(tflite_path)
    inp = interp.get_input_details()[0]
    out = interp.get_output_details()[0]
    keras_pred, lite_pred, max_diff, t_lite = [], [], 0.0, 0.0
    for start in range(0, len(idx), 64):
        batch = np.stack([load_rgb(test_p[i], size) for i in idx[start:start + 64]])
        kp = model.predict(batch, verbose=0)
        for j, x in enumerate(batch):
            t0 = time.perf_counter()
            interp.set_tensor(inp["index"], x[None, ...].astype(inp["dtype"]))
            interp.invoke()
            lp = interp.get_tensor(out["index"])[0][:len(class_names)]  # بدون نتيجة فاحص الأوراق
            t_lite += time.perf_counter() - t0
            keras_pred.append(int(kp[j].argmax()))
            lite_pred.append(int(lp.argmax()))
            max_diff = max(max_diff, float(np.abs(kp[j] - lp).max()))
    y = test_y[idx]
    keras_pred, lite_pred = np.array(keras_pred), np.array(lite_pred)
    print("\n================ النتيجة ================")
    print(f"دقة الموديل الأصلي (Keras):   {(keras_pred == y).mean():.2%}")
    print(f"دقة موديل الموبايل (TFLite):  {(lite_pred == y).mean():.2%}")
    print(f"تطابق التنبؤات بينهم:         {(keras_pred == lite_pred).mean():.2%}")
    print(f"أكبر فرق بالاحتمالات:          {max_diff:.4f}")
    print(f"وقت الصورة على المعالج:        {t_lite / len(idx) * 1000:.0f} ms ({source})")
    print("=========================================")


if __name__ == "__main__":
    main()
