"""
مقارنة صيغ TFLite لنفس الموديل اللي بالتطبيق: الشبكة بفرعين (38 احتمال + نتيجة فاحص الأوراق)، ومعها الشبكة
بفرع واحد (بدون الفاحص) حتى يبيّن كم بيكلّف الفاحص.

    python benchmark_tflite.py --build      # بيحوّل كل الصيغ لـ bench/
    python benchmark_tflite.py --accuracy   # دقة كل صيغة على كل صور PlantVillage test (8146) و PlantDoc test (225)
    python benchmark_tflite.py --time       # وقت التشغيل على المعالج (خيط وخيطين) — والجهاز فاضي
"""
import argparse
import json
import os
import random
import shutil
import time

import cv2
import numpy as np

import finetune_plantdoc as F
from convert_tflite import add_leaf_output, inference_model, load_rgb, test_split

OUT = "bench"
FORMATS = ("fp32", "fp16", "dynamic", "int8", "int8_split")


def app_resize(path, size=224):
    """نفس تصغير الصورة بالتطبيقين (INTER_AREA للصور الكبيرة)."""
    img = cv2.cvtColor(cv2.imread(path), cv2.COLOR_BGR2RGB)
    big = min(img.shape[:2]) >= 2 * size
    return cv2.resize(img, (size, size), interpolation=cv2.INTER_AREA if big else cv2.INTER_LINEAR).astype("float32")


def datasets():
    classes = json.load(open("class_names.json", encoding="utf-8"))
    idx = {c: i for i, c in enumerate(classes)}
    _, pv, pv_y = test_split("PlantVillage-Dataset/raw/color")
    return classes, {"plantvillage": (pv, pv_y, load_rgb),
                     "plantdoc": (*map(list, zip(*F.plantdoc_test("PlantDoc-Dataset", idx))), lambda p, s: app_resize(p, s))}


def representative():
    """300 صورة تدريب (ولا وحدة من الـ test) لمعايرة الـ INT8: نص مختبر ونص حقل."""
    idx = {c: i for i, c in enumerate(json.load(open("class_names.json", encoding="utf-8")))}
    pv, _ = F.plantvillage_split("PlantVillage-Dataset/raw/color")
    test = {F.md5(p) for p, _ in F.plantdoc_test("PlantDoc-Dataset", idx)}
    pd = [p for p, _ in F.plantdoc_files("PlantDoc-Dataset", "train", idx) if F.md5(p) not in test]
    rnd = random.Random(0)
    files = [p for p, _ in rnd.sample(pv, 150)] + rnd.sample(pd, 150)

    def gen():
        for p in files:
            yield [app_resize(p)[None]]
    return gen


def build(model_path):
    import tensorflow as tf
    from tensorflow import keras
    os.makedirs(OUT, exist_ok=True)
    det = json.load(open("leaf_detector.json", encoding="utf-8"))
    det["_path"] = "leaf_detector.json"
    single = inference_model(keras.models.load_model(model_path), keras)
    double, ok = add_leaf_output(single, keras, det)
    assert ok
    # نفس الشبكة بس بمخرجين منفصلين بدل ما ينلزقوا ببعض (بالـ INT8 كل مخرج بيصير إله مقياسه)
    joined = double.layers[-1]
    split = keras.Model(double.inputs, list(joined.input), name="two_outputs")
    gen = representative()
    for name, m in (("two", double), ("split", split), ("one", single)):
        d = os.path.join(OUT, "tmp")
        shutil.rmtree(d, ignore_errors=True)
        m.export(d, verbose=False)
        for fmt in FORMATS:
            if (fmt == "int8_split") != (name == "split"):
                continue
            c = tf.lite.TFLiteConverter.from_saved_model(d)
            if fmt != "fp32":
                c.optimizations = [tf.lite.Optimize.DEFAULT]
            if fmt == "fp16":
                c.target_spec.supported_types = [tf.float16]
            if fmt.startswith("int8"):
                c.representative_dataset = gen
                c.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
            data = c.convert()
            path = os.path.join(OUT, f"{'one' if name == 'one' else 'two'}_{fmt}.tflite")
            open(path, "wb").write(data)
            print(f"{path}  {len(data) / 1e6:.2f} MB", flush=True)
        shutil.rmtree(d, ignore_errors=True)
    double.save(os.path.join(OUT, "two.keras"))


