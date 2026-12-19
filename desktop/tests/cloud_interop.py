"""
نص الكمبيوتر من اختبار المزامنة السحابية مع الموبايل (test/cloud_interop_test.dart بالموبايل).
كل خطوة بتفتح مجلد بيانات الكمبيوتر، بتزامن، بتتأكد من اللي عمله الموبايل، وبتعدّل. الترتيب بـ
tests/run_cloud_interop.sh.

    python tests/cloud_interop.py <dir> <step>
"""
import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from plant_data import Plant, PlantDoctorDb, Scan  # noqa: E402
from plant_data.cloud_sync import SyncService  # noqa: E402

JPEG = b"\xff\xd8\xff\xe0pc-rose" + bytes(range(256)) + b"\xff\xd9"


def main(d, step):
    path = os.path.join(d, "state.json")
    with open(path) as f:
        s = json.load(f)

    def save():
        with open(path, "w") as f:
            json.dump(s, f, indent=1)

    def log(msg):
        with open(os.path.join(d, "log.txt"), "a") as f:
            f.write(f"pc {step}: {msg}\n")

    def check(cond, what):
        if not cond:
            log(f"FAIL {what}")
            raise SystemExit(f"FAIL: {what}")
        log(f"ok   {what}")

    def sha(pd, rel):
        with open(pd.images.file(rel), "rb") as f:
            return hashlib.sha256(f.read()).hexdigest()

    pd = PlantDoctorDb.open(os.path.join(d, "pc"))
    svc = SyncService(pd, env={})
    if not svc.configured:
        svc.configure(s["url"], s["anon_key"])

    def sync():
        r = svc.run_once()
        check(r is not None, f"sync ({svc.status()['state']} {svc.status()['error'] or ''})")
        log(f"report {r}")
        return r

    try:
        if step == "pc_1":  # 1، 3، 5: اللي عمله الموبايل وصل؛ و2، 4: نبتة من الكمبيوتر وتعديل علاج
            svc.sign_in(s["email"], s["password"])
            sync()
            p1 = pd.plants.get(s["p1"])
            check(p1 is not None and (p1.name, p1.location, p1.notes) == ("Phone basil", "Kitchen", "from the phone"),
                  "plant added on Android appears on Windows")
            s1 = pd.scans.get(s["s1"])
            check(s1 is not None and s1.disease_name == "Tomato___Late_blight" and abs(s1.confidence - 0.82) < 1e-9
                  and [c for c, _ in s1.predictions] == ["Tomato___Late_blight", "Tomato___healthy", "Potato___Late_blight"]
                  and s1.severity == "high" and s1.status == "treating", "scan diagnosis from Android appears on Windows")
            check(s1.thermal_type == "estimated" and sha(pd, s1.thermal_image_path) == s["s1_thermal_sha"],
                  "thermal image and metadata from Android")
            check(sha(pd, s1.image_path) == s["s1_image_sha"], "scan image from Android is identical")
            tasks = pd.treatments.tasks(s["t1"])
            check([t.title for t in tasks] == ["Remove leaves", "Spray copper", "Scan again"], "treatment plan from Android")

            p2 = pd.plants.insert(Plant(name="PC rose", species="Grape", location="Garden"))
            s2 = pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=p2.plant_id, image_path=rel, device="CPU",
                                                       predictions=[("Grape___Black_rot", 0.9), ("Grape___healthy", 0.1)]),
                                 JPEG)
            pd.treatments.set_task_done(tasks[0], True)
            t1 = pd.treatments.get(s["t1"])
            t1.notes = "checked on PC"
            pd.treatments.update(t1)
            sync()
            check(svc.status()["pending"] == 0, "PC changes uploaded")
            s.update(p2=p2.plant_id, s2=s2.scan_id, s2_image_sha=sha(pd, s2.image_path))
            save()

        elif step == "pc_2":  # 6: تعديلات الموبايل بدون إنترنت وصلت بعد ما رجع
            sync()
            check(pd.plants.get(s["p1"]).name == "Phone basil (offline edit)", "offline edit from Android arrived")
            r1 = pd.reminders.get(s["r1"])
            check(r1 is not None and r1.every_days == 3 and r1.reminder_type == "watering", "offline reminder arrived")
            p2 = pd.plants.get(s["p2"])
            p2.notes = "pc note"  # 7: الكمبيوتر بيعدّل أول (أقدم)
            pd.plants.update(p2)
            sync()

        elif step == "pc_3":  # 7: الأحدث ربح؛ 9: الفحص اللي مستني "تراجع" بالموبايل لسا هون
            sync()
            check(pd.plants.get(s["p2"]).notes == "phone note", "newest edit wins on both devices")
            check(pd.scans.get(s["s1"]) is not None, "scan waiting for Undo on Android is not deleted from the cloud")

        elif step == "pc_4":  # 8: المسح وصل؛ 10: بعد إعادة التشغيل
            sync()
            check(pd.scans.get(s["s1"]) is None, "scan deleted on Android is deleted on Windows")
            check(pd.plants.get(s["p1"]) is not None, "deleting a scan keeps its plant")
            check(pd.scans.get(s["s3"]) is not None, "scan deleted then restored with Undo on Android is still there")
            check(not os.path.exists(pd.images.file(s["s1_image"])), "deleted scan's image removed on Windows")
            check(pd.treatments.get(s["t1"]) is not None and pd.treatments.get(s["t1"]).scan_id is None,
                  "treatment stays, unlinked from the deleted scan")
            pd.close()
            pd = PlantDoctorDb.open(os.path.join(d, "pc"))
            svc = SyncService(pd, env={})
            check(svc.signed_in, "PC session survives a restart")
            r = sync()
            check(r["pushed"] == 0 and svc.status()["pending"] == 0, "nothing re-uploaded after restart")
            check(pd.integrity_problems() == [], "PC database clean")
            s["pc_summary"] = {t: [r[pd.key(t)] for r in pd.select(f"SELECT {pd.key(t)} FROM {t} ORDER BY 1")]
                               for t in pd.spec.sync_tables}
            save()

        elif step == "pc_5":  # 12: الكمبيوتر بيمسح نبتة، والمسح بيوصل للسحابة أول
            sync()
            check(pd.plants.get(s["p8"]) is not None and pd.plants.get(s["p9"]) is not None, "new plants arrived")
            pd.plants.delete(s["p9"])
            sync()

        elif step == "pc_6":  # 11: الموبايل مسح p8 وما زامن لسا؛ الكمبيوتر بيعدّلها بعده وتعديله بيوصل أول
            p8 = pd.plants.get(s["p8"])
            p8.notes = "edited on PC after the deletion"
            pd.plants.update(p8)
            sync()

        elif step == "pc_7":
            sync()
            check(pd.plants.get(s["p8"]).notes == "edited on PC after the deletion", "stale delete from Android is refused")
            check(pd.plants.get(s["p9"]) is not None and pd.plants.get(s["p9"]).notes == "edited on phone after the deletion",
                  "edit made on Android after the PC deletion brings the plant back")
            for k in ("s8", "s9"):
                scan = pd.scans.get(s[k])
                check(scan is not None and os.path.exists(pd.images.file(scan.image_path)), f"{k} and its image are still there")
            check(svc.status()["pending"] == 0 and pd.integrity_problems() == [], "PC database clean")
            s["pc_summary"] = {t: [r[pd.key(t)] for r in pd.select(f"SELECT {pd.key(t)} FROM {t} ORDER BY 1")]
                               for t in pd.spec.sync_tables}
            save()
        else:
            raise SystemExit(f"unknown step {step}")
        log("ok")
    finally:
        pd.close()


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
