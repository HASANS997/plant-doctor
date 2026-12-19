// اختبار المزامنة السحابية بين الموبايل والكمبيوتر، على سيرفر Supabase (المحلي للاختبار أو الحقيقي).
// كود الموبايل (هون) وكود الكمبيوتر (plant-disease/tests/cloud_interop.py) بيتناوبوا على نفس الحساب،
// كل واحد بمجلد بياناته. الترتيب كله بـ plant-disease/tests/run_cloud_interop.sh.
// بيشتغل بس مع PD_CLOUD_DIR و PD_CLOUD_STEP.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/sync_service.dart';

import 'support/test_db.dart';

void main() {
  final dir = Platform.environment['PD_CLOUD_DIR'];
  final step = Platform.environment['PD_CLOUD_STEP'];

  Map<String, dynamic> state() => jsonDecode(File('$dir/state.json').readAsStringSync()) as Map<String, dynamic>;
  void save(Map<String, dynamic> s) => File('$dir/state.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(s));
  void log(String m) => File('$dir/log.txt').writeAsStringSync('phone $step: $m\n', mode: FileMode.append);

  Future<(PlantDoctorDb, SyncService)> device() async {
    final s = state();
    final pd = openTestDb('$dir/phone');
    final sync = SyncService(pd, config: {'supabase_url': s['url'] as String, 'anon_key': s['anon_key'] as String});
    return (pd, sync);
  }

  Future<SyncReportCheck> syncOk(SyncService sync) async {
    final r = await sync.runOnce();
    expect(r, isNotNull, reason: 'sync failed: ${sync.state} ${sync.error}');
    log('sync: $r -> ${sync.state}, pending ${sync.pending}');
    return SyncReportCheck(sync.pending);
  }

  String sha(PlantDoctorDb pd, String rel) => sha256.convert(pd.images.file(rel).readAsBytesSync()).toString();

  test('cloud interop step', () async {
    final s = state();
    final (pd, sync) = await device();
    addTearDown(() {
      sync.dispose();
      pd.close();
    });

    switch (step) {
      case 'phone_1': // 1, 3: نبتة وفحص (مع الحرارية) وخطة علاج على الموبايل
        expect(await sync.signIn(s['email'] as String, s['password'] as String, create: true), 'ok');
        final plant = addPlant(pd, 'Tomato', name: 'Phone basil');
        plant.location = 'Kitchen';
        plant.notes = 'from the phone';
        pd.plants.update(plant);
        final scan = addScan(pd, plant, 'Tomato___Late_blight', p: 0.82,
            more: [(classId: 'Tomato___healthy', p: 0.12), (classId: 'Potato___Late_blight', p: 0.06)]);
        final thermal = pd.scans.setThermal(scan, tinyJpeg);
        final t = pd.treatments.startFromScan(scan, name: 'Treat blight', steps: ['Remove leaves', 'Spray copper'], rescanTitle: 'Scan again');
        expect(sync.pending, greaterThan(0));
        expect((await syncOk(sync)).pending, 0);
        expect(sync.state, SyncState.synced);
        s.addAll({
          'p1': plant.id, 's1': scan.id, 't1': t.id,
          's1_image': scan.imagePath, 's1_image_sha': sha(pd, scan.imagePath),
          's1_thermal': thermal.thermalImagePath, 's1_thermal_sha': sha(pd, thermal.thermalImagePath!),
        });
        save(s);

      case 'phone_2': // 2, 4, 5, 10: بعد إعادة التشغيل: نبتة الكمبيوتر وتعديل العلاج والصور وصلوا
        expect(sync.signedIn, isTrue, reason: 'session survives a restart');
        await syncOk(sync);
        final p2 = pd.plants.get(s['p2'] as String)!;
        expect(p2.name, 'PC rose');
        final s2 = pd.scans.get(s['s2'] as String)!;
        expect(s2.predictions.first.classId, 'Grape___Black_rot');
        expect(sha(pd, s2.imagePath), s['s2_image_sha']);
        final tasks = pd.treatments.tasks(s['t1'] as String);
        expect(tasks.first.isCompleted, isTrue);
        expect(pd.treatments.get(s['t1'] as String)!.notes, 'checked on PC');
        expect(pd.treatments.get(s['t1'] as String)!.status, TreatmentStatus.inProgress);
        expect(pd.plants.get(s['p1'] as String), isNotNull, reason: 'phone data still there after restart');
        expect(pd.integrityProblems(), isEmpty);

      case 'phone_3': // 6: بدون إنترنت (الملف offline موجود)
        final p1 = pd.plants.get(s['p1'] as String)!;
        p1.name = 'Phone basil (offline edit)';
        pd.plants.update(p1);
        final r = pd.reminders.insert(Reminder(
            id: newId(), plantId: p1.id, title: 'Water', type: ReminderType.watering, scheduledAt: DateTime.now(),
            repeatRule: everyDaysRule(3)));
        expect(await sync.runOnce(), isNull);
        expect(sync.state, SyncState.offline);
        expect(sync.pending, greaterThanOrEqualTo(2));
        log('offline: ${sync.error}, pending ${sync.pending}');
        s['r1'] = r.id;
        save(s);

      case 'phone_4': // 6: رجع الإنترنت (والتطبيق انفتح من جديد)
        expect(sync.pending, greaterThanOrEqualTo(2), reason: 'queue survives a restart');
        expect((await syncOk(sync)).pending, 0);

      case 'phone_5': // 7: تعديل بنفس الوقت (بدون ما نسحب أول)، و9: "تراجع"
        final p2 = pd.plants.get(s['p2'] as String)!;
        p2.notes = 'phone note';
        pd.plants.update(p2); // أحدث من تعديل الكمبيوتر
        pd.scans.markDeleted(s['s1'] as String);
        await syncOk(sync);
        expect(pd.plants.get(s['p2'] as String)!.notes, 'phone note');
        final kept = pd.db.select("SELECT kept, remote_row FROM sync_conflicts WHERE record_id = ?", [s['p2']]);
        expect(kept, hasLength(1));
        expect(kept.first['kept'], 'local');
        expect(kept.first['remote_row'] as String, contains('pc note'), reason: 'the losing edit is kept');

      case 'phone_6': // 8: التطبيق تسكّر قبل ما يخلص وقت "تراجع"، فالمسح تأكّد لما انفتح (purgeExpired) وهلق بينرفع
        expect(pd.scans.get(s['s1'] as String), isNull);
        expect(pd.db.select("SELECT op FROM sync_queue WHERE record_id = ?", [s['s1']]).first['op'], 'delete');
        expect((await syncOk(sync)).pending, 0);
        // 9 كمان بنفس التشغيلة: فحص انمسح ورجع بـ "تراجع" قبل المزامنة بيضل بالسحابة
        final p1 = pd.plants.get(s['p1'] as String)!;
        final keep = addScan(pd, p1, 'Tomato___healthy', p: 0.9);
        await syncOk(sync);
        pd.scans.markDeleted(keep.id);
        await syncOk(sync);
        expect(pd.scans.restore(keep.id), isTrue);
        await syncOk(sync);
        expect(pd.scans.get(keep.id), isNotNull);
        s['s3'] = keep.id;
        save(s);

      case 'phone_7': // 10: إعادة تشغيل وكل شي متل الكمبيوتر
        await syncOk(sync);
        final pc = (s['pc_summary'] as Map).cast<String, dynamic>();
        Map<String, List<String>> mine() => {
              for (final t in pd.spec.syncTables)
                t: [for (final r in pd.db.select('SELECT ${pd.entity(t).key.single} k FROM $t ORDER BY 1')) r['k'] as String],
            };
        expect(mine(), {for (final e in pc.entries) e.key: (e.value as List).cast<String>()});
        expect(pd.plants.get(s['p1'] as String)!.name, 'Phone basil (offline edit)');
        expect(pd.plants.get(s['p2'] as String)!.notes, 'phone note');
        expect(pd.scans.get(s['s1'] as String), isNull);
        expect(pd.integrityProblems(), isEmpty);
        expect(sync.pending, 0);

      case 'phone_8': // 11، 12: نبتتين جداد، كل وحدة مع فحصها
        for (final n in ['8', '9']) {
          final p = addPlant(pd, 'Tomato', name: 'Plant $n');
          final scan = addScan(pd, p, 'Tomato___Late_blight', p: 0.8);
          pd.treatments.startFromScan(scan, name: 'Treat $n', steps: ['Spray'], rescanTitle: 'Scan again');
          s['p$n'] = p.id;
          s['s$n'] = scan.id;
        }
        expect((await syncOk(sync)).pending, 0);
        save(s);

      case 'phone_9': // الموبايل بيمسح p8 وبيعدّل p9 (اللي الكمبيوتر مسحها)، بدون مزامنة
        pd.plants.delete(s['p8'] as String);
        final p9 = pd.plants.get(s['p9'] as String)!;
        p9.notes = 'edited on phone after the deletion';
        pd.plants.update(p9);

      case 'phone_10': // 11: مسحنا أقدم من تعديل الكمبيوتر فما بينقبل؛ 12: تعديلنا أحدث من مسح الكمبيوتر فبيضل
        await syncOk(sync);
        expect((await syncOk(sync)).pending, 0);
        expect(pd.plants.get(s['p8'] as String)!.notes, 'edited on PC after the deletion');
        expect(pd.plants.get(s['p9'] as String)!.notes, 'edited on phone after the deletion');
        for (final k in ['s8', 's9']) {
          final scan = pd.scans.get(s[k] as String)!;
          expect(pd.images.file(scan.imagePath).existsSync(), isTrue);
        }
        expect(pd.integrityProblems(), isEmpty);

      case 'phone_11': // وكل شي متل الكمبيوتر
        await syncOk(sync);
        final pc2 = (s['pc_summary'] as Map).cast<String, dynamic>();
        for (final t in pd.spec.syncTables) {
          final mine = [for (final r in pd.db.select('SELECT ${pd.entity(t).key.single} k FROM $t ORDER BY 1')) r['k']];
          expect(mine, pc2[t], reason: t);
        }
        expect(sync.pending, 0);

      default:
        fail('unknown step $step');
    }
    log('ok');
  }, skip: dir == null || step == null ? 'set PD_CLOUD_DIR and PD_CLOUD_STEP (tests/run_cloud_interop.sh)' : null);
}

class SyncReportCheck {
  SyncReportCheck(this.pending);
  final int pending;
}
