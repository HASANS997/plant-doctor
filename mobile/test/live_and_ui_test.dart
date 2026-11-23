import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/diagnosis_widgets.dart';
import 'package:plant_doctor/data/database.dart';
import 'package:plant_doctor/garden_page.dart';
import 'package:plant_doctor/live/frame_analysis.dart';
import 'package:plant_doctor/live/live_scan_controller.dart';
import 'package:plant_doctor/reminders.dart';
import 'package:plant_doctor/seasonal.dart';
import 'package:plant_doctor/strings.dart';
import 'package:plant_doctor/treatments.dart';

import 'support/test_db.dart';

/// إطار YUV420 بلون واحد، وبنص منه مربع بلون تاني (اختياري). UV مقسوم على 2 ومتداخل (pixel stride 2) متل CameraX.
CameraFrame yuvFrame(int w, int h, (int, int, int) bg, {(int, int, int)? fg, PixelRect? fgBox, int rotation = 0}) {
  (int, int, int) toYuv((int, int, int) c) {
    final y = 0.299 * c.$1 + 0.587 * c.$2 + 0.114 * c.$3;
    return (y.round(), ((c.$3 - y) / 1.772 + 128).round(), ((c.$1 - y) / 1.402 + 128).round());
  }

  final yp = Uint8List(w * h);
  final uvStride = w; // صف UV: w/2 بكسل × 2 بايت
  final up = Uint8List(uvStride * (h ~/ 2)), vp = Uint8List(uvStride * (h ~/ 2));
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final inside = fgBox != null && x >= fgBox.l && x < fgBox.r && y >= fgBox.t && y < fgBox.b;
      final (yy, uu, vv) = toYuv(inside ? fg! : bg);
      yp[y * w + x] = yy;
      final i = (y >> 1) * uvStride + (x >> 1) * 2;
      up[i] = uu;
      vp[i] = vv;
    }
  }
  return CameraFrame.yuv420(
      width: w, height: h, rotation: rotation, y: yp, u: up, v: vp, yRowStride: w, uvRowStride: uvStride, uvPixelStride: 2);
}

typedef PixelRect = ({int l, int t, int r, int b});

const leafGreen = (60, 140, 50);
const grey = (128, 128, 128);

