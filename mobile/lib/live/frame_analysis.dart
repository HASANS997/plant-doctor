// تحليل إطار الكاميرا المباشر: من بكسلات الكاميرا (YUV أو BGRA) لمربع الورقة ومدخل الموديل.
// كلها دوال صافية بلا Flutter، فبتشتغل جوا الـ isolate تبع الكاميرا وبالاختبارات.
//
// "مربع الورقة" مش من الموديل (الموديل بيصنّف بس، ما بيحدد مكان): منلاقيه من لون البكسلات،
// بنفس فحص isPlantPixel اللي بيستعمله التطبيق ليعرف إذا الصورة ورقة.

import 'dart:math';
import 'dart:typed_data';

import '../classifier.dart' show isPlantPixel;

/// إطار من الكاميرا جاهز ينبعت للـ isolate. الأبعاد هي أبعاد الحسّاس (قبل التدوير).
class CameraFrame {
  const CameraFrame.yuv420({
    required this.width,
    required this.height,
    required this.rotation,
    required Uint8List y,
    required Uint8List u,
    required Uint8List v,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
  })  : bgra = false,
        plane0 = y,
        plane1 = u,
        plane2 = v,
        rowStride0 = yRowStride,
        rowStride1 = uvRowStride,
        pixelStride1 = uvPixelStride;

  const CameraFrame.bgra({
    required this.width,
    required this.height,
    required this.rotation,
    required Uint8List bytes,
    required int rowStride,
  })  : bgra = true,
        plane0 = bytes,
        plane1 = null,
        plane2 = null,
        rowStride0 = rowStride,
        rowStride1 = 0,
        pixelStride1 = 0;

  final int width;
  final int height;

  /// كم درجة لازم ندوّر الإطار (مع عقارب الساعة) ليصير واقف: 0 أو 90 أو 180 أو 270.
  final int rotation;
  final bool bgra;
  final Uint8List plane0;
  final Uint8List? plane1;
  final Uint8List? plane2;
  final int rowStride0;
  final int rowStride1;
  final int pixelStride1;

  bool get _swapped => rotation == 90 || rotation == 270;

  /// أبعاد الإطار بعد ما يوقف.
  int get uprightWidth => _swapped ? height : width;
  int get uprightHeight => _swapped ? width : height;
}

/// بيقرا لون أي نقطة من الإطار بإحداثيات "واقفة" (0 لـ 1)، كرقم 0xRRGGBB (بلا ما يحجز ذاكرة).
class FrameSampler {
  FrameSampler(this.f);

  final CameraFrame f;

  /// نقطة واقفة (u, v) بين 0 و1 → بكسل الحسّاس.
  int sample(double u, double v) {
    double su, sv;
    switch (f.rotation) {
      case 90:
        su = v;
        sv = 1 - u;
      case 180:
        su = 1 - u;
        sv = 1 - v;
      case 270:
        su = 1 - v;
        sv = u;
      default:
        su = u;
        sv = v;
    }
    final x = (su * f.width).floor().clamp(0, f.width - 1);
    final y = (sv * f.height).floor().clamp(0, f.height - 1);
    return f.bgra ? _bgra(x, y) : _yuv(x, y);
  }

  int _bgra(int x, int y) {
    final p = f.plane0;
    final i = min(y * f.rowStride0 + x * 4, p.length - 4);
    return (p[i + 2] << 16) | (p[i + 1] << 8) | p[i];
  }

  int _yuv(int x, int y) {
    final yp = f.plane0, up = f.plane1!, vp = f.plane2!;
    final yy = yp[min(y * f.rowStride0 + x, yp.length - 1)];
    final uvi = (y >> 1) * f.rowStride1 + (x >> 1) * f.pixelStride1;
    final uu = up[min(uvi, up.length - 1)] - 128;
    final vv = vp[min(uvi, vp.length - 1)] - 128;
    return packRgb(yuvToRgb(yy, uu, vv));
  }
}

/// YUV (نطاق كامل مثل كاميرات Android، u و v ناقص 128) → RGB.
(int, int, int) yuvToRgb(int y, int u, int v) {
  int c(double x) => x < 0 ? 0 : (x > 255 ? 255 : x.round());
  return (c(y + 1.402 * v), c(y - 0.344136 * u - 0.714136 * v), c(y + 1.772 * u));
}

int packRgb((int, int, int) c) => (c.$1 << 16) | (c.$2 << 8) | c.$3;

/// مربع كنسب من الإطار الواقف (0 لـ 1).
typedef NormBox = ({double l, double t, double r, double b});

/// نتيجة فحص الإطار بشبكة صغيرة: ضو، نسبة الأخضر، ومربع الورقة.
typedef GridScan = ({
  double luma, // متوسط الإضاءة 0..255
  double overexposed, // نسبة البكسلات شبه البيضا
  double plantRatio, // نسبة البكسلات الخضرا بالإطار كله
  NormBox? leaf, // مربع الورقة (أو null إذا ما في أخضر كفاية)
});

/// أقل نسبة أخضر بالإطار كله لنحاول نلاقي ورقة.
const double gridMinPlant = 0.04;