def interpreter(path, threads):
    import tensorflow as tf
    it = tf.lite.Interpreter(model_path=path, num_threads=threads)
    it.allocate_tensors()
    return it


def run(it, x):
    """صورة → [38 احتمال (+ نتيجة الفاحص)]."""
    it.set_tensor(it.get_input_details()[0]["index"], x[None])
    it.invoke()
    outs = sorted((it.get_tensor(o["index"])[0] for o in it.get_output_details()), key=lambda a: -a.size)
    return np.concatenate(outs)


def accuracy():
    from tensorflow import keras
    classes, sets = datasets()
    plant = np.array([c.split("___")[0] for c in classes])
    thr = json.load(open("leaf_detector.json", encoding="utf-8"))["threshold"]
    ref = keras.models.load_model(os.path.join(OUT, "two.keras"), compile=False)
    res, raw = {}, {}
    files = sorted(f for f in os.listdir(OUT) if f.endswith(".tflite"))
    for ds, (paths, y, load) in sets.items():
        y = np.asarray(y)
        raw[f"{ds}_y"] = y
        its = {f: interpreter(os.path.join(OUT, f), 8) for f in files}
        outs = {f: [] for f in files}
        keras_out = []
        for i in range(0, len(paths), 64):
            xs = [load(p, 224) for p in paths[i:i + 64]]
            keras_out.append(ref.predict(np.stack(xs), verbose=0))
            for f, it in its.items():
                outs[f] += [run(it, x) for x in xs]
        k = np.concatenate(keras_out)
        for f, o in {"keras": k, **{f: np.stack(v) for f, v in outs.items()}}.items():
            raw[f"{ds}_{f}"] = o
            pred, kp = o[:, :38].argmax(1), k[:, :38].argmax(1)
            r = {"class": float((pred == y).mean()), "plant": float((plant[pred] == plant[y]).mean()),
                 "agree": float((pred == kp).mean()), "max_dp": float(np.abs(o[:, :38] - k[:, :38]).max())}
            if o.shape[1] == 39:
                r["leaf_agree"] = float(((o[:, 38] >= thr) == (k[:, 38] >= thr)).mean())
                r["leaf_yes"] = int((o[:, 38] >= thr).sum())
                r["leaf_err"] = float(np.abs(o[:, 38] - k[:, 38]).mean())
            res.setdefault(f, {})[ds] = r
            print(ds, f, {a: round(b, 4) for a, b in r.items()}, flush=True)
    np.savez_compressed(os.path.join(OUT, "predictions.npz"), **raw)
    json.dump(res, open(os.path.join(OUT, "accuracy.json"), "w"), indent=1)


def timing(n=300, rounds=3):
    _, sets = datasets()
    paths, _, load = sets["plantdoc"]
    xs = [load(p, 224) for p in random.Random(0).sample(paths, 50)]
    files = sorted(f for f in os.listdir(OUT) if f.endswith(".tflite"))
    t = {}
    for _ in range(rounds):                       # الصيغ بالتناوب، حتى ما تتأثر وحدة لحالها بحرارة الجهاز
        for f in files:
            for th in (1, 2):
                it = interpreter(os.path.join(OUT, f), th)
                for x in xs[:20]:
                    run(it, x)
                for i in range(n):
                    a = time.perf_counter()
                    run(it, xs[i % len(xs)])
                    t.setdefault(f"{f}:{th}", []).append((time.perf_counter() - a) * 1000)
    res = {k: {"median": float(np.median(v)), "p25": float(np.percentile(v, 25)), "p75": float(np.percentile(v, 75)),
               "n": len(v)} for k, v in t.items()}
    for k, v in res.items():
        print(k, {a: round(b, 2) for a, b in v.items()})
    json.dump(res, open(os.path.join(OUT, "timing.json"), "w"), indent=1)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="plant_disease_model.keras")
    for a in ("build", "accuracy", "time"):
        ap.add_argument(f"--{a}", action="store_true")
    args = ap.parse_args()
    if args.build:
        build(args.model)
    if args.accuracy:
        accuracy()
    if args.time:
        timing()
