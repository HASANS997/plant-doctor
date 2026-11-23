// أجزاء صفحة النبتة: خط التقدّم، بطاقة خطة العلاج (المهام بتنحفظ)، ومقارنة صورتين.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/plant_page.dart';
import 'package:plant_doctor/theme.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;
  late Plant plant;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_screens');
    pd = openTestDb(dir.path);
    plant = addPlant(pd, 'Tomato');
  });
  tearDown(() {
    pd.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // ويندوز: صورة لسا مفتوحة
    }
  });

  test('timeline mixes progress and scans by date, without repeating a scan', () {
    final s1 = addScan(pd, plant, 'Tomato___Late_blight', at: DateTime(2026, 10, 1));
    addScan(pd, plant, 'Tomato___healthy', p: 0.7, at: DateTime(2026, 10, 9));
    addScan(pd, plant, 'Tomato___healthy', at: DateTime(2026, 10, 10), leaf: false); // مش أكيد: برّا
    pd.progress.addFromScan(s1);
    final photo = pd.progress.addPhoto(plant.id, tinyJpeg, healthScore: 50);
    pd.progress.update(photo..recordDate = DateTime(2026, 10, 5));
    final tl = plantTimeline(pd, plant.id);
    expect(tl.map((e) => e.date.day), [1, 5, 9]);
    expect(tl.first.progressId, isNotNull);
    expect(tl.map((e) => e.health?.round()), [0, 50, 70]);
  });

  testWidgets('ticking a task saves it and moves the plan forward', (tester) async {
    final s = addScan(pd, plant, 'Tomato___Late_blight');
    final t = pd.treatments.startFromScan(s, name: 'Treat blight', steps: ['Remove leaves'], rescanTitle: 'Scan again');
    var changed = 0;
    Widget card() => MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TreatmentPlanCard(data: pd, treatment: pd.treatments.get(t.id)!, lang: 'en', onChanged: () => changed++),
            ),
          ),
        );
    await tester.pumpWidget(card());
    expect(find.text('Not started'), findsOneWidget);
    expect(find.text('Scan again'), findsOneWidget);
    await tester.tap(find.text('Remove leaves'));
    await tester.pump();
    expect(changed, 1);
    expect(pd.treatments.get(t.id)!.status, TreatmentStatus.inProgress);
    await tester.pumpWidget(card());
    expect(find.text('In progress'), findsOneWidget);
    expect(find.textContaining('1 of 2 done'), findsOneWidget);
  });

  testWidgets('compare shows the oldest and newest record with the change', (tester) async {
    tester.view.physicalSize = const Size(420, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addScan(pd, plant, 'Tomato___Late_blight', p: 0.8, at: DateTime(2026, 10, 1));
    addScan(pd, plant, 'Tomato___healthy', p: 0.9, at: DateTime(2026, 10, 20));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: CompareProgressPage(data: pd, entries: plantTimeline(pd, plant.id), lang: 'en'),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    expect(find.text('Health 0%'), findsOneWidget);
    expect(find.text('Health 90%'), findsOneWidget);
    expect(find.text('▲ 90'), findsOneWidget);
  });
}
