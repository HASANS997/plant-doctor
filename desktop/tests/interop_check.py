"""
الخطوة الوسطانية من الاختبار المشترك مع الموبايل (test/interop_test.dart):
بيقرا الداتابيز اللي كتبها كود الموبايل، بيتأكد من كل الحقول، بيعدّل ويمسح ويضيف عليها،
وبيعمل داتابيز تانية من الكمبيوتر لحالها. بعدين كود الموبايل بيتأكد إنو شاف كل هالشي.

    python tests/interop_check.py <dir>
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from plant_data import Plant, PlantDoctorDb, Reminder, Scan, every_days_rule, now  # noqa: E402

JPEG = b"\xff\xd8\xff\xe0pc-jpeg"


def check(cond, what):
    if not cond:
        raise SystemExit(f"FAIL: {what}")
    print(f"ok  {what}")


def main(d):
    with open(os.path.join(d, "phone_ids.json")) as f:
        ids = json.load(f)
    pd = PlantDoctorDb.open(os.path.join(d, "phone"))
    check(pd.integrity_problems() == [], "phone database passes integrity checks on the PC")

    # ---------------- قراية كل شي كتبه الموبايل
    plant = pd.plants.get(ids["plant"])
    check((plant.name, plant.species, plant.location, plant.is_favorite) == ("بندورة البلكون", "Tomato", "Balcony", True),
          "plant fields (Arabic name, location, favorite)")
    check(plant.date_added.strftime("%Y-%m-%d %H:%M") == "2026-09-01 08:00", "plant date_added keeps local time")
    sick = pd.scans.get(ids["sick"])
    check([c for c, _ in sick.predictions] == ["Tomato___Late_blight", "Tomato___healthy", "Potato___Late_blight"],
          "scan predictions in order")
    check(abs(sick.confidence - 0.82) < 1e-9 and sick.severity == "high" and sick.status == "treating",
          "scan confidence, severity, status")
    check(sick.thermal_type == "estimated" and os.path.exists(pd.images.file(sick.thermal_image_path)), "thermal image")
    check(os.path.exists(pd.images.file(sick.image_path)), "scan image file")
    t = pd.treatments.get(ids["treatment"])
    tasks = pd.treatments.tasks(t.treatment_id)
    check((t.treatment_name, t.status, t.scan_id) == ("علاج اللفحة", "pending", sick.scan_id), "treatment plan")
    check([x.title for x in tasks] == ["Remove leaves", "Spray copper", "Scan again"] and tasks[-1].due_date is not None,
          "treatment tasks")
    pr = pd.progress.get(ids["progress"])
    check(pr.scan_id == sick.scan_id and pr.image_path == sick.image_path and pr.notes == "first spots", "progress record")
    water = pd.reminders.get(ids["water"])
    check((water.reminder_type, water.every_days, water.plant_id) == ("watering", 3, plant.plant_id), "reminder")
    rescan = [r for r in pd.reminders.for_plant(plant.plant_id) if r.reminder_type == "re_scan"]
    check(len(rescan) == 1 and rescan[0].treatment_id == t.treatment_id, "re-scan reminder linked to the treatment")
    st = pd.stats.dashboard()
    check((st["total_plants"], st["total_scans"], st["active_treatments"]) == (1, 2, 1), "same statistics on the PC")

    # ---------------- تعديلات من الكمبيوتر
    plant.name, plant.notes = "Balcony tomato (PC)", "edited on PC"
    pd.plants.update(plant)
    sick.diagnosis_notes = "checked on PC"
    pd.scans.update(sick)
    pd.treatments.set_task_done(tasks[0], True)
    pd.reminders.mark_done(water)
    pd.progress.delete(pr.progress_id)  # الصورة بتضل لأنو الفحص لسا بيستعملها
    pd.scans.mark_deleted(ids["gone"])  # "تراجع" خلص وقته
    pd.scans.purge(ids["gone"])
    added = pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=plant.plant_id, image_path=rel, device="CPU",
                                                  predictions=[("Tomato___Septoria_leaf_spot", 0.75),
                                                               ("Tomato___healthy", 0.25)]), JPEG)
    check(pd.integrity_problems() == [], "phone database still clean after PC edits")
    pd.close()

    # ---------------- داتابيز من الكمبيوتر لحالها
    pc = PlantDoctorDb.open(os.path.join(d, "pc"))
    basil = pc.plants.insert(Plant(name="Kitchen basil", species="Grape"))
    pc.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=basil.plant_id, image_path=rel,
                                          predictions=[("Grape___Black_rot", 0.9)]), JPEG)
    pc.reminders.insert(Reminder(plant_id=basil.plant_id, title="Feed", reminder_type="fertilizing",
                                 scheduled_at=now(), repeat_rule=every_days_rule(14)))
    pc.close()
    with open(os.path.join(d, "pc_ids.json"), "w") as f:
        json.dump({"added_scan": added.scan_id, "pc_plant": basil.plant_id}, f)
    print("PC step done")


if __name__ == "__main__":
    main(sys.argv[1])
