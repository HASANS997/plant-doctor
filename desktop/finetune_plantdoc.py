"""
تدريب إضافي للموديل على صور حقيقية من الحقل (PlantDoc)، لأنو الموديل الأصلي شاف بس صور مختبر (PlantVillage:
ورقة وحدة على خلفية سادة)، فعلى صور الموبايل الحقيقية بيغلط كتير بنوع النبتة (مثلاً بيشوف التوت ذرة).

التشغيل (من جوا ~/plant-disease):
    python finetune_plantdoc.py --mode head      # آخر طبقة بس (فاحص الأوراق بيضل شغّال)
    python finetune_plantdoc.py --mode top       # آخر جزء من الشبكة كمان (أدق، بس بدو فاحص أوراق جديد)
    python finetune_plantdoc.py --eval plant_disease_model.keras plantdoc_head.keras ...

بيدرّب على صور PlantDoc/train (85%) + عيّنة من صور PlantVillage (حتى ما ينسى الصور النظيفة)،
وبيختار أحسن epoch حسب الـ 15% الباقية من PlantDoc/train. صور PlantDoc/test ما بتنشاف أبداً وقت التدريب.
"""
import argparse
import hashlib
import json
import os
import random
import sys
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np

IMG_EXTS = (".jpg", ".jpeg", ".png")
STORE = 256          # الصور بتنحفظ بالذاكرة بهالحجم، ومنقص منها 224 وقت التدريب
SIZE = 224

# أصناف PlantDoc → أصنافنا (class_names.json)
PLANTDOC_MAP = {
    "Apple Scab Leaf": "Apple___Apple_scab",
    "Apple leaf": "Apple___healthy",
    "Apple rust leaf": "Apple___Cedar_apple_rust",
    "Bell_pepper leaf spot": "Pepper,_bell___Bacterial_spot",
    "Bell_pepper leaf": "Pepper,_bell___healthy",
    "Blueberry leaf": "Blueberry___healthy",
    "Cherry leaf": "Cherry_(including_sour)___healthy",
    "Corn Gray leaf spot": "Corn_(maize)___Cercospora_leaf_spot Gray_leaf_spot",
    "Corn leaf blight": "Corn_(maize)___Northern_Leaf_Blight",
    "Corn rust leaf": "Corn_(maize)___Common_rust_",
    "Peach leaf": "Peach___healthy",
    "Potato leaf early blight": "Potato___Early_blight",
    "Potato leaf late blight": "Potato___Late_blight",
    "Potato leaf": "Potato___healthy",
    "Raspberry leaf": "Raspberry___healthy",
    "Soyabean leaf": "Soybean___healthy",
    "Soybean leaf": "Soybean___healthy",
    "Squash Powdery mildew leaf": "Squash___Powdery_mildew",
    "Strawberry leaf": "Strawberry___healthy",
    "Tomato Early blight leaf": "Tomato___Early_blight",
    "Tomato Septoria leaf spot": "Tomato___Septoria_leaf_spot",
    "Tomato leaf bacterial spot": "Tomato___Bacterial_spot",
    "Tomato leaf late blight": "Tomato___Late_blight",
    "Tomato leaf mosaic virus": "Tomato___Tomato_mosaic_virus",
    "Tomato leaf yellow virus": "Tomato___Tomato_Yellow_Leaf_Curl_Virus",
    "Tomato leaf": "Tomato___healthy",
    "Tomato mold leaf": "Tomato___Leaf_Mold",
    "Tomato two spotted spider mites leaf": "Tomato___Spider_mites Two-spotted_spider_mite",
    "grape leaf black rot": "Grape___Black_rot",
    "grape leaf": "Grape___healthy",
}


def md5(path):
    with open(path, "rb") as f:
        return hashlib.md5(f.read()).hexdigest()


