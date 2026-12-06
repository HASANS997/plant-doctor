// العرض الحراري (الحساب والشاشة)، و"تراجع" بعد مسح فحص من السجل.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/history_page.dart';
import 'package:plant_doctor/theme.dart';
import 'package:plant_doctor/thermal.dart';
import 'package:plant_doctor/thermal_page.dart';

import 'support/test_db.dart';

/// صورة نصها أخضر غامق (ورقة سليمة) ونصها بني (نسيج يابس).
Uint8List halfGreenHalfBrown() {
  final im = img.Image(width: 120, height: 80);
  for (var y = 0; y < 80; y++) {
    for (var x = 0; x < 120; x++) {
      x < 60 ? im.setPixelRgb(x, y, 40, 120, 35) : im.setPixelRgb(x, y, 140, 80, 30);
    }
  }
  return img.encodePng(im);
}

void main() {
  group('leafHeat', () {
    test('green is cool, yellow warm, brown hot', () {
      final green = leafHeat(40, 120, 35)!;
      final yellow = leafHeat(200, 190, 40)!;
      final brown = leafHeat(140, 80, 30)!;
      expect(green, lessThan(0.3));
      expect(yellow, inInclusiveRange(0.5, 0.8));
      expect(brown, greaterThan(0.75));
      expect(green < yellow && yellow < brown, isTrue);
    });

    test('grey, blue and very dark pixels are background', () {
      expect(leafHeat(128, 128, 128), isNull);
      expect(leafHeat(30, 60, 200), isNull);
      expect(leafHeat(10, 20, 8), isNull);
    });

    test('palette runs from dark blue to pale yellow', () {
      final (r0, _, b0) = thermalRgb(0);
      final (r1, g1, _) = thermalRgb(1);
      expect(b0, greaterThan(r0));
      expect(r1, 255);
      expect(g1, greaterThan(200));
      expect(thermalRgb(-1), thermalRgb(0));
    });
  });

  test('renderThermal finds the warm half', () {
    final r = renderThermal(halfGreenHalfBrown());
    expect(r.leafShare, closeTo(1, 0.01));
    expect(r.warmShare, closeTo(0.5, 0.05));
    final thermal = img.decodePng(r.thermal)!, photo = img.decodeJpg(r.photo)!;
    expect((thermal.width, thermal.height), (photo.width, photo.height));
    // الجهة البنية أسخن (أقرب للأصفر)، والخضرا أبرد (أقرب للكحلي)
    final cool = thermal.getPixel(10, 40), hot = thermal.getPixel(110, 40);
    expect(hot.g, greaterThan(cool.g));
    expect(cool.b, greaterThan(cool.g));
  });

  testWidgets('thermal page renders (ar)', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bytes = halfGreenHalfBrown();
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Directionality(textDirection: TextDirection.rtl, child: ThermalPage(bytes: bytes, lang: 'ar')),
    ));
    // compute بيشتغل بـ isolate حقيقي
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('في أماكن دافية بالورقة'), findsOneWidget);
  });

  group('history undo', () {
    late Directory dir;
    late PlantDoctorDb pd;
    late Plant plant;
    late Scan a, b;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('pd_hist');
      pd = openTestDb(dir.path);
      plant = addPlant(pd, 'Tomato');
      b = addScan(pd, plant, 'Tomato___healthy', at: DateTime(2026, 10, 1));
      a = addScan(pd, plant, 'Tomato___healthy', at: DateTime(2026, 10, 2));
    });
    tearDown(() {
      pd.close();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // ويندوز: صورة لسا مفتوحة من Image.file بالاختبار
      }
    });

    const tomato = PlantClass(
      id: 'Tomato___healthy',
      healthy: true,
      plant: {'en': 'Tomato', 'ar': 'بندورة'},
      disease: {'en': 'Healthy', 'ar': 'سليمة'},
    );

    Future<void> deleteFirst(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: HistoryPage(data: pd, classes: const [tomato], info: null, lang: 'en'),
      ));
      // السجل شبكة: ضغطة طويلة على أول فحص ← امسح
      await tester.longPress(find.byType(Card).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
    }

    testWidgets('Undo puts the scan back in its place', (tester) async {
      await deleteFirst(tester);
      expect(pd.scans.all().map((r) => r.id), [b.id]);
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(pd.scans.all().map((r) => r.id), [a.id, b.id]);
      expect(pd.images.file(a.imagePath).existsSync(), isTrue);
      expect(find.byType(Card), findsNWidgets(2));
    });

    testWidgets('without Undo the scan and photo are deleted after 5 seconds', (tester) async {
      await deleteFirst(tester);
      expect(pd.scans.get(a.id), isNotNull); // لسا في وقت للتراجع
      expect(pd.images.file(a.imagePath).existsSync(), isTrue);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
      expect(pd.scans.get(a.id), isNull);
      expect(pd.scans.all().map((r) => r.id), [b.id]);
      expect(pd.plants.get(plant.id), isNotNull);
      // بالاختبار على ويندوز Image.file ممكن يضل فاتح الصورة، فالتنظيف الجاي هو اللي بيمسحها
      pd.images.cleanOrphans();
      expect(pd.images.file(a.imagePath).existsSync(), isFalse);
    });
  });
}
