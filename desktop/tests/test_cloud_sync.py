"""
اختبارات المزامنة السحابية: جهازين (مجلدين بيانات) بنفس الحساب، على سيرفر Supabase المحلي:

    .sync_test/venv/bin/python tests/supabase_local.py --reset     # بنافذة تانية
    .venv/bin/python -m unittest tests.test_cloud_sync

بيتخطّى الاختبارات إذا السيرفر مش شغّال.
"""
import json
import os
import shutil
import sys
import tempfile
import time
import unittest
import uuid
from datetime import timedelta

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import requests  # noqa: E402

from plant_data import Plant, PlantDoctorDb, Reminder, Scan, now  # noqa: E402
from plant_data.cloud_sync import SyncService  # noqa: E402
from plant_data.entities import ts  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INFO = os.path.join(ROOT, ".sync_test", "local_supabase.json")
OFFLINE = os.path.join(ROOT, ".sync_test", "offline")


def server():
    try:
        with open(INFO) as f:
            info = json.load(f)
        requests.get(info["supabase_url"] + "/auth/v1/health", timeout=2)
        return info
    except (OSError, ValueError, requests.RequestException):
        return None


INFO_DATA = server()


def jpeg(tag):
    return b"\xff\xd8\xff\xe0" + tag.encode() + os.urandom(64) + b"\xff\xd9"