def plantdoc_files(root, split, idx):
    """[(المسار، رقم الصنف)] لمجلد PlantDoc (train أو test)."""
    out, skipped = [], set()
    d = os.path.join(root, split)
    for c in sorted(os.listdir(d)):
        if c not in PLANTDOC_MAP:
            skipped.add(c)
            continue
        for f in sorted(os.listdir(os.path.join(d, c))):
            if f.lower().endswith(IMG_EXTS):
                out.append((os.path.join(d, c, f), idx[PLANTDOC_MAP[c]]))
    if skipped:
        print(f"⚠️ أصناف PlantDoc ما إلها مقابل عنا (تجاهلناها): {sorted(skipped)}")
    return out


def plantdoc_test(root, idx):
    """صور الـ test بعد ما نشيل المكرر من الـ train (PlantDoc فيها صور مكررة بين الاتنين)."""
    train_hashes = {md5(p) for p, _ in plantdoc_files(root, "train", idx)}
    test = plantdoc_files(root, "test", idx)
    clean = [(p, y) for p, y in test if md5(p) not in train_hashes]
    print(f"PlantDoc test: {len(clean)} صورة (شلنا {len(test) - len(clean)} مكررة من الـ train)")
    return clean


def plantvillage_split(data_dir, seed=42):
    """نفس تقسيم الـ notebook (70 / 15 / 15) → (train, test) كقوائم [(المسار، الصنف)]."""
    from sklearn.model_selection import train_test_split
    classes = sorted(d for d in os.listdir(data_dir) if os.path.isdir(os.path.join(data_dir, d)))
    paths, labels = [], []
    for i, c in enumerate(classes):
        for f in sorted(os.listdir(os.path.join(data_dir, c))):
            if f.lower().endswith(IMG_EXTS):
                paths.append(os.path.join(data_dir, c, f))
                labels.append(i)
    trp, tp, try_, ty = train_test_split(paths, labels, test_size=0.30, stratify=labels, random_state=seed)
    _, test_p, _, test_y = train_test_split(tp, ty, test_size=0.50, stratify=ty, random_state=seed)
    return list(zip(trp, try_)), list(zip(test_p, test_y))


def load(path, size):
    img = cv2.imread(path)
    if img is None:
        return None
    img = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)
    big = min(img.shape[:2]) >= 2 * size
    return cv2.resize(img, (size, size), interpolation=cv2.INTER_AREA if big else cv2.INTER_LINEAR)


def load_all(items, size):
    with ThreadPoolExecutor(16) as ex:
        imgs = list(ex.map(lambda it: load(it[0], size), items))
    keep = [i for i, im in enumerate(imgs) if im is not None]
    return np.stack([imgs[i] for i in keep]), np.array([items[i][1] for i in keep], np.int32)


def augment(img, rng):
    """قصة عشوائية (زوم لحد 40% من الصورة) + قلب + تغيير إضاءة/ألوان + تغبيش أحياناً."""
    h, w = img.shape[:2]
    scale, ratio = rng.uniform(0.4, 1.0), np.exp(rng.uniform(np.log(3 / 4), np.log(4 / 3)))
    cw = int(min(w, round(w * np.sqrt(scale * ratio))))
    ch = int(min(h, round(h * np.sqrt(scale / ratio))))
    x0, y0 = rng.integers(0, w - cw + 1), rng.integers(0, h - ch + 1)
    out = cv2.resize(img[y0:y0 + ch, x0:x0 + cw], (SIZE, SIZE), interpolation=cv2.INTER_LINEAR)
    if rng.random() < 0.5:
        out = out[:, ::-1]
    if rng.random() < 0.3:
        out = out[::-1]
    out = out.astype(np.float32)
    out = (out - out.mean()) * rng.uniform(0.75, 1.25) + out.mean() * rng.uniform(0.75, 1.25)   # تباين + إضاءة
    gray = out.mean(-1, keepdims=True)
    out = gray + (out - gray) * rng.uniform(0.7, 1.3)                                             # تشبّع الألوان
    out = np.clip(out, 0, 255)
    if rng.random() < 0.15:
        out = cv2.GaussianBlur(out, (0, 0), rng.uniform(0.5, 1.5))
    return out


