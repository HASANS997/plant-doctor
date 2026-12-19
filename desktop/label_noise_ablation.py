"""
تأثير ضجيج التسميات بصور iNaturalist: الصور مسمّاة من الموقع بنوع النبتة بس، وحالتها الصحية مش معروفة.
  healthy  = الطريقة القديمة: كل الصور بتنحسب "سليمة" (تسمية غير مؤكدة)
  species  = الطريقة الجديدة: الهدف نوع النبتة بس، بدون ولا ادعاء عن صحتها (finetune_cherry.py --inat-label)
3 بذور لكل طريقة، وكل شي تاني نفسه (نفس الصور ونفس الترتيب).

    python label_noise_ablation.py --train    # بيكمّل من وين وقف
    python label_noise_ablation.py --eval     # بيحفظ bench/label_noise.json
"""
import argparse
import csv
import json
import os
import subprocess
import sys

import numpy as np

import finetune_plantdoc as F
from eval_significance import paired

BASE = "plant_disease_model_v2_plantdoc.keras"
INAT = {"iNaturalist-cherry": "Cherry_(including_sour)___healthy", "iNaturalist-others/malus": "Apple___healthy",
        "iNaturalist-others/prunus": "Peach___healthy", "iNaturalist-others/rubus": "Raspberry___healthy",
        "iNaturalist-others/vitis": "Grape___healthy", "iNaturalist-others/solanum": "Tomato___healthy",
        "iNaturalist-others/vaccinium": "Blueberry___healthy"}
MODES, SEEDS = ("healthy", "species"), (0, 1, 2)


def train():
    os.makedirs("runs", exist_ok=True)
    inat = [d if d == "iNaturalist-cherry" else f"{d}={c}" for d, c in INAT.items()]
    for s in SEEDS:
        for mode in MODES:
            out = f"runs/{mode}_s{s}"
            if os.path.exists(out + ".done"):
                continue
            with open(out + ".log", "w") as log:
                subprocess.run([sys.executable, "finetune_cherry.py", "--model", BASE, "--inat", *inat, "--inat-label", mode,
                                "--seed", str(s), "--out", out + ".keras"], check=True, stdout=log, stderr=log)
            open(out + ".done", "w").close()


def evaluate(extra):
    from tensorflow import keras
    classes = json.load(open("class_names.json", encoding="utf-8"))
    idx = {c: i for i, c in enumerate(classes)}
    plant = np.array([c.split("___")[0] for c in classes])
    healthy = np.array([c.endswith("___healthy") for c in classes])
    _, pv = F.plantvillage_split("PlantVillage-Dataset/raw/color")
    inat = []
    for d, c in INAT.items():
        inat += [(os.path.join(d, "images", r["file"]), idx[c])
                 for r in csv.DictReader(open(os.path.join(d, "selected.csv"), encoding="utf-8")) if r["split"] == "test"]
    sets = {"plantdoc": F.plantdoc_test("PlantDoc-Dataset", idx), "plantvillage": pv, "inat": inat}
    data = {k: F.load_all(v, 224) for k, v in sets.items()}
    res, ok = {}, {}
    runs = {f"{m}_s{s}": f"runs/{m}_s{s}.keras" for m in MODES for s in SEEDS}
    for name, path in {**runs, "base": BASE, **{os.path.basename(e): e for e in extra}}.items():
        model = keras.models.load_model(path, compile=False)
        r = {}
        for k, (x, y) in data.items():
            y = np.asarray(y)
            p = np.concatenate([np.asarray(model(x[i:i + 16].astype("float32"), training=False)) for i in range(0, len(x), 16)])
            top = p.argmax(1)
            ok[name, k, "plant"] = plant[top] == plant[y]
            r[k] = {"n": len(y), "plant": float(ok[name, k, "plant"].mean())}
            if k == "inat":       # الحالة الصحية مش معروفة: بس النوع، ونسبة "سليمة" للمعلومية مش كدقة
                r[k]["called_healthy"] = float(healthy[top].mean())
                r[k]["by_species"] = {s: float(ok[name, k, "plant"][plant[y] == s].mean()) for s in np.unique(plant[y])}
            else:
                ok[name, k, "class"] = top == y
                r[k]["class"] = float((top == y).mean())
                r[k]["healthy_recall"] = float(healthy[top][healthy[y]].mean())     # سليمة وانقال عنها سليمة
                r[k]["disease_recall"] = float((~healthy[top])[~healthy[y]].mean())  # مريضة وانقال عنها مريضة
                r[k]["n_healthy"] = int(healthy[y].sum())
        res[name] = r
        print(name, {k: {a: round(b, 3) for a, b in v.items() if a != "by_species"} for k, v in r.items()}, flush=True)
    for k, lvl in (("plantdoc", "class"), ("plantdoc", "plant"), ("plantvillage", "class"), ("inat", "plant")):
        # كل صورة × كل بذرة: مزدوج (نفس الصورة ونفس البذرة بالطريقتين)؛ وكمان كل بذرة لحالها
        for s in SEEDS:
            q = res[f"healthy->species|{k}|{lvl}|s{s}"] = paired(ok[f"healthy_s{s}", k, lvl], ok[f"species_s{s}", k, lvl])
            print(k, lvl, f"s{s}", {a: (round(b, 4) if isinstance(b, float) else b) for a, b in q.items()}, flush=True)
    os.makedirs("bench", exist_ok=True)
    json.dump(res, open("bench/label_noise.json", "w"), indent=1)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--train", action="store_true")
    ap.add_argument("--eval", action="store_true")
    ap.add_argument("--extra", nargs="*", default=["plant_disease_model.keras"])
    a = ap.parse_args()
    if a.train:
        train()
    if a.eval:
        evaluate(a.extra)