@unittest.skipUnless(INFO_DATA, "local Supabase server is not running (tests/supabase_local.py)")
class CloudSyncTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="pd_cloud_")
        self.email = f"user-{uuid.uuid4().hex[:10]}@test.local"
        self.password = "test-password-1"
        self.devices = []
        self.a = self.device("a", create=True)
        self.b = self.device("b")

    def tearDown(self):
        if os.path.exists(OFFLINE):
            os.remove(OFFLINE)
        for pd, svc in self.devices:
            pd.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def device(self, name, create=False, email=None):
        pd = PlantDoctorDb.open(os.path.join(self.tmp, name))
        svc = SyncService(pd, env={})
        svc.configure(INFO_DATA["supabase_url"], INFO_DATA["anon_key"])
        svc.client.sign_up(email or self.email, self.password) if create else \
            svc.client.sign_in(email or self.email, self.password)
        self.devices.append((pd, svc))
        return pd, svc

    def sync(self, *devices):
        for pd, svc in devices:
            report = svc.run_once()
            self.assertIsNotNone(report, f"sync failed: {svc.status()}")
        return report

    def add_scan(self, pd, plant, cls="Tomato___Late_blight", p=0.8, thermal=False):
        s = pd.scans.create(lambda sid, rel: Scan(scan_id=sid, plant_id=plant.plant_id, image_path=rel,
                                                  predictions=[(cls, p), ("Tomato___healthy", 1 - p)]), jpeg("scan"))
        if thermal:  # نفس اللي بيعمله الموبايل لما يحفظ الصورة الحرارية
            s.thermal_image_path = pd.images.save(jpeg("thermal"), f"{s.scan_id}_thermal.jpg")
            s.thermal_type = "estimated"
            pd.scans.update(s)
        return s

    # ------------------------------------------------------------ 1–3: بيانات وصور بين الجهازين
    def test_plant_scan_thermal_and_images_reach_the_other_device(self):
        (pa, sa), (pb, sb) = self.a, self.b
        plant = pa.plants.insert(Plant(name="بندورة البلكون", species="Tomato", location="Balcony", is_favorite=True,
                                       notes="water at 8"))
        scan = self.add_scan(pa, plant, thermal=True)
        prog = pa.progress.add_from_scan(scan)
        self.sync(self.a, self.b)
        got = pb.plants.get(plant.plant_id)
        self.assertEqual((got.name, got.location, got.is_favorite, got.notes),
                         ("بندورة البلكون", "Balcony", True, "water at 8"))
        s2 = pb.scans.get(scan.scan_id)
        self.assertEqual(s2.predictions, scan.predictions)
        self.assertEqual((s2.severity, s2.status, s2.thermal_type), (scan.severity, scan.status, "estimated"))
        for rel in (scan.image_path, scan.thermal_image_path):
            with open(pa.images.file(rel), "rb") as f1, open(pb.images.file(rel), "rb") as f2:
                self.assertEqual(f1.read(), f2.read(), rel)
        self.assertEqual(pb.progress.get(prog.progress_id).image_path, scan.image_path)
        self.assertEqual(pb.integrity_problems(), [])
        self.assertEqual(sa.status()["pending"], 0)
        self.assertEqual(sb.status()["state"], "synced")
        # الصورة المشتركة (الفحص + التقدّم) انرفعت مرة وحدة
        n = len(os.listdir(os.path.join(ROOT, ".sync_test", "storage", "plant-images", sa.client.user_id)))
        self.assertEqual(n, 2)

    def test_treatment_update_on_one_device_reaches_the_other(self):
        (pa, _), (pb, _) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        t = pa.treatments.start_from_scan(scan, "Treat blight", ["Remove leaves", "Spray"], "Scan again")
        self.sync(self.a, self.b)
        task = pb.treatments.tasks(t.treatment_id)[0]
        pb.treatments.set_task_done(task, True)
        pb.reminders.insert(Reminder(plant_id=plant.plant_id, title="Water", reminder_type="watering", scheduled_at=now()))
        self.sync(self.b, self.a)
        self.assertTrue(pa.treatments.tasks(t.treatment_id)[0].is_completed)
        self.assertEqual(pa.treatments.get(t.treatment_id).status, "in_progress")
        self.assertEqual(pa.scans.get(scan.scan_id).status, "treating")
        self.assertEqual(sorted(r.title for r in pa.reminders.for_plant(plant.plant_id)), ["Scan again", "Water"])

    # ------------------------------------------------------------ 6: بدون إنترنت
    def test_offline_changes_are_kept_and_sent_when_back_online(self):
        (pa, sa), (pb, _) = self.a, self.b
        open(OFFLINE, "w").close()
        plant = pa.plants.insert(Plant(name="Offline basil", species="Grape"))
        self.add_scan(pa, plant)
        self.assertIsNone(sa.run_once())
        st = sa.status()
        self.assertEqual(st["state"], "offline")
        self.assertGreaterEqual(st["pending"], 2)
        # التطبيق بيرجع يفتح وهو لسا بدون إنترنت: الطابور محفوظ
        pa.close()
        pa2 = PlantDoctorDb.open(pa.dir)
        sa2 = SyncService(pa2, env={})
        self.devices.append((pa2, sa2))
        self.assertGreaterEqual(sa2.status()["pending"], 2)
        os.remove(OFFLINE)
        self.sync((pa2, sa2), self.b)
        self.assertEqual(pb.plants.get(plant.plant_id).name, "Offline basil")
        self.assertEqual(sa2.status()["pending"], 0)

    # ------------------------------------------------------------ 7: تعديل بنفس الوقت
    def test_concurrent_edits_newest_wins_and_loser_is_kept(self):
        (pa, sa), (pb, sb) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Rose", species="Grape"))
        self.sync(self.a, self.b)
        pa_plant, pb_plant = pa.plants.get(plant.plant_id), pb.plants.get(plant.plant_id)
        pa_plant.notes = "from A"
        pa.plants.update(pa_plant)            # الأقدم
        pb_plant.notes = "from B"
        pb_plant.updated_at = pa_plant.updated_at + timedelta(seconds=5)
        pb.update_row("plants", pb_plant.to_row())  # الأحدث
        self.sync(self.b, self.a, self.b)
        self.assertEqual(pa.plants.get(plant.plant_id).notes, "from B")
        self.assertEqual(pb.plants.get(plant.plant_id).notes, "from B")
        kept = pa.select("SELECT kept, local_row FROM sync_conflicts")
        self.assertEqual(len(kept), 1)
        self.assertEqual(kept[0]["kept"], "remote")
        self.assertIn("from A", kept[0]["local_row"])  # تعديل A ما راح، محفوظ

        # A بيدفع أول بتعديل أحدث: السيرفر بيقبله، وB بياخده
        pa_plant = pa.plants.get(plant.plant_id)
        pa_plant.is_favorite = True
        pa_plant.updated_at = pa_plant.updated_at + timedelta(seconds=1)  # بعد تعديل B (اللي وقته بالمستقبل)
        pa.update_row("plants", pa_plant.to_row())
        self.sync(self.a, self.b)
        self.assertTrue(pb.plants.get(plant.plant_id).is_favorite)

    def test_no_duplicates_after_repeated_syncs(self):
        (pa, _), (pb, _) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Pepper", species="Pepper,_bell"))
        self.add_scan(pa, plant)
        for _ in range(3):
            self.sync(self.a, self.b)
        self.assertEqual(len(pb.plants.all()), 1)
        self.assertEqual(len(pb.scans.all()), 1)
        self.assertEqual(len(pa.plants.all()), 1)

    # ------------------------------------------------------------ 8–9: المسح و"تراجع"
    def test_undo_does_not_touch_the_cloud_and_purge_deletes_everywhere(self):
        (pa, sa), (pb, sb) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        self.sync(self.a, self.b)
        pa.scans.mark_deleted(scan.scan_id)       # المستخدم مسح، و"تراجع" لسا ظاهر
        self.sync(self.a, self.b)
        self.assertIsNotNone(pb.scans.get(scan.scan_id))  # ما انمسح من السحابة
        self.assertEqual(sa.status()["pending"], 0)
        pa.scans.restore(scan.scan_id)            # تراجع
        self.sync(self.a, self.b)
        self.assertIsNone(pb.scans.get(scan.scan_id).deleted_at)
        pa.scans.mark_deleted(scan.scan_id)
        pa.scans.purge(scan.scan_id)              # خلص الوقت
        self.sync(self.a, self.b)
        self.assertIsNone(pb.scans.get(scan.scan_id))
        self.assertFalse(os.path.exists(pb.images.file(scan.image_path)))
        self.assertIsNotNone(pb.plants.get(plant.plant_id))  # النبتة بتضل

    def test_new_scan_waiting_for_undo_is_never_uploaded(self):
        (pa, sa), (pb, _) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        pa.scans.mark_deleted(scan.scan_id)
        self.sync(self.a, self.b)
        self.assertIsNone(pb.scans.get(scan.scan_id))
        files = os.path.join(ROOT, ".sync_test", "storage", "plant-images", sa.client.user_id)
        self.assertFalse(os.path.isdir(files) and os.listdir(files))  # ولا صورة انرفعت
        pa.scans.purge(scan.scan_id)
        self.sync(self.a, self.b)
        self.assertEqual(sa.status()["pending"], 0)

    def test_deleted_records_do_not_come_back(self):
        (pa, _), (pb, _) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        self.sync(self.a, self.b)
        stale = pb.scans.get(scan.scan_id)        # B بيعدّل الفحص، وبعدها A بيمسحه: المسح هو الأحدث
        stale.diagnosis_notes = "edited on B"
        pb.scans.update(stale)
        time.sleep(0.01)
        pa.scans.mark_deleted(scan.scan_id)
        pa.scans.purge(scan.scan_id)
        self.sync(self.a, self.b, self.a)
        self.assertIsNone(pb.scans.get(scan.scan_id))
        self.assertIsNone(pa.scans.get(scan.scan_id))
        lost = pb.select("SELECT local_row FROM sync_conflicts WHERE record_id = ?", (scan.scan_id,))
        self.assertTrue(lost and "edited on B" in lost[0]["local_row"])

    def test_deleting_a_plant_removes_its_records_on_the_other_device(self):
        (pa, _), (pb, _) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        pa.treatments.start_from_scan(scan, "Treat", ["Spray"], "Scan again")
        self.sync(self.a, self.b)
        late = self.add_scan(pb, pb.plants.get(plant.plant_id))  # B زاد فحص قبل ما يعرف بالمسح
        pa.plants.delete(plant.plant_id)
        self.sync(self.a, self.b, self.a, self.b)
        for pd in (pa, pb):
            self.assertEqual(pd.plants.all(), [])
            self.assertEqual(pd.scans.all(), [])
            self.assertEqual(pd.treatments.all(), [])
            self.assertEqual(pd.reminders.all(), [])
            self.assertEqual(pd.integrity_problems(), [])
        self.assertIsNone(pa.scans.get(late.scan_id))

    # ------------------------------------------------------------ مسح قديم وتعديل أحدث (pd_accept_write)
    def conflict_rows(self, pd, rid):
        return pd.select("SELECT kept, local_row, remote_row FROM sync_conflicts WHERE record_id = ?", (rid,))

    def stale_delete(self, order):
        """A بيمسح فحص، وبعدها B بيعدّله. شو ما كان ترتيب الوصول للسيرفر، التعديل الأحدث لازم يبقى."""
        (pa, sa), (pb, sb) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan = self.add_scan(pa, plant)
        self.sync(self.a, self.b)
        pa.scans.mark_deleted(scan.scan_id)
        pa.scans.purge(scan.scan_id)
        self.assertFalse(os.path.exists(pa.images.file(scan.image_path)))
        time.sleep(0.01)
        edited = pb.scans.get(scan.scan_id)
        edited.diagnosis_notes = "edited on B"
        pb.scans.update(edited)
        self.sync(*order, *order)
        for pd, svc in (self.a, self.b):
            got = pd.scans.get(scan.scan_id)
            self.assertIsNotNone(got)
            self.assertEqual(got.diagnosis_notes, "edited on B")
            self.assertEqual(got.predictions, scan.predictions)
            self.assertTrue(os.path.exists(pd.images.file(scan.image_path)))
            self.assertEqual(pd.integrity_problems(), [])
            self.assertEqual(svc.status()["pending"], 0)
        self.assertTrue(self.conflict_rows(pa, scan.scan_id) or self.conflict_rows(pb, scan.scan_id))

    def test_stale_delete_arriving_last_keeps_the_newer_edit(self):
        self.stale_delete([self.b, self.a])

    def test_stale_delete_arriving_first_keeps_the_newer_edit(self):
        self.stale_delete([self.a, self.b])

    def test_newer_delete_wins_in_both_orders(self):
        (pa, _), (pb, _) = self.a, self.b
        for order in ([self.a, self.b], [self.b, self.a]):
            plant = pa.plants.insert(Plant(name="Old edit", species="Tomato"))
            self.sync(self.a, self.b)
            p = pb.plants.get(plant.plant_id)
            p.notes = "older edit"
            pb.plants.update(p)
            time.sleep(0.01)
            pa.plants.delete(plant.plant_id)
            self.sync(*order, *order)
            self.assertIsNone(pa.plants.get(plant.plant_id))
            self.assertIsNone(pb.plants.get(plant.plant_id))

    def test_server_refuses_a_stale_tombstone(self):
        """النسخ القديمة من التطبيق بتبعت المسح بدون ما تسأل: السيرفر لحاله لازم يرفضه."""
        (pa, sa), _ = self.a, self.b
        plant = pa.plants.insert(Plant(name="Edited", species="Tomato"))
        self.sync(self.a)
        edited = pa.plants.get(plant.plant_id).updated_at
        me = {"plant_id": f"eq.{plant.plant_id}"}

        def tombstone(at, **more):
            return sa.client.patch("plants", me, {"tombstoned_at": ts(at), **more})[0]
        old = edited - timedelta(minutes=5)
        row = tombstone(old, updated_at=ts(old))
        self.assertEqual((row["tombstoned_at"], row["version"]), (None, 1))
        self.assertIsNone(tombstone(old)["tombstoned_at"])                       # بدون updated_at كمان
        new = edited + timedelta(minutes=5)
        row = tombstone(new, updated_at=ts(new))
        self.assertIsNotNone(row["tombstoned_at"])                                # مسح أحدث: مقبول
        stored = sa.client.select("plants", me)[0]
        late = edited + timedelta(minutes=9)
        self.assertEqual(tombstone(late, updated_at=ts(late))["version"], stored["version"])  # مرة وحدة بس
        stale = {**stored, "tombstoned_at": None, "updated_at": ts(edited)}
        for k in ("user_id", "version", "server_updated_at"):
            stale.pop(k)
        self.assertIsNotNone(sa.client.upsert("plants", [stale], "plant_id")[0]["tombstoned_at"])  # نسخة قديمة ما بترجّعه
        stale["updated_at"] = ts(new)
        self.assertIsNotNone(sa.client.upsert("plants", [stale], "plant_id")[0]["tombstoned_at"])  # نفس اللحظة: المسح
        stale["updated_at"] = ts(new + timedelta(milliseconds=1))
        self.assertIsNone(sa.client.upsert("plants", [stale], "plant_id")[0]["tombstoned_at"])     # تعديل أحدث بيرجّعه

    def plant_comes_back(self, order):
        (pa, sa), (pb, sb) = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        scan, gone = self.add_scan(pa, plant, thermal=True), self.add_scan(pa, plant)
        t = pa.treatments.start_from_scan(scan, "Treat", ["Spray", "Prune"], "Scan again")
        self.sync(self.a, self.b)
        pa.scans.delete(gone.scan_id)             # هاد انمسح لحاله قبل: ما لازم يرجع
        time.sleep(0.01)
        pa.plants.delete(plant.plant_id)
        time.sleep(0.01)
        p = pb.plants.get(plant.plant_id)
        p.notes = "still alive"
        pb.plants.update(p)
        self.sync(*order, *order, *order)
        for pd, svc in (self.a, self.b):
            self.assertEqual(pd.plants.get(plant.plant_id).notes, "still alive")
            self.assertEqual([s.scan_id for s in pd.scans.all()], [scan.scan_id])
            self.assertEqual([x.title for x in pd.treatments.tasks(t.treatment_id)], ["Spray", "Prune", "Scan again"])
            self.assertEqual([r.title for r in pd.reminders.for_plant(plant.plant_id)], ["Scan again"])
            for rel in (scan.image_path, scan.thermal_image_path):
                self.assertTrue(os.path.exists(pd.images.file(rel)))
            self.assertEqual(pd.integrity_problems(), [])
            self.assertEqual(svc.status()["pending"], 0)

    def test_plant_edited_after_its_deletion_keeps_its_records_delete_first(self):
        self.plant_comes_back([self.a, self.b])

    def test_plant_edited_after_its_deletion_keeps_its_records_edit_first(self):
        self.plant_comes_back([self.b, self.a])

    def test_editing_only_a_scan_of_a_deleted_plant_settles_on_both_devices(self):
        (pa, sa), (pb, sb) = self.a, self.b
        for order in ([self.a, self.b], [self.b, self.a]):
            plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
            scan = self.add_scan(pa, plant)
            self.sync(self.a, self.b)
            pa.plants.delete(plant.plant_id)
            time.sleep(0.01)
            s = pb.scans.get(scan.scan_id)
            s.diagnosis_notes = "edited on B"
            pb.scans.update(s)
            self.sync(*order, *order, *order)
            for pd, svc in (self.a, self.b):
                self.assertIsNone(pd.plants.get(plant.plant_id))
                self.assertIsNone(pd.scans.get(scan.scan_id))
                self.assertEqual(svc.status()["pending"], 0)

    # ------------------------------------------------------------ 10: بعد إعادة التشغيل
    def test_restart_keeps_data_and_does_not_reupload(self):
        (pa, sa), _ = self.a, self.b
        plant = pa.plants.insert(Plant(name="Tomato", species="Tomato"))
        self.add_scan(pa, plant)
        self.sync(self.a)
        pa.close()
        pa2 = PlantDoctorDb.open(pa.dir)
        sa2 = SyncService(pa2, env={})
        self.devices.append((pa2, sa2))
        self.assertTrue(sa2.signed_in)
        report = sa2.run_once()
        self.assertEqual(report["pushed"], 0)
        self.assertEqual(len(pa2.scans.all()), 1)
        self.assertIsNotNone(sa2.status()["last_sync_at"])

    # ------------------------------------------------------------ الأمان
    def test_other_users_cannot_see_my_data(self):
        (pa, _), _ = self.a, self.b
        pa.plants.insert(Plant(name="Secret", species="Tomato"))
        self.sync(self.a)
        pc, sc = self.device("c", create=True, email=f"other-{uuid.uuid4().hex[:8]}@test.local")
        self.sync((pc, sc))
        self.assertEqual(pc.plants.all(), [])
        rows = sc.client.select("plants", {"select": "plant_id"})
        self.assertEqual(rows, [])

    def test_existing_local_data_uploads_on_first_sign_in(self):
        pd = PlantDoctorDb.open(os.path.join(self.tmp, "old"))
        plant = pd.plants.insert(Plant(name="From before sync", species="Apple"))
        svc = SyncService(pd, env={})
        svc.configure(INFO_DATA["supabase_url"], INFO_DATA["anon_key"])
        svc.client.sign_in(self.email, self.password)
        self.devices.append((pd, svc))
        self.sync((pd, svc), self.b)
        self.assertEqual(self.b[0].plants.get(plant.plant_id).name, "From before sync")

    def test_signed_out_and_bad_password(self):
        pd = PlantDoctorDb.open(os.path.join(self.tmp, "d"))
        svc = SyncService(pd, env={})
        self.devices.append((pd, svc))
        self.assertEqual(svc.status()["state"], "signed_out")
        svc.configure(INFO_DATA["supabase_url"], INFO_DATA["anon_key"])
        with self.assertRaises(Exception):
            svc.sign_in(self.email, "wrong password")
        self.assertFalse(svc.signed_in)
        with self.assertRaises(ValueError):
            svc.configure("http://example.com", "key")  # بدون https


if __name__ == "__main__":
    unittest.main()
