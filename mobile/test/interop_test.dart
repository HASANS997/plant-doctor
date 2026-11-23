// اختبار مشترك مع تطبيق الكمبيوتر: نفس ملف الداتابيز بينكتب هون، بينقرا ويتعدّل ببايثون
// (plant-disease/tests/interop_check.py)، وبيرجع ينقرا هون. بيشتغل بس مع PD_INTEROP_DIR:
//
//   PD_INTEROP_DIR=<dir> PD_INTEROP_STEP=phone_write  flutter test test/interop_test.dart
//   python tests/interop_check.py <dir>
//   PD_INTEROP_DIR=<dir> PD_INTEROP_STEP=phone_verify flutter test test/interop_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/data/sync.dart';

import 'support/test_db.dart';

void main() {
  final dir = Platform.environment['PD_INTEROP_DIR'];
  final step = Platform.environment['PD_INTEROP_STEP'];
  final skip = dir == null ? 'set PD_INTEROP_DIR to run with the PC app' : null;

  test('phone writes every kind of record', () {
    final pd = openTestDb('$dir/phone');
    final plant = pd.plants.insert(Plant(
        id: newId(), name: 'بندورة البلكون', species: 'Tomato', location: 'Balcony', dateAdded: DateTime(2026, 9, 1, 8), isFavorite: true));
    final sick = addScan(pd, plant, 'Tomato___Late_blight', p: 0.82, at: DateTime(2026, 10, 1, 9, 30),
        more: [(classId: 'Tomato___healthy', p: 0.12), (classId: 'Potato___Late_blight', p: 0.06)]);
    pd.scans.setThermal(sick, tinyJpeg);
    final gone = addScan(pd, plant, 'Tomato___healthy', at: DateTime(2026, 10, 2));
    final t = pd.treatments.startFromScan(sick, name: 'علاج اللفحة', steps: ['Remove leaves', 'Spray copper'], rescanTitle: 'Scan again');
    final progress = pd.progress.addFromScan(sick, notes: 'first spots');
    final water = pd.reminders.insert(Reminder(
        id: newId(), plantId: plant.id, title: 'Water', type: ReminderType.watering, scheduledAt: DateTime(2026, 11, 1), repeatRule: everyDaysRule(3)));
    File('$dir/phone_ids.json').writeAsStringSync(jsonEncode({
      'plant': plant.id,
      'sick': sick.id,
      'gone': gone.id,
      'treatment': t.id,
      'progress': progress.id,
      'water': water.id,
    }));
    expect(pd.integrityProblems(), isEmpty);
    pd.close();
  }, skip: skip ?? (step == 'phone_write' ? null : 'step $step'));

  test('phone reads what the PC app changed and created', () {
    final ids = jsonDecode(File('$dir/phone_ids.json').readAsStringSync()) as Map<String, dynamic>;
    final pc = jsonDecode(File('$dir/pc_ids.json').readAsStringSync()) as Map<String, dynamic>;
    final pd = openTestDb('$dir/phone');
    expect(pd.integrityProblems(), isEmpty);

    // تعديلات الكمبيوتر على ملف الموبايل
    final plant = pd.plants.get(ids['plant'] as String)!;
    expect((plant.name, plant.notes, plant.isFavorite), ('Balcony tomato (PC)', 'edited on PC', true));
    expect(pd.scans.get(ids['gone'] as String), isNull);
    expect(pd.progress.get(ids['progress'] as String), isNull);
    final sick = pd.scans.get(ids['sick'] as String)!;
    expect(pd.images.file(sick.imagePath).existsSync(), isTrue, reason: 'image of a scan still in use stays');
    expect(sick.diagnosisNotes, 'checked on PC');
    final tasks = pd.treatments.tasks(ids['treatment'] as String);
    expect(tasks.first.isCompleted, isTrue);
    expect(tasks.first.completedAt, isNotNull);
    expect(pd.treatments.get(ids['treatment'] as String)!.status, TreatmentStatus.inProgress);
    final water = pd.reminders.get(ids['water'] as String)!;
    expect(water.lastTriggeredAt, isNotNull);
    expect(water.everyDays, 3);

    // فحص جديد كتبه الكمبيوتر بنفس الملف
    final added = pd.scans.get(pc['added_scan'] as String)!;
    expect(added.predictions.map((p) => p.classId), ['Tomato___Septoria_leaf_spot', 'Tomato___healthy']);
    expect((added.device, added.status, added.severity), ('CPU', ScanStatus.active, Severity.high));
    expect(pd.images.file(added.imagePath).existsSync(), isTrue);

    // ملف الكمبيوتر لحاله: منقراه ومندمجه
    final pcDb = openTestDb('$dir/pc');
    final pcPlant = pcDb.plants.get(pc['pc_plant'] as String)!;
    expect((pcPlant.name, pcPlant.species), ('Kitchen basil', 'Grape'));
    expect(pcDb.scans.forPlant(pcPlant.id).single.diseaseName, 'Grape___Black_rot');
    expect(pcDb.reminders.forPlant(pcPlant.id).single.type, ReminderType.fertilizing);
    final r = mergeFrom(pd, pcDb.dir);
    expect(r.skipped, 0);
    expect(r.inserted, greaterThanOrEqualTo(3));
    expect(pd.plants.get(pcPlant.id), isNotNull);
    expect(pd.images.file(pcDb.scans.forPlant(pcPlant.id).single.imagePath).existsSync(), isTrue);
    expect(pd.integrityProblems(), isEmpty);
    final st = pd.stats.dashboard();
    expect((st.totalPlants, st.totalScans), (2, 3));
    pcDb.close();
    pd.close();
  }, skip: skip ?? (step == 'phone_verify' ? null : 'step $step'));
}
