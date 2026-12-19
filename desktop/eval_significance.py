"""
هل الفرق بالدقة حقيقي ولا صدفة؟ نفس الصور بتنفحص بطريقتين (مثلاً بدون زوم / مع زوم)، فالمقارنة "مزدوجة":

  * McNemar (الصيغة الدقيقة، binomial): منعدّ بس الصور اللي وحدة من الطريقتين صحّت فيها والتانية غلطت.
  * فترة ثقة 95% لفرق الدقة: bootstrap مزدوج، 10000 مرة (نفس الصور بتنسحب للطريقتين).
  * فترة ثقة 95% لكل دقة لحالها: Wilson.

    python eval_significance.py --models plant_disease_model.keras      # بيحفظ النتائج بـ bench/significance.json
"""
import argparse
import json
import os
import random

import cv2
import numpy as np
from scipy.stats import binomtest

import app
import finetune_plantdoc as F


def wilson(k, n):
    ci = binomtest(int(k), int(n)).proportion_ci(method="wilson")
    return [float(ci.low), float(ci.high)]


def paired(a, b, seed=0):
    """a, b: صح/غلط لكل صورة. الفرق = b - a."""
    a, b = np.asarray(a, bool), np.asarray(b, bool)
    lost, won = int((a & ~b).sum()), int((~a & b).sum())
    p = float(binomtest(won, won + lost, 0.5).pvalue) if won + lost else 1.0
    d = b.astype(float) - a.astype(float)
    rng = np.random.default_rng(seed)
    boot = d[rng.integers(0, len(d), (10000, len(d)))].mean(1)
    return {"n": len(a), "a": float(a.mean()), "b": float(b.mean()), "a_ci": wilson(a.sum(), len(a)),
            "b_ci": wilson(b.sum(), len(b)), "diff": float(d.mean()), "won": won, "lost": lost, "p": p,
            "diff_ci": [float(x) for x in np.percentile(boot, [2.5, 97.5])]}


def old_combine(leaf):
    """قاعدة الزوم القديمة: أكتر 3 قطع بتشبه ورقة حسب الفاحص، بلا وزن للصورة كاملة."""
    def rule(feats, probs):
        return probs[np.argsort(-np.array([leaf.score(f) for f in feats]), kind="stable")[:3]].mean(0)
    return rule


def predictions(path, sets, classes):
    """لكل مجموعة: رقم الصنف المتوقع لكل صورة، بدون زوم ومع القاعدة القديمة والجديدة.
    التطبيق نفسه بيحلل كل صورة مع الزوم مفتوح دايماً (ZOOM_CONF = 2)، وبعدها منطبّق شرط كل قاعدة على حدة."""
    from tensorflow import keras
    model = keras.models.load_model(path, compile=False)
    det = app.LeafDetector("leaf_detector.json")
    predictor = app.make_branch_predictor(app.leaf_from_feature_model(det, model, keras)[1])
    idx = {c: i for i, c in enumerate(classes)}
    old = old_combine(det)
    feats = []

    def track(x):
        r = predictor(x)
        feats.append(r)
        return r
    tracked = app.make_analyzer(model, classes, 224, predictor=track, leaf=det)
    plain = app.make_analyzer(model, classes, 224, predictor=predictor, leaf=det)
    conf = app.ZOOM_CONF
    out = {}
    for name, items in sets.items():
        rows = {"y": [], "none": [], "new": [], "old": [], "zoomed": [], "zoomed_old": []}
        step = max(1, len(items) // 40)
        for k, (p, y) in enumerate(items):
            img = cv2.cvtColor(cv2.imread(p), cv2.COLOR_BGR2RGB)
            feats.clear()
            app.ZOOM_CONF = 2
            try:
                tracked(img, "en", show_anyway=True, auto_zoom=True)
            finally:
                app.ZOOM_CONF = conf
            (full, ff), (cp, cf) = feats
            top, leafy = float(full[0].max()), det.score(ff[0])
            whole = int(full[0].argmax())
            z_new, z_old = top < app.ZOOM_CONF or leafy < app.ZOOM_LEAF, top < 0.9 or leafy < 5
            rows["y"].append(y)
            rows["none"].append(whole)
            rows["new"].append(int(app.zoom_combine(full[0], cp)[0].argmax()) if z_new else whole)
            # القديمة كانت بتختار من الصورة الكاملة + القطع
            rows["old"].append(int(old(np.concatenate([ff[:1], cf]), np.concatenate([full[:1], cp])).argmax()) if z_old else whole)
            rows["zoomed"].append(z_new)
            rows["zoomed_old"].append(z_old)
            if k % step == 0:            # عيّنة: نفس جواب واجهة التطبيق بدون أي تعديل، والزوم مطفي ومفتوح
                for zoom, key in ((False, "none"), (True, "new")):
                    assert idx[plain(img, "en", show_anyway=True, auto_zoom=zoom)["top"][0][0]] == rows[key][-1], (p, key)
        out[name] = {k: np.array(v) for k, v in rows.items()}
        print(path, name, len(items), "zoomed", int(out[name]["zoomed"].sum()), "old", int(out[name]["zoomed_old"].sum()), flush=True)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", nargs="+", default=["plant_disease_model.keras"])
    ap.add_argument("--pv", type=int, default=1500)
    ap.add_argument("--out", default="bench/significance.json")
    args = ap.parse_args()
    from sklearn.model_selection import train_test_split
    classes = json.load(open("class_names.json", encoding="utf-8"))
    idx = {c: i for i, c in enumerate(classes)}
    plant = np.array([c.split("___")[0] for c in classes])
    test = F.plantdoc_test("PlantDoc-Dataset", idx)
    seen = {F.md5(p) for p, _ in test}
    train = [it for it in F.plantdoc_files("PlantDoc-Dataset", "train", idx) if F.md5(it[0]) not in seen]
    _, va = train_test_split(train, test_size=0.15, stratify=[y for _, y in train], random_state=0)
    _, pv = F.plantvillage_split("PlantVillage-Dataset/raw/color")
    sets = {"plantdoc_test": test, "plantdoc_val": va, "plantvillage": random.Random(0).sample(pv, args.pv)}
    os.makedirs("bench", exist_ok=True)
    res, raw = {}, {}
    for m in args.models:
        for name, r in predictions(m, sets, classes).items():
            raw.update({f"{m}|{name}|{k}": v for k, v in r.items()})
            ok = {k: (r[k] == r["y"], plant[r[k]] == plant[r["y"]]) for k in ("none", "old", "new")}
            for a, b in (("none", "new"), ("none", "old"), ("old", "new")):
                for lvl, i in (("class", 0), ("plant", 1)):
                    q = paired(ok[a][i], ok[b][i])
                    res[f"{m}|{name}|{a}->{b}|{lvl}"] = q
                    print(f"{name:14s} {a}->{b} {lvl:5s} {q['a']:.1%} -> {q['b']:.1%}  fark {q['diff']:+.1%} "
                          f"[{q['diff_ci'][0]:+.1%}, {q['diff_ci'][1]:+.1%}]  +{q['won']}/-{q['lost']}  p={q['p']:.3f}", flush=True)
            res[f"{m}|{name}|zoomed"] = int(r["zoomed"].sum())
            res[f"{m}|{name}|zoomed_old"] = int(r["zoomed_old"].sum())
    json.dump(res, open(args.out, "w"), indent=1)
    np.savez_compressed(args.out.replace(".json", ".npz"), **raw)


if __name__ == "__main__":
    main()
