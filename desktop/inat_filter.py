"""
بيفرز صور iNaturalist: بيخلّي بس الصور اللي فيها ورق واضح (حسب فاحص "ورقة ولا لأ" تبع التطبيق)،
وبيقسمها train / test حسب الملاحظة (صور نفس الملاحظة ما بتنقسم بين الاتنين).

    python inat_filter.py --dir iNaturalist-cherry
بيكتب iNaturalist-cherry/selected.csv  (file, split, leaf_score, pred_plant)
"""
import argparse
import collections
import csv
import json
import os
import random

import cv2
import numpy as np


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default="iNaturalist-cherry")
    ap.add_argument("--test", type=float, default=0.25)
    ap.add_argument("--min-side", type=int, default=300)
    ap.add_argument("--max-white", type=float, default=0.05, help="أكتر من هيك أبيض = صورة زهر، منشيلها")
    ap.add_argument("--min-green", type=float, default=0.25, help="أقل من هيك أخضر = مش صورة ورق، منشيلها")
    args = ap.parse_args()
    import app
    from tensorflow import keras

    classes = json.load(open("class_names.json", encoding="utf-8"))
    model = keras.models.load_model("plant_disease_model.keras")
    det = app.LeafDetector("leaf_detector.json")
    predictor = app.make_branch_predictor(app.leaf_from_feature_model(det, model, keras)[1])
    analyze = app.make_analyzer(model, classes, model.input_shape[1], predictor=predictor, leaf=det)

    rows = list(csv.DictReader(open(os.path.join(args.dir, "credits.csv"), encoding="utf-8")))
    out, stats = [], {"small": 0, "colors": 0, "not_leaf": 0, "kept": 0, "broken": 0}
    for r in rows:
        img = cv2.imread(os.path.join(args.dir, "images", r["file"]))
        if img is None:
            stats["broken"] += 1
            continue
        if min(img.shape[:2]) < args.min_side:
            stats["small"] += 1
            continue
        hsv = cv2.cvtColor(cv2.resize(img, (256, 256)), cv2.COLOR_BGR2HSV).astype(int)
        h, s_, v = hsv[..., 0], hsv[..., 1], hsv[..., 2]
        white = np.mean((v > 190) & (s_ < 45))
        green = np.mean((h >= 25) & (h <= 90) & (s_ > 50) & (v > 40))
        if white >= args.max_white or green <= args.min_green:
            stats["colors"] += 1
            continue
        res = analyze(cv2.cvtColor(img, cv2.COLOR_BGR2RGB), "en", show_anyway=True, auto_zoom=True)
        if res["not_leaf"]:
            stats["not_leaf"] += 1
            continue
        stats["kept"] += 1
        out.append({"file": r["file"], "observation": r["observation"], "pred": res["top"][0][0]})
    # تقسيم حسب الملاحظة
    obs = sorted({o["observation"] for o in out})
    random.Random(0).shuffle(obs)
    test_obs = set(obs[:int(len(obs) * args.test)])
    for o in out:
        o["split"] = "test" if o["observation"] in test_obs else "train"
    with open(os.path.join(args.dir, "selected.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["file", "observation", "split", "pred"])
        w.writeheader()
        w.writerows(out)
    preds = collections.Counter(o["pred"].split("___")[0] for o in out).most_common(3)
    print(f"{args.dir}: {stats}  |  train {sum(o['split'] == 'train' for o in out)}  test {sum(o['split'] == 'test' for o in out)}"
          f"  |  الموديل الحالي: {preds}")


if __name__ == "__main__":
    main()
