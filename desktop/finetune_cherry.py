"""
تدريب إضافي لورق الكرز على صور حقيقية (موبايل/حقل).

المشكلة: على صور PlantDoc الحقيقية الموديل بيعرف الكرز 3 من 10 بس (بيشوفه تفاح غالباً)، لأنو PlantDoc فيها
47 صورة كرز بس (كلها سليمة، وما في ولا صورة بياض دقيقي)، وصور PlantVillage كلها ورقة وحدة على خلفية رمادية.

الحل:
  1. صور مركّبة: منقص ورقة الكرز من صور PlantVillage (الخلفية رمادية فسهل نقصها) ومنحطها (ورقة أو كذا ورقة،
     بأحجام ودوران وإضاءة مختلفة) على خلفيات حقيقية من PlantDoc. هيك الموديل بيشوف كرز سليم وكرز فيه بياض
     دقيقي "بالحقل". منعمل نفس الشي لكل الأصناف التانية كمان (بنسبة أقل)، حتى ما يتعلّم إنو "صورة مركّبة = كرز".
  2. صور الكرز الحقيقية من PlantDoc بتنشاف أكتر (وزن أعلى).
  3. نفس طبقات finetune_plantdoc.py (آخر 40 طبقة) فأول الشبكة بيضل نفسه وفاحص الأوراق بيضل شغّال.

التشغيل (من جوا ~/plant-disease):
    python finetune_cherry.py                       # بيبلّش من plant_disease_model.keras، بيحفظ cherry_top.keras
    python finetune_cherry.py --eval a.keras b.keras
"""
import argparse
import collections
import json
import os
import random

import cv2
import numpy as np

import finetune_plantdoc as F

SIZE, STORE = F.SIZE, F.STORE
CHERRY = "Cherry_(including_sour)"


# ------------------------------------------------------------------ قص الورقة من صورة PlantVillage
def leaf_cutout(img):
    """(الورقة RGB، القناع 0..1) أو None. الخلفية بـ PlantVillage رمادية (تشبّع قليل)."""
    hsv = cv2.cvtColor(img, cv2.COLOR_RGB2HSV)
    sat = hsv[..., 1]
    mask = (sat > 38).astype(np.uint8)
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((9, 9), np.uint8))
    n, lab, stats, _ = cv2.connectedComponentsWithStats(mask)
    if n < 2:
        return None
    big = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
    area = stats[big, cv2.CC_STAT_AREA]
    if area < 0.08 * mask.size or area > 0.9 * mask.size:
        return None
    m = (lab == big).astype(np.uint8)
    # البقع البيضا (البياض الدقيقي) جوا الورقة: منعبّي الفراغات
    cnts, _ = cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    m = np.zeros_like(m)
    cv2.drawContours(m, cnts, -1, 1, thickness=cv2.FILLED)
    x, y, w, h = cv2.boundingRect(m)
    soft = cv2.GaussianBlur(m.astype(np.float32), (0, 0), 1.2)
    return img[y:y + h, x:x + w], soft[y:y + h, x:x + w]


