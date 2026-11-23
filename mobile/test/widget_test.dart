import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/data/entities.dart';
import 'package:plant_doctor/history_page.dart';
import 'package:plant_doctor/strings.dart';
import 'package:plant_doctor/zoom_page.dart';

void main() {
  test('every UI text exists in Arabic, English and Turkish', () {
    for (final key in stringKeys) {
      for (final lang in supportedLangs) {
        expect(tr(lang, key), isNot(equals(key)), reason: '$lang/$key');
      }
    }
  });

  test('percent formats one decimal', () {
    expect(percent(0.934), '93.4%');
  });

  test('leaf colours count as plant pixels', () {
    expect(isPlantPixel(60, 140, 50), isTrue); // أخضر ورق
    expect(isPlantPixel(180, 200, 60), isTrue); // أصفر مخضر
    expect(isPlantPixel(20, 40, 20), isTrue); // أخضر غامق
  });

  test('non-leaf colours are not plant pixels', () {
    expect(isPlantPixel(128, 128, 128), isFalse); // رمادي
    expect(isPlantPixel(110, 160, 230), isFalse); // سما
    expect(isPlantPixel(224, 172, 140), isFalse); // بشرة
    expect(isPlantPixel(10, 20, 10), isFalse); // شبه أسود
  });

  test('scan survives saving and loading as a database row', () {
    final scan = Scan(
      id: newId(),
      plantId: newId(),
      scanDate: DateTime(2026, 10, 12, 9, 5),
      imagePath: 'images/a.jpg',
      predictions: [(classId: 'Tomato___Late_blight', p: 0.91), (classId: 'Tomato___healthy', p: 0.05)],
      plantRatio: 0.42,
      modelMs: 45.3,
      photoCount: 3,
      agreeCount: 2,
    );
    final back = Scan.fromRow(scan.toRow(), scan.predictions);
    expect(back.id, scan.id);
    expect(back.scanDate, scan.scanDate);
    expect(back.predictions.map((t) => t.classId), ['Tomato___Late_blight', 'Tomato___healthy']);
    expect(back.confidence, closeTo(0.91, 1e-9));
    expect(back.plantRatio, closeTo(0.42, 1e-9));
    expect(back.modelMs, closeTo(45.3, 1e-9));
    expect((back.photoCount, back.agreeCount, back.status, back.severity), (3, 2, ScanStatus.active, Severity.high));
  });

  test('photos are combined by averaging probabilities', () {
    const blight = PlantClass(id: 'Tomato___Late_blight', healthy: false, plant: {'en': 'Tomato'}, disease: {'en': 'Late blight'});
    const healthy = PlantClass(id: 'Tomato___healthy', healthy: true, plant: {'en': 'Tomato'}, disease: {'en': 'Healthy'});
    final a = [const Prediction(blight, 0.8), const Prediction(healthy, 0.2)];
    final b = [const Prediction(healthy, 0.7), const Prediction(blight, 0.3)];
    final c = [const Prediction(blight, 0.9), const Prediction(healthy, 0.1)];
    final combined = combinePredictions([a, b, c]);
    expect(combined.first.cls.id, blight.id);
    expect(combined.first.probability, closeTo((0.8 + 0.3 + 0.9) / 3, 1e-9));
    expect(combined.last.probability, closeTo((0.2 + 0.7 + 0.1) / 3, 1e-9));
    expect(agreementCount([a, b, c], combined.first.cls), 2);
    expect(combinePredictions([a]).first.probability, closeTo(0.8, 1e-9));
  });

  test('leaf check needs green colour and the leaf detector', () {
    ClassificationResult r(double ratio, double? score) => ClassificationResult(const [], ratio,
        thumbnail: Uint8List(0), modelMs: 0, totalMs: 0, leafScore: score, leafThreshold: score == null ? null : 0.34);
    expect(r(0.5, 2.0).looksLikeLeaf, isTrue); // ورقة
    expect(r(0.5, -3.0).looksLikeLeaf, isFalse); // أخضر بس الفاحص بيقول مش ورقة
    expect(r(0.02, 2.0).looksLikeLeaf, isFalse); // ما في أخضر
    expect(r(0.5, null).looksLikeLeaf, isTrue); // موديل قديم بدون فاحص: اللون بس
  });

  test('zoom boxes match the desktop app', () {
    final b = zoomBoxes(400, 300);
    expect(b.length, 14);
    expect(b.first, (x: 0, y: 0, w: 400, h: 300));
    expect(b[1], (x: 0, y: 0, w: 225, h: 225));
    expect(b[4], (x: 175, y: 75, w: 225, h: 225));
    expect(b.last, (x: 250, y: 150, w: 150, h: 150));
    expect(zoomBoxes(256, 256).length, 5); // صورة صغيرة: بلا قطع النص
  });

  test('crop box from a chosen area', () {
    expect(cropBox(300, 300, 0.9, 0.9, 0.1, 0.1), (x: 30, y: 30, w: 240, h: 240)); // الزوايا بأي ترتيب
    expect(cropBox(100, 100, 0.99, 0.99, 1.0, 1.0), (x: 99, y: 99, w: 1, h: 1)); // ما بتطلع برّا الصورة
  });

  test('auto zoom rule', () {
    expect(shouldZoom(0.95, 6.0), isFalse); // متأكد وورقة واضحة
    expect(shouldZoom(0.7, 3.0), isFalse); // متأكد كفاية (≥ 60%) وورقة
    expect(shouldZoom(0.55, 6.0), isTrue); // مش متأكد
    expect(shouldZoom(0.95, 1.0), isTrue); // مش ورقة واضحة
    expect(shouldZoom(0.5, null), isFalse); // موديل قديم بدون فاحص
  });

  test('auto zoom blends the whole photo with the 2 most confident crops', () {
    final z = combineZoom([1.0, 0.0], [
      [0.6, 0.4],
      [0.1, 0.9],
      [0.5, 0.5],
      [0.2, 0.8],
    ]);
    expect(z.picked, [1, 3]);
    expect(z.probs[0], closeTo(0.3 * 1.0 + 0.7 * 0.15, 1e-9));
    expect(z.probs[1], closeTo(0.7 * 0.85, 1e-9));
  });

  test('new results default to the whole photo', () {
    final r = ClassificationResult(const [], 0.5, thumbnail: Uint8List(0), modelMs: 0, totalMs: 0);
    expect(r.focus, FocusMode.whole);
    expect(r.focusBoxes, isEmpty);
    expect(r.runs, 1);
    expect(r.imageSize, isNull);
  });

  test('zoom screen returns the visible part of the photo', () {
    const view = Size(300, 300), photo = Size(400, 300);
    expect(visibleImageRect(Matrix4.identity(), view, photo), const Rect.fromLTRB(0, 0, 1, 1));
    final r = visibleImageRect(Matrix4.diagonal3Values(2, 2, 1), view, photo);
    expect(r.left, closeTo(0, 1e-9));
    expect(r.top, closeTo(0, 1e-9));
    expect(r.right, closeTo(0.5, 1e-9));
    expect(r.bottom, closeTo(0.5, 1e-9));
  });

  test('history date format', () {
    expect(formatTime(DateTime(2026, 3, 4, 9, 5)), '2026-03-04  09:05');
  });
}
