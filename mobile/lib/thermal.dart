// العرض الحراري: خريطة بألوان الكاميرا الحرارية للأماكن اللي غالباً أسخن بالورقة.
// كاميرا الموبايل العادية ما بتقيس حرارة، فهاد تقدير من لون الورقة: النسيج المتضايق (أصفر، بني، يابس)
// بيعرق أقل (بيسكّر مسامه)، فبيبرد أقل وبيطلع أسخن بالكاميرا الحرارية من الأخضر السليم.

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:image/image.dart' as img;

/// ألوان الكاميرا الحرارية (ironbow): من البارد (كحلي) للسخن (أصفر فاتح).
const thermalStops = <(double, int, int, int)>[
  (0.00, 8, 6, 48),
  (0.22, 74, 8, 140),
  (0.45, 190, 26, 110),
  (0.65, 238, 92, 18),
  (0.84, 255, 190, 0),
  (1.00, 255, 250, 210),
];

/// لون الحرارة t (من 0 لـ 1) كـ (r, g, b).
(int, int, int) thermalRgb(double t) {
  t = t.clamp(0.0, 1.0);
  for (var i = 1; i < thermalStops.length; i++) {
    final (t1, r1, g1, b1) = thermalStops[i];
    if (t <= t1) {
      final (t0, r0, g0, b0) = thermalStops[i - 1];
      final k = (t - t0) / (t1 - t0);
      int mix(int a, int b) => (a + (b - a) * k).round();
      return (mix(r0, r1), mix(g0, g1), mix(b0, b1));
    }
  }
  final (_, r, g, b) = thermalStops.last;
  return (r, g, b);
}

List<Color> get thermalColors => [
      for (final s in thermalStops) Color.fromARGB(255, s.$2, s.$3, s.$4),
    ];

/// الحرارة التقديرية لبكسل (0 بارد لـ 1 سخن)، أو null إذا مش نسيج ورقة (خلفية).
/// أخضر غامق = بارد، أخضر فاتح/مصفرّ = دافي، أصفر وبني ويابس = سخن.
double? leafHeat(double r, double g, double b) {
  final mx = max(r, max(g, b));
  final mn = min(r, min(g, b));
  final d = mx - mn;
  if (mx <= 0 || d <= 0) return null;
  final saturation = d / mx;
  final value = mx / 255.0;
  if (saturation < 0.12 || value < 0.10) return null;
  double hue;
  if (mx == r) {
    hue = 60 * (((g - b) / d) % 6);
  } else if (mx == g) {
    hue = 60 * (((b - r) / d) + 2);
  } else {
    hue = 60 * (((r - g) / d) + 4);
  }
  if (hue < 0) hue += 360;
  if (hue > 190) return null; // أزرق وبنفسجي: مش ورقة
  if (hue < 8) return null; // أحمر: غالباً غرض أو زهرة
  double heat;
  if (hue >= 115) {
    heat = 0.08;
  } else if (hue >= 40) {
    heat = 0.08 + (115 - hue) / 75 * 0.57; // من الأخضر للأصفر: 0.08 → 0.65
  } else {
    heat = 0.65 + (40 - hue) / 32 * 0.35; // من الأصفر للبني: 0.65 → 1
  }
  // الأخضر الباهت (لون فاتح ومش مشبّع) أدفى شوي من الأخضر الغامق
  if (heat < 0.65) heat += (1 - saturation) * 0.15;
  return heat.clamp(0.0, 1.0);
}

class ThermalResult {
  const ThermalResult({
    required this.thermal,
    required this.photo,
    required this.leafShare,
    required this.warmShare,
    required this.meanHeat,
  });

  /// الصورة الحرارية والصورة الأصلية (نفس الحجم، مدوّرة صح)، PNG و JPEG.
  final Uint8List thermal;
  final Uint8List photo;

  /// قديش من الصورة ورقة، وقديش من الورقة دافي (حرارة ≥ [warmFrom]).
  final double leafShare;
  final double warmShare;
  final double meanHeat;

  static const warmFrom = 0.6;
}

/// بيشتغل بـ isolate (compute): الصورة → خريطة حرارية.
ThermalResult renderThermal(Uint8List bytes, {int maxSide = 480}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('image');
  var image = img.bakeOrientation(decoded).convert(format: img.Format.uint8, numChannels: 3);
  final scale = maxSide / max(image.width, image.height);
  if (scale < 1) {
    image = img.copyResize(image,
        width: (image.width * scale).round(),
        height: (image.height * scale).round(),
        interpolation: img.Interpolation.average);
  }
  final w = image.width, h = image.height;
  final rgb = image.getBytes(order: img.ChannelOrder.rgb);

  final heat = Float32List(w * h);
  final mask = Float32List(w * h);
  final luma = Float32List(w * h);
  for (var i = 0; i < w * h; i++) {
    final r = rgb[i * 3].toDouble(), g = rgb[i * 3 + 1].toDouble(), b = rgb[i * 3 + 2].toDouble();
    luma[i] = (0.299 * r + 0.587 * g + 0.114 * b) / 255;
    final v = leafHeat(r, g, b);
    if (v != null) {
      heat[i] = v;
      mask[i] = 1;
    }
  }

  // تنعيم متل الكاميرا الحرارية، بس جوا الورقة (الخلفية ما بتسيّح على الحواف)
  final radius = max(2, (max(w, h) / 120).round());
  final sh = _boxBlur(heat, w, h, radius), sm = _boxBlur(mask, w, h, radius);
  final out = img.Image(width: w, height: h, numChannels: 3);
  final px = out.getBytes(order: img.ChannelOrder.rgb);
  var leaf = 0, warm = 0;
  var sum = 0.0;
  for (var i = 0; i < w * h; i++) {
    double t;
    if (mask[i] > 0 && sm[i] > 0) {
      t = sh[i] / sm[i];
      leaf++;
      sum += t;
      if (t >= ThermalResult.warmFrom) warm++;
    } else {
      t = luma[i] * 0.18; // الخلفية: غامقة وباردة، بس بتبيّن الأشكال
    }
    final (r, g, b) = thermalRgb(t);
    px[i * 3] = r;
    px[i * 3 + 1] = g;
    px[i * 3 + 2] = b;
  }
  return ThermalResult(
    thermal: img.encodePng(out, level: 1),
    photo: img.encodeJpg(image, quality: 88),
    leafShare: leaf / (w * h),
    warmShare: leaf == 0 ? 0 : warm / leaf,
    meanHeat: leaf == 0 ? 0 : sum / leaf,
  );
}

/// متوسط مربّع (أفقي وبعدين عمودي) بـ prefix sums.
Float32List _boxBlur(Float32List src, int w, int h, int r) {
  final tmp = Float32List(w * h), out = Float32List(w * h);
  final line = Float64List(max(w, h) + 1);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      line[x + 1] = line[x] + src[y * w + x];
    }
    for (var x = 0; x < w; x++) {
      final a = max(0, x - r), b = min(w, x + r + 1);
      tmp[y * w + x] = (line[b] - line[a]) / (b - a);
    }
  }
  for (var x = 0; x < w; x++) {
    for (var y = 0; y < h; y++) {
      line[y + 1] = line[y] + tmp[y * w + x];
    }
    for (var y = 0; y < h; y++) {
      final a = max(0, y - r), b = min(h, y + r + 1);
      out[y * w + x] = (line[b] - line[a]) / (b - a);
    }
  }
  return out;
}
