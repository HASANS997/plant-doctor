"""
مميّزات بقع الورقة اللي بتفرّق تبقّع البندورة البكتيري عن السبتوريا (فطري):
السبتوريا بقعها مدوّرة، وسطها فاتح (بيج/رمادي) مع نقط سودا وحافة غامقة؛ البكتيري بقعه غامقة من جوّا.
    python lesion_features.py      # بيقيس قديش بيفرّقوا على صور PlantDoc و PlantVillage
"""
import cv2
import numpy as np


def lesion_stats(rgb):
    """(فرق الإضاءة وسط-حافة، نسبة البقع ذات الوسط الفاتح، عدد البقع) أو None إذا ما في بقع."""
    img = cv2.resize(rgb, (384, 384), interpolation=cv2.INTER_AREA)
    hsv = cv2.cvtColor(img, cv2.COLOR_RGB2HSV)
    h, s, v = hsv[..., 0].astype(int), hsv[..., 1].astype(int), hsv[..., 2].astype(int)
    green = ((h >= 28) & (h <= 90) & (s > 45)).astype(np.uint8)
    # الورقة = الأخضر مع الفراغات جوّاه (البقع)
    leaf = cv2.morphologyEx(green, cv2.MORPH_CLOSE, np.ones((25, 25), np.uint8))
    cnts, _ = cv2.findContours(leaf, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    leaf = np.zeros_like(green)
    cv2.drawContours(leaf, cnts, -1, 1, -1)
    leaf = cv2.erode(leaf, np.ones((7, 7), np.uint8))
    area = leaf.sum()
    if area < 2000:
        return None
    lesion = ((leaf == 1) & (green == 0)).astype(np.uint8)
    lesion = cv2.morphologyEx(lesion, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
    n, lab, st, _ = cv2.connectedComponentsWithStats(lesion, 8)
    diffs, light = [], 0
    for i in range(1, n):
        a = st[i, cv2.CC_STAT_AREA]
        if a < 30 or a > 0.03 * area:
            continue
        m = (lab == i).astype(np.uint8)
        core = cv2.erode(m, np.ones((5, 5), np.uint8))
        if core.sum() < 6:
            continue
        rim = m - core
        vc, vr = v[core == 1].mean(), v[rim == 1].mean()
        diffs.append(vc - vr)
        light += (vc - vr) > 8 and s[core == 1].mean() < 110
    if len(diffs) < 2:
        return None
    return float(np.median(diffs)), light / len(diffs), len(diffs)


if __name__ == "__main__":
    import json, os
    from sklearn.metrics import roc_auc_score
    import finetune_plantdoc as F
    classes = json.load(open("class_names.json"))
    idx = {c: i for i, c in enumerate(classes)}
    B, S = idx["Tomato___Bacterial_spot"], idx["Tomato___Septoria_leaf_spot"]
    pd = F.plantdoc_files("PlantDoc-Dataset", "train", idx) + F.plantdoc_test("PlantDoc-Dataset", idx)
    _, pv = F.plantvillage_split("PlantVillage-Dataset/raw/color")
    for name, items in (("PlantDoc (real)", pd), ("PlantVillage test (lab)", pv)):
        rows = []
        for p, y in items:
            if y not in (B, S):
                continue
            im = cv2.imread(p)
            r = lesion_stats(cv2.cvtColor(im, cv2.COLOR_BGR2RGB)) if im is not None else None
            rows.append((y == S, r))
        got = [(t, r) for t, r in rows if r]
        t = np.array([g[0] for g in got])
        print(f"\n{name}: bacterial={sum(not a for a,_ in rows)} septoria={sum(a for a,_ in rows)}  with spots found: {len(got)}")
        for k, nm in enumerate(("centre-rim brightness", "share light-centre spots")):
            x = np.array([g[1][k] for g in got])
            print(f"  {nm:26s} AUC={roc_auc_score(t, x):.2f}  bact median={np.median(x[~t]):.2f}  sept median={np.median(x[t]):.2f}")
