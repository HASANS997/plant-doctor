"""
حديقة عرض نظيفة (بيانات مثال بالتركي) لصور الشاشة بالتقرير: نفس الداتابيز بتنفتح على الكمبيوتر وعلى الموبايل.
التشخيصات مش مكتوبة باليد: كل صورة بتمرق على نفس تحليل التطبيق (make_analyzer) وبتنحفظ متل ما طلعت.
الصور من قسم الاختبار بـ PlantDoc. المواعيد بتتحاكى بـ set_clock.

    python demo_garden.py --pick out/            # شبكة صور مرشّحة مع نتيجة كل وحدة
    python demo_garden.py --out demo_store       # بيبني الحديقة
    python app.py --lang tr --data demo_store --history /nonexistent --port 7861
"""
import argparse
import json
import os
import shutil
from datetime import datetime, timedelta

import cv2
import numpy as np

import app
import garden_ui
import ui_style
from plant_data import PlantDoctorDb
from plant_data.entities import FarmProfile, Plant, Reminder, date_only, every_days_rule, now, set_clock

TEST = "PlantDoc-Dataset/test"
DIRS = {"scab": "Apple Scab Leaf", "apple": "Apple leaf", "rust": "Apple rust leaf", "grape": "grape leaf",
        "black_rot": "grape leaf black rot", "tomato": "Tomato leaf", "early": "Tomato Early blight leaf",
        "late": "Tomato leaf late blight", "septoria": "Tomato Septoria leaf spot", "corn": "Corn rust leaf",
        "potato": "Potato leaf early blight", "cherry": "Cherry leaf", "peach": "Peach leaf",
        "strawberry": "Strawberry leaf"}
LG = "tr"


def analyzer():
    from tensorflow import keras
    model = keras.models.load_model("plant_disease_model.keras")
    names = json.load(open("class_names.json", encoding="utf-8"))
    info = app.load_disease_info("disease_info.json")
    det = app.LeafDetector("leaf_detector.json")
    predictor = app.make_branch_predictor(app.leaf_from_feature_model(det, model, keras)[1])
    return app.make_analyzer(model, names, model.input_shape[1], info=info, device="CPU", predictor=predictor, leaf=det), info


def read(path):
    im = cv2.imdecode(np.fromfile(path, np.uint8), cv2.IMREAD_COLOR)
    return None if im is None else cv2.cvtColor(im, cv2.COLOR_BGR2RGB)


def pick(analyze, out):
    os.makedirs(out, exist_ok=True)
    for key, d in DIRS.items():
        cells = []
        for f in sorted(os.listdir(os.path.join(TEST, d))):
            im = read(os.path.join(TEST, d, f))
            if im is None:
                continue
            r = analyze(im, "en", auto_zoom=False)
            th = cv2.cvtColor(app.square_thumbnail(im), cv2.COLOR_RGB2BGR)
            th = cv2.copyMakeBorder(cv2.resize(th, (220, 220)), 0, 50, 2, 2, cv2.BORDER_CONSTANT, value=(255, 255, 255))
            txt = "NOT LEAF" if r["not_leaf"] else f"{r['top'][0][0].split('___')[1][:20]} {r['top'][0][1]:.2f}"
            cv2.putText(th, f[:26], (4, 238), 0, 0.42, (0, 0, 0), 1)
            cv2.putText(th, txt, (4, 260), 0, 0.45, (0, 0, 200), 1)
            cells.append(th)
        cells = cells[:18] + [np.full_like(cells[0], 255)] * (-len(cells[:18]) % 6)
        cv2.imwrite(f"{out}/{key}.jpg", np.vstack([np.hstack(cells[i:i + 6]) for i in range(0, len(cells), 6)]))


