"""
مقارنة الواجهة كاملة (فحص الورقة + الزوم التلقائي، متل ما بتشتغل بـ app.py) على صور PlantDoc/test الحقيقية.

    python eval_app_pipeline.py                                   # الموديل الحالي
    python eval_app_pipeline.py --model plant_disease_model_v1.keras --leaf-direct   # الموديل القديم
"""
import argparse
import json

import cv2
import numpy as np

import app
from finetune_plantdoc import plantdoc_test


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="plant_disease_model.keras")
    ap.add_argument("--leaf-direct", action="store_true", help="الفاحص على خصائص نفس الموديل (الموديل القديم)")
    ap.add_argument("--no-zoom", action="store_true")
    args = ap.parse_args()
    from tensorflow import keras

    classes = json.load(open("class_names.json", encoding="utf-8"))
    idx = {c: i for i, c in enumerate(classes)}
    model = keras.models.load_model(args.model)
    det = app.LeafDetector("leaf_detector.json")
    if args.leaf_direct:
        predictor = app.make_predictor(model, keras)
    else:
        predictor = app.make_branch_predictor(app.leaf_from_feature_model(det, model, keras)[1])
    analyze = app.make_analyzer(model, classes, model.input_shape[1], predictor=predictor, leaf=det)

    items = plantdoc_test("PlantDoc-Dataset", idx)
    cls = plant = not_leaf = 0
    for path, y in items:
        img = cv2.cvtColor(cv2.imread(path), cv2.COLOR_BGR2RGB)
        r = analyze(img, "en", show_anyway=True, auto_zoom=not args.no_zoom)
        not_leaf += r["not_leaf"]
        best = r["top"][0][0]
        cls += best == classes[y]
        plant += best.split("___")[0] == classes[y].split("___")[0]
    n = len(items)
    print(f"{args.model}: الصنف {cls / n:.1%}  النبتة {plant / n:.1%}  "
          f"(قال 'مش ورقة' لـ {not_leaf} من {n} صورة أوراق)")


if __name__ == "__main__":
    main()