void main() {
  group('live frame analysis', () {
    test('YUV to RGB round trip', () {
      expect(yuvToRgb(128, 0, 0), (128, 128, 128));
      final s = FrameSampler(yuvFrame(8, 8, leafGreen));
      final c = s.sample(0.5, 0.5);
      expect(((c >> 16) & 0xFF) - 60, inInclusiveRange(-2, 2));
      expect(((c >> 8) & 0xFF) - 140, inInclusiveRange(-2, 2));
      expect((c & 0xFF) - 50, inInclusiveRange(-2, 2));
    });

    test('rotation maps upright points to the right sensor pixel', () {
      // 4×2 BGRA، كل بكسل لونه الأحمر = رقمه
      final bytes = Uint8List(4 * 2 * 4);
      for (var i = 0; i < 8; i++) {
        bytes[i * 4 + 2] = i;
      }
      CameraFrame f(int rot) => CameraFrame.bgra(width: 4, height: 2, rotation: rot, bytes: bytes, rowStride: 16);
      int red(CameraFrame fr, double u, double v) => FrameSampler(fr).sample(u, v) >> 16;
      expect(f(90).uprightWidth, 2);
      expect(f(90).uprightHeight, 4);
      // دوران 90 مع عقارب الساعة: فوق يسار الواقف = تحت يسار الحسّاس (بكسل 4)
      expect(red(f(90), 0.1, 0.1), 4);
      expect(red(f(0), 0.1, 0.1), 0);
      expect(red(f(180), 0.1, 0.1), 7);
      // 270: فوق يسار الواقف = فوق يمين الحسّاس (بكسل 3)
      expect(red(f(270), 0.1, 0.1), 3);
    });

    test('leaf box follows the green area', () {
      final frame = yuvFrame(80, 60, grey, fg: leafGreen, fgBox: (l: 20, t: 10, r: 60, b: 50));
      final scan = scanGrid(FrameSampler(frame));
      final leaf = scan.leaf!;
      expect(leaf.l, closeTo(0.25, 0.05));
      expect(leaf.r, closeTo(0.75, 0.05));
      expect(leaf.t, closeTo(1 / 6, 0.05));
      expect(leaf.b, closeTo(5 / 6, 0.05));
      expect(scan.luma, greaterThan(60));
    });

    test('no leaf box without green', () {
      expect(scanGrid(FrameSampler(yuvFrame(40, 30, grey))).leaf, isNull);
    });

    test('model crop is square in pixels and stays inside the frame', () {
      final sq = squareAround((l: 0.8, t: 0.1, r: 1.0, b: 0.3), 400, 300);
      expect((sq.r - sq.l) * 400, closeTo((sq.b - sq.t) * 300, 1e-6));
      expect(sq.l, greaterThanOrEqualTo(0));
      expect(sq.r, lessThanOrEqualTo(1 + 1e-9));
      expect(sq.t, greaterThanOrEqualTo(0));
      expect(sq.b, lessThanOrEqualTo(1 + 1e-9));
    });

    test('model input from a green crop', () {
      final frame = yuvFrame(64, 64, leafGreen);
      final (pixels, ratio) = cropToInput(FrameSampler(frame), (l: 0, t: 0, r: 1, b: 1), 16);
      expect(pixels.length, 16 * 16 * 3);
      expect(ratio, 1);
      expect(pixels[1], closeTo(140, 3));
    });

    test('box is moved onto a preview with a different shape', () {
      final b = frameToPreview((l: 0.25, t: 0.1, r: 0.75, b: 0.9), 1.0, 0.5);
      expect(b.l, closeTo(0, 1e-9));
      expect(b.r, closeTo(1, 1e-9));
      expect(b.t, 0.1);
      expect(frameToPreview((l: 0.1, t: 0.2, r: 0.3, b: 0.4), 0.75, 0.75), (l: 0.1, t: 0.2, r: 0.3, b: 0.4));
    });
  });

  group('live status', () {
    const scanOk = (luma: 120.0, overexposed: 0.0, plantRatio: 0.4, leaf: (l: 0.2, t: 0.2, r: 0.8, b: 0.8));
    LiveStatus decide({
      GridScan scan = scanOk,
      bool hasLeaf = true,
      double conf = 0.9,
      bool? healthy = false,
      double side = 0.6,
    }) =>
        decideLiveStatus(scan: scan, hasLeaf: hasLeaf, confidence: conf, healthy: healthy, leafSide: side);

    test('lighting comes first', () {
      expect(decide(scan: (luma: 20, overexposed: 0, plantRatio: 0.4, leaf: null)), LiveStatus.tooDark);
      expect(decide(scan: (luma: 230, overexposed: 0.5, plantRatio: 0.4, leaf: null)), LiveStatus.tooBright);
    });

    test('leaf, distance, then confidence', () {
      expect(decide(hasLeaf: false), LiveStatus.noLeaf);
      expect(decide(side: 0.2), LiveStatus.moveCloser);
      expect(decide(conf: 0.4), LiveStatus.unsure);
      expect(decide(healthy: true), LiveStatus.healthy);
      expect(decide(), LiveStatus.disease);
    });

    test('smoothing blends frames and can reset', () {
      final s = ProbabilitySmoother(alpha: 0.5);
      expect(s.add([1, 0]), [1, 0]);
      expect(s.add([0, 1]), [0.5, 0.5]);
      s.reset();
      expect(s.value, isNull);
    });
  });

  group('result screen', () {
    const blight = PlantClass(id: 'Tomato___Late_blight', healthy: false, plant: {'en': 'Tomato'}, disease: {'en': 'Late blight'});
    const spot = PlantClass(id: 'Tomato___Leaf_spot', healthy: false, plant: {'en': 'Tomato'}, disease: {'en': 'Leaf spot'});
    const ok = PlantClass(id: 'Tomato___healthy', healthy: true, plant: {'en': 'Tomato'}, disease: {'en': 'Healthy'});

    test('disease risk adds up the sick classes', () {
      expect(diseaseRisk(const [Prediction(blight, 0.5), Prediction(spot, 0.2), Prediction(ok, 0.3)]), closeTo(0.7, 1e-9));
      expect(riskLevelKey(0.1), 'riskLow');
      expect(riskLevelKey(0.5), 'riskMedium');
      expect(riskLevelKey(0.9), 'riskHigh');
    });

    test('every disease type has natural and chemical steps in every language', () {
      for (final type in ['fungus', 'oomycete', 'bacteria', 'virus', 'pest']) {
        for (final kind in ['natural', 'chemical']) {
          final en = treatmentSteps(type, kind, 'en');
          expect(en, isNotEmpty, reason: '$type/$kind');
          for (final lang in supportedLangs) {
            expect(treatmentSteps(type, kind, lang).length, en.length, reason: '$type/$kind/$lang');
          }
        }
      }
      expect(treatmentSteps('healthy', 'natural', 'en'), isEmpty);
    });

    test('the disease types in disease_info.json all have treatments', () {
      // كل الأنواع إلا "سليمة" لازم يكون إلها خطوات
      expect(treatments.keys.toSet(), {'fungus', 'oomycete', 'bacteria', 'virus', 'pest'});
    });
  });

  group('home', () {
    test('seasons and daily tips', () {
      expect(seasonOf(DateTime(2026, 4, 1)), Season.spring);
      expect(seasonOf(DateTime(2026, 7, 1)), Season.summer);
      expect(seasonOf(DateTime(2026, 10, 28)), Season.autumn);
      expect(seasonOf(DateTime(2026, 1, 5)), Season.winter);
      for (final season in Season.values) {
        for (final lang in supportedLangs) {
          expect(seasonalTips[season]![lang], hasLength(seasonalTips[season]!['en']!.length));
        }
        expect(tr('en', season.name), isNot(season.name));
      }
      expect(seasonalTipFor(DateTime(2026, 10, 28), 'tr'), isNotEmpty);
    });

    test('garden lists plants with the status of their latest sure scan', () {
      final tmp = Directory.systemTemp.createTempSync('pd_garden');
      final pd = openTestDb(tmp.path);
      addTearDown(pd.close);
      final tomato = addPlant(pd, 'Tomato'), apple = addPlant(pd, 'Apple'), potato = addPlant(pd, 'Potato');
      addScan(pd, tomato, 'Tomato___Late_blight', at: DateTime(2026, 1, 1));
      addScan(pd, tomato, 'Tomato___healthy', at: DateTime(2026, 1, 2));
      addScan(pd, apple, 'Apple___Apple_scab', at: DateTime(2026, 1, 3));
      addScan(pd, potato, 'Potato___Early_blight', leaf: false); // "اعرض على كل حال": ما بيقرر الحالة
      final garden = {for (final g in gardenFrom(pd)) g.plant.species: g};
      expect(garden['Tomato']!.scans, 2);
      expect(garden['Tomato']!.healthy, isTrue);
      expect(garden['Apple']!.healthy, isFalse);
      expect(garden['Potato']!.healthy, isNull);
      pd.plants.update(apple..isFavorite = true);
      expect(gardenFrom(pd).first.plant.id, apple.id, reason: 'favorites first');
    });

    test('reminders survive saving and count days left', () {
      final r = Reminder(
        id: newId(),
        title: 'Fertilize',
        type: ReminderType.fertilizing,
        scheduledAt: DateTime(2026, 11, 1),
        repeatRule: everyDaysRule(14),
        plantId: newId(),
      );
      final back = Reminder.fromRow(r.toRow());
      expect(back.type, ReminderType.fertilizing);
      expect(back.everyDays, 14);
      expect(back.plantId, r.plantId);
      expect(back.daysLeft(DateTime(2026, 10, 28, 23, 59)), 4);
      expect(back.daysLeft(DateTime(2026, 11, 3)), -2);
      for (final key in reminderTypeKey.values) {
        expect(tr('ar', key), isNot(key));
      }
    });
  });
}