def paste(canvas, leaf, mask, rng):
    """بيحط الورقة على canvas (224x224 float) بحجم ودوران ومكان عشوائي."""
    h, w = leaf.shape[:2]
    target = rng.uniform(0.45, 1.0) * SIZE
    s = target / max(h, w)
    leaf = cv2.resize(leaf, (max(4, int(w * s)), max(4, int(h * s))), interpolation=cv2.INTER_AREA)
    mask = cv2.resize(mask, (leaf.shape[1], leaf.shape[0]), interpolation=cv2.INTER_LINEAR)
    # دوران حوالين المركز مع مكان كفاية
    d = int(np.ceil(np.hypot(*leaf.shape[:2])))
    pad_l = np.zeros((d, d, 3), np.float32)
    pad_m = np.zeros((d, d), np.float32)
    oy, ox = (d - leaf.shape[0]) // 2, (d - leaf.shape[1]) // 2
    pad_l[oy:oy + leaf.shape[0], ox:ox + leaf.shape[1]] = leaf
    pad_m[oy:oy + leaf.shape[0], ox:ox + leaf.shape[1]] = mask
    M = cv2.getRotationMatrix2D((d / 2, d / 2), rng.uniform(0, 360), 1.0)
    pad_l = cv2.warpAffine(pad_l, M, (d, d), flags=cv2.INTER_LINEAR)
    pad_m = cv2.warpAffine(pad_m, M, (d, d), flags=cv2.INTER_LINEAR)
    # الإضاءة: الورقة بتاخد شوي من لون/إضاءة الخلفية (متل الشمس والظل بالحقل)
    tint = (canvas.reshape(-1, 3).mean(0) + 1) / (pad_l[pad_m > 0.5].reshape(-1, 3).mean(0) + 1) if (pad_m > 0.5).any() else 1
    pad_l = pad_l * (np.asarray(tint) ** rng.uniform(0.1, 0.35)) * rng.uniform(0.75, 1.2)
    # المكان: المركز جوا الصورة (ممكن الورقة تطلع شوي برّا)
    cx, cy = rng.uniform(0.25, 0.75) * SIZE, rng.uniform(0.25, 0.75) * SIZE
    x0, y0 = int(cx - d / 2), int(cy - d / 2)
    sx0, sy0 = max(0, -x0), max(0, -y0)
    ex0, ey0 = max(0, x0), max(0, y0)
    ex1, ey1 = min(SIZE, x0 + d), min(SIZE, y0 + d)
    if ex1 <= ex0 or ey1 <= ey0:
        return canvas
    a = pad_m[sy0:sy0 + ey1 - ey0, sx0:sx0 + ex1 - ex0, None]
    region = canvas[ey0:ey1, ex0:ex1]
    canvas[ey0:ey1, ex0:ex1] = region * (1 - a) + pad_l[sy0:sy0 + ey1 - ey0, sx0:sx0 + ex1 - ex0] * a
    return canvas


def background(bgs, rng):
    """خلفية حقيقية من PlantDoc: قصة عشوائية، وأحياناً مغبّشة (عمق الصورة)."""
    b = bgs[rng.integers(len(bgs))]
    c = int(rng.uniform(0.5, 1.0) * b.shape[0])
    x0, y0 = rng.integers(0, b.shape[1] - c + 1), rng.integers(0, b.shape[0] - c + 1)
    out = cv2.resize(b[y0:y0 + c, x0:x0 + c], (SIZE, SIZE), interpolation=cv2.INTER_LINEAR).astype(np.float32)
    if rng.random() < 0.6:
        out = cv2.GaussianBlur(out, (0, 0), rng.uniform(1.5, 5))
    return out


def composite(cuts, bgs, rng):
    """ورقة (أو 2-3 من نفس الصنف) على خلفية حقيقية، وبعدين نفس augmentation الإضاءة/الألوان."""
    canvas = background(bgs, rng)
    k = 1 if rng.random() < 0.55 else int(rng.integers(2, 4))
    for _ in range(k):
        leaf, mask = cuts[rng.integers(len(cuts))]
        canvas = paste(canvas, leaf.astype(np.float32), mask, rng)
    out = np.clip(canvas, 0, 255).astype(np.uint8)
    return F.augment(cv2.resize(out, (STORE, STORE)), rng)