def build(analyze, info, out, plan):
    """plan: ملف JSON فيه photos: {"scab": ["file.jpg", ...]} (من --pick)."""
    if os.path.exists(out):
        shutil.rmtree(out)
    pd = PlantDoctorDb.open(out)
    texts = ui_style.PhoneTexts("phone_texts.json")
    photos = {k: list(v) for k, v in json.load(open(plan, encoding="utf-8")).items()}
    today = datetime.now().astimezone().replace(hour=9, minute=40, second=0, microsecond=0)
    at = lambda days, h=9, m=40: set_clock(lambda: (today - timedelta(days=days)).replace(hour=h, minute=m))

    at(45)
    pd.farm.save(FarmProfile(farmer_name="Örnek Çiftçi", farm_name="Örnek Bahçe"))
    spots = {}
    for species, name, block, row, n, variety in [
            ("Apple", "Elma", "A", 1, 5, "Golden"), ("Apple", "Elma", "A", 2, 5, "Starking"),
            ("Grape", "Üzüm", "B", 1, 4, "Sultani"), ("Tomato", "Domates", "C", 1, 4, None)]:
        for i in range(1, n + 1):
            p = pd.plants.insert(Plant(name=name, species=species, block=block, row_no=row, position_no=i, variety=variety))
            spots[f"{block}{row}{i}"] = p

    def scan(spot, key, days, h, confirm=False, progress=True, notes=None):
        at(days, h, 10 + len(spot) * 3)
        start = photos[key].pop(0)           # أول اسم الملف بيكفي
        path = next(os.path.join(TEST, DIRS[key], f) for f in sorted(os.listdir(os.path.join(TEST, DIRS[key]))) if f.startswith(start))
        im = read(path)
        r = analyze(im, LG, auto_zoom=False)      # متل إعداد التطبيق الافتراضي
        assert not r["not_leaf"], path
        p = pd.plants.get(spots[spot].plant_id)
        jpeg = app.jpeg_bytes(app.square_thumbnail(im))
        s = pd.scans.create(lambda sid, rel: app.scan_from_result(r, p.plant_id, rel, "CPU", info, sid), jpeg)
        if progress:
            pd.progress.add_from_scan(s, notes)
        if confirm:
            pd.plants.set_confirmed(pd.plants.get(p.plant_id), s.disease_name)
        print(f"{spot} {key:10} -{days:2}d  {s.disease_name} {s.confidence:.1%}")
        return s

    def remind(spot, kind, every, first_in, days_ago):
        at(days_ago)
        pd.reminders.insert(Reminder(plant_id=spots[spot].plant_id, title=texts(LG, garden_ui.REMINDER_KEY[kind]),
                                     reminder_type=kind, repeat_rule=every_days_rule(every),
                                     scheduled_at=date_only(now()) + timedelta(days=first_in)))

    scan("A11", "apple", 40, 10, True)
    scan("A12", "apple", 40, 10, True)
    scan("B11", "grape", 36, 9, True)
    scan("B12", "grape", 36, 9)
    scan("C11", "tomato", 33, 8, True)
    scan("C12", "tomato", 33, 8)
    sick = scan("A13", "scab", 24, 10, True, notes="Yeni lekeler görüldü")
    dt = lambda s: app.disease_type(info, s.disease_name)
    garden_ui.start_treatment(pd, texts, LG, sick, app.class_label, dt(sick))
    scan("B13", "black_rot", 19, 11, True)
    scan("C13", "septoria", 15, 9)
    at(17)
    tasks = pd.treatments.tasks(pd.treatments.for_plant(spots["A13"].plant_id)[0].treatment_id)
    for t in tasks[:2]:
        pd.treatments.set_task_done(t, True)
    scan("A22", "rust", 9, 10)
    last = scan("A13", "scab", 8, 10, progress=False)
    for days, key, score, note in ((16, "before", 35, "Lekeli yapraklar toplandı"), (5, "after", 60, "Yeni leke az")):
        at(days, 10, 25)            # صور تقدّم مع علامة صحة بيعطيها المستخدم بإيده
        src = pd.images.file((sick if key == "before" else last).image_path)
        pd.progress.add_photo(spots["A13"].plant_id, open(src, "rb").read(), health_score=score, notes=note)
    early = scan("C14", "early", 4, 9, True)
    garden_ui.start_treatment(pd, texts, LG, early, app.class_label, dt(early))
    scan("B14", "black_rot", 1, 11)
    remind("A13", "watering", 3, 3, 3)
    remind("A13", "treatment", 7, 7, 5)
    remind("B13", "re_scan", 7, 7, 8)
    remind("C14", "watering", 2, 2, 1)
    at(0)
    p = pd.plants.get(spots["A13"].plant_id)
    p.is_favorite, p.location, p.notes = True, "Kuzey sırası", "Damla sulama hattına yakın."
    pd.plants.update(p)
    set_clock(None)
    print(pd.stats.dashboard()["total_scans"], "scans;", pd.integrity_problems() or "no problems")
    pd.close()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--pick")
    ap.add_argument("--out")
    ap.add_argument("--photos", default="demo_photos.json")
    a = ap.parse_args()
    analyze, info = analyzer()
    if a.pick:
        pick(analyze, a.pick)
    if a.out:
        build(analyze, info, a.out, a.photos)
