// معالج تجهيز المزرعة: المزارع ← عدد النباتات ← الملخّص، والنباتات القديمة بتروح عالأرشيف.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/farm_page.dart';
import 'package:plant_doctor/plant_names.dart';
import 'package:plant_doctor/theme.dart';

import 'support/test_db.dart';

void main() {
  late Directory dir;
  late PlantDoctorDb pd;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pd_farm_ui');
    pd = openTestDb(dir.path);
    PlantNames.register(const [
      PlantClass(id: 'Apple___healthy', healthy: true, plant: {'en': 'Apple'}, disease: {'en': 'Healthy'}),
      PlantClass(id: 'Grape___healthy', healthy: true, plant: {'en': 'Grape'}, disease: {'en': 'Healthy'}),
    ]);
  });
  tearDown(() {
    pd.close();
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // ويندوز
    }
  });

  testWidgets('wizard sets up the farm and archives the old plants', (tester) async {
    final old = addPlant(pd, 'Apple');
    addScan(pd, old, 'Apple___healthy');
    bool? result;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => result = await FarmSetupPage.open(context, pd, null, 'en'),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Set up your farm'), findsOneWidget);

    Future<void> next() async {
      await tester.tap(find.byKey(const Key('farmNext')));
      await tester.pumpAndSettle();
    }

    await next(); // الحساب: بدون سحابة
    await next(); // بدون اسم: ما بيكمّل
    expect(find.text('Enter your name'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('farmerName')), 'Hasan');
    await next();
    await next(); // بدون نباتات: ما بيكمّل
    expect(find.text('Set at least one plant.'), findsOneWidget);
    final plus = find.descendant(of: find.byKey(const Key('count_Apple')), matching: find.byIcon(Icons.add_circle_outline));
    await tester.tap(plus);
    await tester.pump();
    await tester.tap(plus);
    await tester.pump();
    await next();
    expect(find.textContaining('1 old plants and 1 scans'), findsOneWidget);
    await next(); // جهّز المزرعة
    expect(result, isTrue);
    expect(pd.farm.get()!.farmerName, 'Hasan');
    expect(pd.plants.ofSpecies('Apple').map((p) => p.number), [1, 2]);
    expect(pd.plants.archived().single.id, old.id);
  });
}