# ------------------------------------------------------------------ التقييم
def evaluate(paths, classes, sets):
    import keras
    plant_of = [c.split("___")[0] for c in classes]
    for path in paths:
        model = keras.models.load_model(path)
        print(f"\n== {path}")
        for name, (x, y) in sets.items():
            pred = model.predict(x, batch_size=64, verbose=0).argmax(1)
            cls = float((pred == y).mean())
            plant = float(np.mean([plant_of[a] == plant_of[b] for a, b in zip(pred, y)]))
            extra = ""
            if "tomato" in name:
                # كل صنف لحالو: قديش صح، وشو قال بدالو
                print(f"   {name:34s} n={len(y):4d}  الصنف {cls:6.1%}")
                for c in sorted(set(y.tolist())):
                    k = y == c
                    wrong = collections.Counter(classes[a].split("___")[-1][:16] for a in pred[k] if a != c).most_common(2)
                    print(f"      {classes[c].split('___')[-1][:24]:24s} {int((pred[k] == c).sum()):3d}/{int(k.sum()):<3d} غلط: {wrong}")
                continue
            if "cherry" not in name:
                fp = int(np.sum([(plant_of[a] == CHERRY) and (plant_of[b] != CHERRY) for a, b in zip(pred, y)]))
                extra = f"  (غلط قال كرز: {fp})"
            else:
                wrong = collections.Counter(plant_of[a] for a in pred if plant_of[a] != CHERRY).most_common(3)
                extra = f"  أكتر غلط: {wrong}"
            print(f"   {name:34s} n={len(y):4d}  الصنف {cls:6.1%}  النبتة {plant:6.1%}{extra}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="plant_disease_model.keras")
    ap.add_argument("--classes", default="class_names.json")
    ap.add_argument("--plantdoc", default="PlantDoc-Dataset")
    ap.add_argument("--plantvillage", default="PlantVillage-Dataset/raw/color")
    ap.add_argument("--unfreeze", type=int, default=40)
    ap.add_argument("--pv-per-class", type=int, default=120)
    ap.add_argument("--cherry-pv", type=int, default=500, help="كم صورة PlantVillage من كل صنف كرز للتركيب")
    ap.add_argument("--other-cuts", type=int, default=40, help="كم ورقة مقصوصة من كل صنف تاني")
    ap.add_argument("--composite", type=float, default=0.3, help="نسبة الصور المركّبة بكل batch")
    ap.add_argument("--cherry-share", type=float, default=0.5, help="من الصور المركّبة، قديش كرز")
    ap.add_argument("--cherry-weight", type=float, default=4.0, help="وزن صور الكرز الحقيقية من PlantDoc")
    ap.add_argument("--epochs", type=int, default=14)
    ap.add_argument("--lr", type=float, default=5e-5)
    ap.add_argument("--out", default="cherry_top.keras")
    ap.add_argument("--inat", nargs="+", default=None,
                    help="مجلدات صور iNaturalist (فيها selected.csv من inat_filter.py): مجلد (كرز سليم) أو مجلد=الصنف")
    ap.add_argument("--inat-weight", type=float, default=3.0,
                    help="وزن صور iNaturalist كلها سوا، بالنسبة لصنف واحد عادي من PlantDoc")
    ap.add_argument("--inat-label", choices=["species", "healthy"], default="species",
                    help="species: الموديل بيتعلّم من صور iNaturalist نوع النبتة بس (ما في تشخيص صحي بالمصدر)؛ "
                         "healthy: الطريقة القديمة، كل الصور بتنحسب سليمة (للمقارنة)")
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--boost", nargs="+", default=[],
                    help="أصناف الموديل بيخلط فيها: الصنف=المضاعف لوزن صوره الحقيقية من PlantDoc (مثلاً Tomato___Leaf_Mold=3)")
    ap.add_argument("--eval", nargs="+", default=None)
    ap.add_argument("--save-samples", default=None, help="مجلد لحفظ عيّنة من الصور المركّبة (للفحص بالعين)")
    args = ap.parse_args()

    with open(args.classes, encoding="utf-8") as f:
        classes = json.load(f)
    idx = {c: i for i, c in enumerate(classes)}
    plant_of = [c.split("___")[0] for c in classes]
    is_cherry = np.array([p == CHERRY for p in plant_of])
    rnd = random.Random(0)

    # ---- صور الاختبار (ما بتنشاف وقت التدريب)
    pd_test_items = F.plantdoc_test(args.plantdoc, idx)
    pv_train_items, pv_test_items = F.plantvillage_split(args.plantvillage)
    pv_test_small = rnd.sample(pv_test_items, 1500)
    pv_test_cherry = [it for it in pv_test_items if is_cherry[it[1]]]
    print("⏳ صور الاختبار...")
    sets = {}
    for name, items in (("PlantDoc test (حقيقية، كلها)", pd_test_items),
                        ("PlantDoc test cherry (حقيقية)", [it for it in pd_test_items if is_cherry[it[1]]]),
                        ("PlantVillage test (مختبر)", pv_test_small),
                        ("PlantVillage test cherry", pv_test_cherry)):
        x, y = F.load_all(items, SIZE)
        sets[name] = (x.astype(np.float32), y)

    # ---- تقسيم PlantDoc/train (نفس finetune_plantdoc.py)
    from sklearn.model_selection import train_test_split
    pd_items = F.plantdoc_files(args.plantdoc, "train", idx)
    test_hashes = {F.md5(p) for p, _ in pd_test_items}
    pd_items = [it for it in pd_items if F.md5(it[0]) not in test_hashes]
    tr, va = train_test_split(pd_items, test_size=0.15, stratify=[y for _, y in pd_items], random_state=0)
    va_cherry = [it for it in va if is_cherry[it[1]]]
    x_vc, y_vc = F.load_all(va_cherry, SIZE)
    sets["PlantDoc val cherry (حقيقية)"] = (x_vc.astype(np.float32), y_vc)
    is_tomato = np.array([p == "Tomato" for p in plant_of])
    for name, items in (("PlantDoc test tomato (حقيقية)", [it for it in pd_test_items if is_tomato[it[1]]]),
                        ("PlantDoc val tomato (حقيقية)", [it for it in va if is_tomato[it[1]]])):
        x, y = F.load_all(items, SIZE)
        sets[name] = (x.astype(np.float32), y)
    inat_train = []  # [(قائمة الصور، الصنف)] لكل مجلد
    import csv
    for spec in args.inat or []:
        folder, _, cls = spec.partition("=")
        label = idx[cls or CHERRY + "___healthy"]
        sel = list(csv.DictReader(open(os.path.join(folder, "selected.csv"), encoding="utf-8")))
        path = lambda r, folder=folder: os.path.join(folder, "images", r["file"])
        inat_train.append([(path(r), label) for r in sel if r["split"] == "train"])
        x_it, y_it = F.load_all([(path(r), label) for r in sel if r["split"] == "test"], SIZE)
        plant = classes[label].split("___")[0]
        name = "iNat test cherry (حقيقية)" if plant == CHERRY else f"iNat test {plant.split('_')[0]}"
        sets[name] = (x_it.astype(np.float32), y_it)

    if args.eval:
        evaluate(args.eval, classes, sets)
        return

    import keras

    by_class = collections.defaultdict(list)
    for p, y in pv_train_items:
        by_class[y].append((p, y))
    pv_items = [it for v in by_class.values() for it in rnd.sample(v, min(args.pv_per_class, len(v)))]

    print("⏳ صور التدريب...")
    x_pd, y_pd = F.load_all(tr, STORE)
    x_pv, y_pv = F.load_all(pv_items, STORE)
    x_va, y_va = F.load_all(va, SIZE)
    x_va = x_va.astype(np.float32)

    # ---- أوراق مقصوصة للتركيب: الكرز كتير، وكل صنف تاني شوي
    cut_items = []
    for c, v in by_class.items():
        n = args.cherry_pv if is_cherry[c] else args.other_cuts
        cut_items += rnd.sample(v, min(n, len(v)))
    x_cut, y_cut = F.load_all(cut_items, STORE)
    cuts = collections.defaultdict(list)
    for img, y in zip(x_cut, y_cut):
        c = leaf_cutout(img)
        if c is not None:
            cuts[int(y)].append(c)
    cherry_classes = [c for c in cuts if is_cherry[c]]
    other_classes = [c for c in cuts if not is_cherry[c]]
    print("أوراق مقصوصة: " + ", ".join(f"{classes[c].split('___')[-1]}:{len(cuts[c])}" for c in cherry_classes)
          + f"  + {sum(len(cuts[c]) for c in other_classes)} من {len(other_classes)} صنف تاني")
    # الخلفيات: صور PlantDoc/train الحقيقية (كل الأصناف)
    bgs = list(x_pd)

    if args.save_samples:
        os.makedirs(args.save_samples, exist_ok=True)
        rng = np.random.default_rng(1)
        for i in range(24):
            c = cherry_classes[i % len(cherry_classes)] if i < 16 else other_classes[rng.integers(len(other_classes))]
            im = composite(cuts[c], bgs, rng)
            cv2.imwrite(os.path.join(args.save_samples, f"{i:02d}_{classes[c].split('___')[-1][:20]}.jpg"),
                        cv2.cvtColor(np.clip(im, 0, 255).astype(np.uint8), cv2.COLOR_RGB2BGR))
        print(f"🖼  عيّنات بـ {args.save_samples}")
        if args.epochs == 0:
            return

    x_tr = np.concatenate([x_pd, x_pv])
    y_tr = np.concatenate([y_pd, y_pv])
    # صور PlantDoc ضعف PlantVillage، وصور الكرز الحقيقية أكتر كمان
    w_pd = np.where(is_cherry[y_pd], 2.0 * args.cherry_weight, 2.0)
    for spec in args.boost:
        name, _, k = spec.partition("=")
        w_pd = np.where(y_pd == idx[name], w_pd * float(k), w_pd)
        print(f"وزن أكبر ×{k}: {name} ({int((y_pd == idx[name]).sum())} صورة حقيقية)")
    weights = np.concatenate([w_pd, np.full(len(y_pv), 1.0)])
    per_class = 2.0 * len(y_pd) / len(set(y_pd.tolist()))
    for items in inat_train:
        x_in, y_in = F.load_all(items, STORE)
        # كل مجلد سوا وزنه متل inat_weight صنف من PlantDoc (حتى ما يطغى نبات على التاني)
        weights = np.concatenate([weights, np.full(len(y_in), args.inat_weight * per_class / len(y_in))])
        x_tr = np.concatenate([x_tr, x_in])
        y_tr = np.concatenate([y_tr, y_in])
        print(f"iNaturalist: {len(y_in)} صورة {classes[int(y_in[0])]} للتدريب")
    weights /= weights.sum()

    # الهدف: صف احتمالات 0/1 لكل صورة. صورة عادية = صنف واحد. صورة iNaturalist = كل أصناف نفس النبتة،
    # لأنو المصدر بيعرف نوع النبتة بس، وما بيقول إذا الورقة سليمة أو مريضة.
    one_hot = np.eye(len(classes), dtype=np.float32)
    species = np.array([[a == b for b in plant_of] for a in plant_of], np.float32)
    n_inat = len(y_tr) - len(y_pd) - len(y_pv)
    t_tr = one_hot[y_tr]
    if args.inat_label == "species" and n_inat:
        t_tr[-n_inat:] = species[y_tr[-n_inat:]]
    print(f"iNaturalist: الهدف = {args.inat_label} ({n_inat} صورة)  seed={args.seed}")

    def species_loss(t, p):
        """-log(مجموع احتمالات الأصناف المسموحة). مع صنف واحد هي نفسها cross-entropy العادية."""
        return -keras.ops.log(keras.ops.clip(keras.ops.sum(t * p, axis=-1), 1e-7, 1.0))

    class Batches(keras.utils.PyDataset):
        def __init__(self, steps, bs=32, **kw):
            super().__init__(**kw)
            self.steps, self.bs, self.epoch = steps, bs, 0

        def on_epoch_end(self):
            self.epoch += 1

        def __len__(self):
            return self.steps

        def __getitem__(self, i):
            rng = np.random.default_rng([args.seed, self.epoch, i])
            n_comp = int(round(self.bs * args.composite))
            pick = rng.choice(len(y_tr), self.bs - n_comp, p=weights)
            xs = [F.augment(x_tr[j], rng) for j in pick]
            ys = list(t_tr[pick])
            for _ in range(n_comp):
                pool = cherry_classes if rng.random() < args.cherry_share else other_classes
                c = pool[rng.integers(len(pool))]
                xs.append(composite(cuts[c], bgs, rng))
                ys.append(one_hot[c])
            order = rng.permutation(len(ys))
            return np.stack(xs)[order], np.stack(ys)[order]

    keras.utils.set_random_seed(args.seed)
    model = keras.models.load_model(args.model)
    net = F.build(model, keras, "top", args.unfreeze)
    net.compile(optimizer=keras.optimizers.Adam(args.lr),
                loss=species_loss, metrics=["categorical_accuracy"])
    steps = int(np.ceil(len(y_pd) * 2 / 32))
    print(f"تدريب: PlantDoc {len(y_pd)} + PlantVillage {len(y_pv)} + صور مركّبة {args.composite:.0%} من كل batch"
          f"  |  validation: PlantDoc {len(y_va)}  lr={args.lr}")
    net.fit(Batches(steps, workers=8, use_multiprocessing=False), epochs=args.epochs,
            validation_data=(x_va, one_hot[y_va]), verbose=2,
            callbacks=[keras.callbacks.ModelCheckpoint(args.out, monitor="val_categorical_accuracy", save_best_only=True, mode="max"),
                       keras.callbacks.ReduceLROnPlateau(monitor="val_categorical_accuracy", factor=0.3, patience=2, mode="max"),
                       keras.callbacks.EarlyStopping(monitor="val_categorical_accuracy", patience=5, mode="max")])
    # منحفظه بدون إعدادات التدريب (حتى ينفتح بأي مكان بدون species_loss)
    keras.models.load_model(args.out, compile=False).save(args.out)
    print(f"✅ انحفظ أحسن موديل: {args.out}")
    evaluate([args.model, args.out], classes, sets)


if __name__ == "__main__":
    main()