def center(img):
    return cv2.resize(img, (SIZE, SIZE), interpolation=cv2.INTER_AREA).astype(np.float32)


def inference_parts(model, keras):
    """(الطبقات قبل GlobalAveragePooling وبعدها) بدون طبقات الـ augmentation."""
    chain = [l for l in model.layers
             if not isinstance(l, keras.layers.InputLayer) and "augmentation" not in l.name]
    return chain


def build(model, keras, mode, unfreeze):
    chain = inference_parts(model, keras)
    base = next(l for l in chain if isinstance(l, keras.Model))
    if mode == "head":
        base.trainable = False
    else:
        base.trainable = True
        for l in base.layers[:-unfreeze]:
            l.trainable = False
        for l in base.layers:                 # BatchNorm بيضل بوضع الاستخدام (إحصائيات PlantVillage ثابتة)
            if isinstance(l, keras.layers.BatchNormalization):
                l.trainable = False
    inp = keras.Input((SIZE, SIZE, 3), name="image")
    x = inp
    for l in chain:
        x = l(x, training=False) if l is base else l(x)
    return keras.Model(inp, x, name="plant_disease_plantdoc")


def evaluate(paths, classes, pd_test, pv_test, plant_of):
    import keras
    for path in paths:
        model = keras.models.load_model(path)
        rows = []
        for name, (x, y) in (("PlantDoc test (حقيقية)", pd_test), ("PlantVillage test (مختبر)", pv_test)):
            p = model.predict(x, batch_size=64, verbose=0)
            pred = p.argmax(1)
            cls = float((pred == y).mean())
            plant = float(np.mean([plant_of[a] == plant_of[b] for a, b in zip(pred, y)]))
            rows.append(f"{name}: الصنف {cls:6.1%}  النبتة {plant:6.1%}")
        print(f"\n== {path}\n   " + "\n   ".join(rows))
        if pd_test is not None:
            x, y = pd_test
            pred = model.predict(x, batch_size=64, verbose=0).argmax(1)
            for want in ("Blueberry", "Corn_(maize)", "Soybean", "Raspberry"):
                m = np.array([plant_of[v] == want for v in y])
                if m.any():
                    got = [plant_of[v] for v in pred[m]]
                    print(f"   {want:13s} n={m.sum():3d}  صح {np.mean([g == want for g in got]):5.1%}  "
                          f"أكتر غلط: {max(set(got) - {want}, key=got.count, default='-')}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="plant_disease_model.keras")
    ap.add_argument("--classes", default="class_names.json")
    ap.add_argument("--plantdoc", default="PlantDoc-Dataset")
    ap.add_argument("--plantvillage", default="PlantVillage-Dataset/raw/color")
    ap.add_argument("--mode", choices=["head", "top"], default="top")
    ap.add_argument("--unfreeze", type=int, default=40, help="كم طبقة من آخر MobileNetV2 بتتدرّب (mode=top)")
    ap.add_argument("--pv-per-class", type=int, default=120)
    ap.add_argument("--epochs", type=int, default=14)
    ap.add_argument("--lr", type=float, default=None)
    ap.add_argument("--out", default=None)
    ap.add_argument("--eval", nargs="+", default=None, help="بس قارن هالموديلات على صور الـ test")
    ap.add_argument("--pv-test", type=int, default=1500)
    args = ap.parse_args()

    with open(args.classes, encoding="utf-8") as f:
        classes = json.load(f)
    idx = {c: i for i, c in enumerate(classes)}
    plant_of = [c.split("___")[0] for c in classes]
    rnd = random.Random(0)

    pd_test_items = plantdoc_test(args.plantdoc, idx)
    pv_train_items, pv_test_items = plantvillage_split(args.plantvillage)
    pv_test_items = rnd.sample(pv_test_items, min(args.pv_test, len(pv_test_items)))
    print("⏳ عم حمّل صور الـ test...")
    pd_test = load_all(pd_test_items, SIZE)
    pv_test = load_all(pv_test_items, SIZE)
    pd_test = (pd_test[0].astype(np.float32), pd_test[1])
    pv_test = (pv_test[0].astype(np.float32), pv_test[1])

    if args.eval:
        evaluate(args.eval, classes, pd_test, pv_test, plant_of)
        return

    import keras
    from sklearn.model_selection import train_test_split

    pd_items = plantdoc_files(args.plantdoc, "train", idx)
    test_hashes = {md5(p) for p, _ in pd_test_items}
    pd_items = [it for it in pd_items if md5(it[0]) not in test_hashes]
    tr, va = train_test_split(pd_items, test_size=0.15, stratify=[y for _, y in pd_items], random_state=0)
    by_class = {}
    for p, y in pv_train_items:
        by_class.setdefault(y, []).append((p, y))
    pv_items = [it for v in by_class.values() for it in rnd.sample(v, min(args.pv_per_class, len(v)))]
    print(f"تدريب: PlantDoc {len(tr)} + PlantVillage {len(pv_items)}  |  validation: PlantDoc {len(va)}")

    print("⏳ عم حمّل صور التدريب...")
    x_pd, y_pd = load_all(tr, STORE)
    x_pv, y_pv = load_all(pv_items, STORE)
    x_va, y_va = load_all(va, SIZE)
    x_va = x_va.astype(np.float32)
    x_tr = np.concatenate([x_pd, x_pv])
    y_tr = np.concatenate([y_pd, y_pv])
    # صور PlantDoc بتنشاف ضعف صور PlantVillage (هي اللي بتشبه صور الموبايل)
    weights = np.concatenate([np.full(len(y_pd), 2.0), np.full(len(y_pv), 1.0)])
    weights /= weights.sum()

    class Batches(keras.utils.PyDataset):
        def __init__(self, steps, bs=32, **kw):
            super().__init__(**kw)
            self.steps, self.bs = steps, bs

        def __len__(self):
            return self.steps

        def __getitem__(self, i):
            rng = np.random.default_rng()
            pick = rng.choice(len(y_tr), self.bs, p=weights)
            return np.stack([augment(x_tr[j], rng) for j in pick]), y_tr[pick]

    model = keras.models.load_model(args.model)
    net = build(model, keras, args.mode, args.unfreeze)
    lr = args.lr or (1e-3 if args.mode == "head" else 1e-4)
    net.compile(optimizer=keras.optimizers.Adam(lr),
                loss=keras.losses.SparseCategoricalCrossentropy(),
                metrics=["accuracy"])
    out = args.out or f"plantdoc_{args.mode}.keras"
    print(f"الوضع: {args.mode}  طبقات بتتدرّب: {sum(int(np.prod(w.shape)) for w in net.trainable_weights):,} وزن  lr={lr}")
    steps = int(np.ceil(len(y_pd) * 2 / 32))
    net.fit(Batches(steps, workers=8, use_multiprocessing=False), epochs=args.epochs,
            validation_data=(x_va, y_va), verbose=2,
            callbacks=[keras.callbacks.ModelCheckpoint(out, monitor="val_accuracy", save_best_only=True, mode="max"),
                       keras.callbacks.ReduceLROnPlateau(monitor="val_accuracy", factor=0.3, patience=2, mode="max"),
                       keras.callbacks.EarlyStopping(monitor="val_accuracy", patience=4, mode="max")])
    print(f"✅ انحفظ أحسن موديل: {out}")
    evaluate([args.model, out], classes, pd_test, pv_test, plant_of)


if __name__ == "__main__":
    main()