/// بنفحص الإطار بشبكة صغيرة (الضلع الأقصر = [cells]) بدل كل البكسلات.
GridScan scanGrid(FrameSampler s, {int cells = 48}) {
  final f = s.f;
  final aspect = f.uprightWidth / f.uprightHeight;
  final gw = aspect >= 1 ? (cells * aspect).round() : cells;
  final gh = aspect >= 1 ? cells : (cells / aspect).round();
  final mask = Uint8List(gw * gh);
  var lumaSum = 0.0;
  var bright = 0;
  var plant = 0;
  for (var j = 0; j < gh; j++) {
    for (var i = 0; i < gw; i++) {
      final c = s.sample((i + 0.5) / gw, (j + 0.5) / gh);
      final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
      final l = 0.299 * r + 0.587 * g + 0.114 * b;
      lumaSum += l;
      if (l > 245) bright++;
      if (isPlantPixel(r.toDouble(), g.toDouble(), b.toDouble())) {
        mask[j * gw + i] = 1;
        plant++;
      }
    }
  }
  final n = gw * gh;
  return (
    luma: lumaSum / n,
    overexposed: bright / n,
    plantRatio: plant / n,
    leaf: plant / n >= gridMinPlant ? leafBoxFromMask(mask, gw, gh) : null,
  );
}

/// مربع الورقة من قناع الأخضر: منقطع 6% من البكسلات الخضرا من كل طرف (لنتجاهل البقع البعيدة).
NormBox? leafBoxFromMask(Uint8List mask, int gw, int gh, {double trim = 0.06}) {
  final cols = List<int>.filled(gw, 0), rows = List<int>.filled(gh, 0);
  var total = 0;
  for (var j = 0; j < gh; j++) {
    for (var i = 0; i < gw; i++) {
      if (mask[j * gw + i] != 0) {
        cols[i]++;
        rows[j]++;
        total++;
      }
    }
  }
  if (total == 0) return null;
  (int, int) span(List<int> counts) {
    final lo = total * trim, hi = total * (1 - trim);
    var acc = 0, first = 0, last = counts.length - 1;
    var foundFirst = false;
    for (var k = 0; k < counts.length; k++) {
      acc += counts[k];
      if (!foundFirst && acc > lo) {
        first = k;
        foundFirst = true;
      }
      if (acc >= hi) {
        last = k;
        break;
      }
    }
    return (first, last);
  }

  final (x0, x1) = span(cols);
  final (y0, y1) = span(rows);
  return (l: x0 / gw, t: y0 / gh, r: (x1 + 1) / gw, b: (y1 + 1) / gh);
}

/// مربع مربّع (بالبكسل) حوالين الورقة، أكبر بـ [pad]، جوا الإطار. هاد اللي بيروح للموديل.
NormBox squareAround(NormBox box, int width, int height, {double pad = 0.12}) {
  final cx = (box.l + box.r) / 2 * width, cy = (box.t + box.b) / 2 * height;
  var side = max((box.r - box.l) * width, (box.b - box.t) * height) * (1 + pad);
  side = min(side, min(width, height).toDouble());
  final x = (cx - side / 2).clamp(0.0, width - side), y = (cy - side / 2).clamp(0.0, height - side);
  return (l: x / width, t: y / height, r: (x + side) / width, b: (y + side) / height);
}

/// المربع [crop] من الإطار → مدخل الموديل [size]×[size] (RGB بين 0 و255)، ونسبة الأخضر فيه.
/// كل بكسل متوسط 4 نقاط (2×2)، قريب من تصغير "average" بتطبيق الصور.
(Float32List, double) cropToInput(FrameSampler s, NormBox crop, int size) {
  final out = Float32List(size * size * 3);
  final w = crop.r - crop.l, h = crop.b - crop.t;
  var o = 0;
  var plant = 0;
  for (var j = 0; j < size; j++) {
    for (var i = 0; i < size; i++) {
      var r = 0, g = 0, b = 0;
      for (final (di, dj) in const [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]) {
        final c = s.sample(crop.l + (i + di) / size * w, crop.t + (j + dj) / size * h);
        r += (c >> 16) & 0xFF;
        g += (c >> 8) & 0xFF;
        b += c & 0xFF;
      }
      final rr = r / 4, gg = g / 4, bb = b / 4;
      out[o++] = rr;
      out[o++] = gg;
      out[o++] = bb;
      if (isPlantPixel(rr, gg, bb)) plant++;
    }
  }
  return (out, plant / (size * size));
}

/// مربع من الإطار الواقف → مكانه على معاينة الكاميرا (كنسب). إذا نسبة العرض للطول مختلفة،
/// المعاينة بتكون مقصوصة من النص.
NormBox frameToPreview(NormBox box, double frameAspect, double previewAspect) {
  if ((frameAspect - previewAspect).abs() < 1e-3) return box;
  if (frameAspect > previewAspect) {
    final frac = previewAspect / frameAspect, off = (1 - frac) / 2;
    return (l: (box.l - off) / frac, t: box.t, r: (box.r - off) / frac, b: box.b);
  }
  final frac = frameAspect / previewAspect, off = (1 - frac) / 2;
  return (l: box.l, t: (box.t - off) / frac, r: box.r, b: (box.b - off) / frac);
}
