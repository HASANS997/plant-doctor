// تحميل موديل TensorFlow Lite وتشغيله على صورة ورقة.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// أقل نسبة بكسلات "نباتية" لنعتبر الصورة ورقة.
/// معايَرة على 1520 صورة PlantVillage (كلها فوق 8.7%) و20 صورة مش أوراق (كلها تحت 6.6%).
const double minPlantRatio = 0.08;

/// هل البكسل لونه لون ورقة (أخضر أو أصفر مخضر)؟ القيم بين 0 و255.
bool isPlantPixel(double r, double g, double b) {
  final mx = max(r, max(g, b));
  final mn = min(r, min(g, b));
  final d = mx - mn;
  if (mx <= 0 || d <= 0) return false;
  final saturation = d / mx;
  final value = mx / 255.0;
  if (saturation < 0.10 || value < 0.12) return false;
  double hue;
  if (mx == r) {
    hue = 60 * (((g - b) / d) % 6);
  } else if (mx == g) {
    hue = 60 * (((b - r) / d) + 2);
  } else {
    hue = 60 * (((r - g) / d) + 4);
  }
  if (hue < 0) hue += 360;
  return hue >= 35 && hue <= 190;
}

/// صنف واحد من الـ 38، مع اسم النبتة والمرض بالثلاث لغات.
class PlantClass {
  const PlantClass({
    required this.id,
    required this.healthy,
    required this.plant,
    required this.disease,
  });

  factory PlantClass.fromJson(Map<String, dynamic> json) => PlantClass(
        id: json['id'] as String,
        healthy: json['healthy'] as bool,
        plant: Map<String, String>.from(json['plant'] as Map),
        disease: Map<String, String>.from(json['disease'] as Map),
      );

  final String id; // مثلاً Tomato___Late_blight
  final bool healthy;
  final Map<String, String> plant;
  final Map<String, String> disease;

  /// مفتاح النبتة (الجزء قبل ___)، منستعمله لنجمّع الأصناف حسب النبتة.
  String get plantId => id.split('___').first;

  /// مفتاح المرض (الجزء بعد ___)، منستعمله لنلاقي معلومات المرض.
  String get diseaseId => id.contains('___') ? id.split('___').last : id;

  String plantName(String lang) => plant[lang] ?? plant['en'] ?? plantId;

  String diseaseName(String lang) => disease[lang] ?? disease['en'] ?? id;

  String label(String lang) => '${plantName(lang)} — ${diseaseName(lang)}';
}

class Prediction {
  const Prediction(this.cls, this.probability);

  final PlantClass cls;
  final double probability;
}

/// متوسط احتمالات أكتر من صورة لنفس النبتة (كل قائمة = نتيجة صورة وحدة)، مرتبة من الأعلى للأقل.
List<Prediction> combinePredictions(List<List<Prediction>> lists) {
  final sums = <String, double>{};
  final byId = <String, PlantClass>{};
  for (final list in lists) {
    for (final p in list) {
      sums[p.cls.id] = (sums[p.cls.id] ?? 0) + p.probability;
      byId[p.cls.id] = p.cls;
    }
  }
  return [for (final e in sums.entries) Prediction(byId[e.key]!, e.value / lists.length)]
    ..sort((a, b) => b.probability.compareTo(a.probability));
}

/// كم صورة نتيجتها الأولى هي نفس [best].
int agreementCount(List<List<Prediction>> lists, PlantClass best) =>
    lists.where((l) => l.isNotEmpty && l.first.cls.id == best.id).length;

/// شو الجزء من الصورة اللي انحلل.
enum FocusMode {
  /// الصورة كاملة.
  whole,

  /// زوم تلقائي: متوسط أوضح 3 قطع من الصورة.
  zoom,

  /// الجزء اللي اختاره المستخدم بإيده.
  manual,
}

// زوم تلقائي (نفس قاعدة تطبيق الكمبيوتر بالظبط، app.py): إذا الموديل مش متأكد (< 60%) أو الصورة مش
// "ورقة واضحة" (نتيجة الفاحص < 2)، منجرّب 13 قطعة، مناخد أكتر 2 الموديل متأكد فيهن،
// والنتيجة = 0.3 × الصورة كاملة + 0.7 × متوسطهن.
// القاعدة القديمة (أكتر 3 بتشبه ورقة، بلا وزن للصورة كاملة) كانت بتنزّل الدقة على PlantDoc test
// (الصنف 53.8% مقابل 60.0% بدون زوم). الجديدة انختارت على validation (68.2% مقابل 61.6% بدون زوم)
// وعلى test بتطلع تقريباً متل بدون زوم (59.6%). فبيضل مطفي بالبداية (زر بشاشة النتيجة).
const double zoomConf = 0.6;
const double zoomLeaf = 2.0;
const int zoomTop = 2;
const double zoomFullWeight = 0.3;

/// قطع النص ما منعملها إذا كانت أصغر من هيك (بكسل)، لأنها بتصير مغبّشة لما تتكبّر لـ 224.
const int zoomMinCrop = 150;

/// مربع بالبكسل.
typedef PixelBox = ({int x, int y, int w, int h});

/// مربعات الزوم: الصورة كاملة + شبكة 2×2 بحجم 75% + شبكة 3×3 بحجم 50% من الضلع الأقصر.
List<PixelBox> zoomBoxes(int width, int height) {
  final s = min(width, height);
  final boxes = <PixelBox>[(x: 0, y: 0, w: width, h: height)];
  for (final (frac, n) in [(0.75, 2), (0.5, 3)]) {
    final c = (s * frac).floor();
    if (n == 3 && c < zoomMinCrop) continue;
    for (var yi = 0; yi < n; yi++) {
      for (var xi = 0; xi < n; xi++) {
        boxes.add((x: ((width - c) * xi / (n - 1)).floor(), y: ((height - c) * yi / (n - 1)).floor(), w: c, h: c));
      }
    }
  }
  return boxes;
}

/// منطقة كنسب من 0 لـ 1 (بأي ترتيب للزوايا) → مربع بالبكسل جوا الصورة، أقل شي 8 بكسل.
PixelBox cropBox(int width, int height, double left, double top, double right, double bottom) {
  final x0 = min(left, right) * width, x1 = max(left, right) * width;
  final y0 = min(top, bottom) * height, y1 = max(top, bottom) * height;
  final ix0 = x0.round().clamp(0, width - 1).toInt(), iy0 = y0.round().clamp(0, height - 1).toInt();
  final ix1 = min(width, max(x1.round(), ix0 + 8)), iy1 = min(height, max(y1.round(), iy0 + 8));
  return (x: ix0, y: iy0, w: ix1 - ix0, h: iy1 - iy0);
}

/// لازم زوم؟ بس إذا الموديل فيه فاحص الأوراق، والنتيجة مش أكيدة أو الصورة مش ورقة واضحة.
bool shouldZoom(double confidence, double? leafScore) =>
    leafScore != null && (confidence < zoomConf || leafScore < zoomLeaf);

/// [full]: احتمالات الصورة كاملة، [crops]: احتمالات القطع. منختار أكتر [top] قطع الموديل متأكد فيهن
/// (أعلى احتمال) والنتيجة = zoomFullWeight × الكاملة + الباقي × متوسطهن. picked: أرقام القطع ضمن crops، الأوضح أول.
({List<double> probs, List<int> picked}) combineZoom(List<double> full, List<List<double>> crops, {int top = zoomTop}) {
  final conf = [for (final c in crops) c.reduce(max)];
  // ترتيب ثابت: لما يتساووا بتغلب القطعة الأولى (متل np.argsort kind="stable" بالكمبيوتر)
  final order = List<int>.generate(crops.length, (i) => i)
    ..sort((a, b) => conf[b] != conf[a] ? conf[b].compareTo(conf[a]) : a.compareTo(b));
  final picked = order.take(min(top, order.length)).toList();
  final out = [for (final v in full) zoomFullWeight * v];
  for (final k in picked) {
    for (var j = 0; j < out.length; j++) {
      out[j] += (1 - zoomFullWeight) * crops[k][j] / picked.length;
    }
  }
  return (probs: out, picked: picked);
}

class ClassificationResult {
  const ClassificationResult(
    this.predictions,
    this.plantRatio, {
    required this.thumbnail,
    required this.modelMs,
    required this.totalMs,
    this.leafScore,
    this.leafThreshold,
    this.focus = FocusMode.whole,
    this.focusBoxes = const [],
    this.runs = 1,
    this.imageWidth = 0,
    this.imageHeight = 0,
  });

  /// كل الأصناف مرتبة من الأعلى احتمالاً للأقل.
  final List<Prediction> predictions;

  /// نسبة البكسلات اللي لونها لون ورقة (0 لـ 1).
  final double plantRatio;

  /// صورة صغيرة مربعة (JPEG) للسجل.
  final Uint8List thumbnail;

  /// وقت الموديل بس (ms)، ووقت التحليل كامل مع قراءة الصورة وتصغيرها (ms).
  final double modelMs;
  final double totalMs;

  /// نتيجة فاحص "ورقة ولا لأ" اللي جوا الموديل (المخرج رقم 39)، والحد تبعه من labels.json.
  /// null إذا الموديل قديم وما فيه الفاحص.
  final double? leafScore;
  final double? leafThreshold;

  /// شو انحلل من الصورة، والمربعات (كنسب من الصورة كاملة، الأوضح أول). فاضية للصورة كاملة.
  final FocusMode focus;
  final List<Rect> focusBoxes;

  /// كم مرة اشتغل الموديل (14 مع الزوم التلقائي). modelMs هو متوسط المرة الوحدة.
  final int runs;

  /// حجم الصورة كاملة بعد تدويرها (بكسل).
  final int imageWidth;
  final int imageHeight;

  Size? get imageSize =>
      imageWidth > 0 && imageHeight > 0 ? Size(imageWidth.toDouble(), imageHeight.toDouble()) : null;

  /// بتشبه ورقة؟ لون أخضر كافي، والفاحص (إذا موجود) موافق.
  bool get looksLikeLeaf {
    if (plantRatio < minPlantRatio) return false;
    final score = leafScore, threshold = leafThreshold;
    return score == null || threshold == null || score >= threshold;
  }

  Prediction get best => predictions.first;
}

class Classifier {
  Classifier._(this._interpreter, this.classes, this.inputSize, this.outputSize, this.leafThreshold);

  final Interpreter _interpreter;
  final List<PlantClass> classes;
  final int inputSize;

  /// 38 احتمال، أو 39 إذا الموديل فيه فاحص "ورقة ولا لأ" (آخر رقم).
  final int outputSize;
  final double? leafThreshold;

  static const modelAsset = 'assets/plant_disease.tflite';
  static const labelsAsset = 'assets/labels.json';

  static Future<Classifier> load() async {
    final labels = jsonDecode(await rootBundle.loadString(labelsAsset)) as Map<String, dynamic>;
    final classes = (labels['classes'] as List)
        .map((e) => PlantClass.fromJson(e as Map<String, dynamic>))
        .toList();

    final interpreter = await Interpreter.fromAsset(modelAsset);
    final inputShape = interpreter.getInputTensor(0).shape; // [1, 224, 224, 3]
    final outputShape = interpreter.getOutputTensor(0).shape; // [1, 39]: 38 احتمال + فاحص الأوراق
    final outputSize = outputShape.last;
    if (outputSize != classes.length && outputSize != classes.length + 1) {
      interpreter.close();
      throw StateError('Model has $outputSize outputs but labels.json has ${classes.length} classes');
    }
    final leafThreshold =
        outputSize == classes.length + 1 ? (labels['leaf_threshold'] as num?)?.toDouble() : null;
    // تشغيل أول "تسخين": أول تشغيل دايماً أبطأ، فما منحسبه بقياس الوقت
    final size = inputShape[1];
    interpreter.run(
      List.filled(size * size * 3, 0.0).reshape([1, size, size, 3]),
      List.filled(outputSize, 0.0).reshape([1, outputSize]),
    );
    return Classifier._(interpreter, classes, size, outputSize, leafThreshold);
  }

  /// [crop]: منطقة اختارها المستخدم (كنسب من 0 لـ 1)، والتحليل بيصير عليها بس.
  /// [autoZoom]: زوم تلقائي على أوضح الأوراق لما الصورة مش واضحة (بيتجاهل لما في [crop]).
  Future<ClassificationResult> classify(Uint8List imageBytes, {Rect? crop, bool autoZoom = true}) async {
    final total = Stopwatch()..start();
    // قراءة الصورة وتصغيرها وفحص لونها بـ isolate منفصل، عشان الواجهة ما تعلّق
    final prep = await compute(
        _preprocess, (imageBytes, inputSize, crop == null ? null : (crop.left, crop.top, crop.right, crop.bottom)));

    final model = Stopwatch();
    var runs = 0;
    List<double> run(Float32List pixels) {
      final input = pixels.reshape([1, inputSize, inputSize, 3]);
      final output = List.filled(outputSize, 0.0).reshape([1, outputSize]);
      model.start();
      _interpreter.run(input, output);
      model.stop();
      runs++;
      return (output[0] as List).map((v) => (v as num).toDouble()).toList();
    }

    final values = run(prep.pixels);
    var probs = values.sublist(0, classes.length);
    final leafScore = outputSize > classes.length ? values[classes.length] : null;
    final threshold = leafThreshold;
    final leafy = prep.plantRatio >= minPlantRatio && (leafScore == null || threshold == null || leafScore >= threshold);

    final w = prep.width.toDouble(), h = prep.height.toDouble();
    Rect norm(PixelBox b) => Rect.fromLTWH(b.x / w, b.y / h, b.w / w, b.h / h);
    var focus = FocusMode.whole;
    var boxes = const <Rect>[];
    final manual = prep.manual;
    if (manual != null) {
      focus = FocusMode.manual;
      boxes = [norm(manual)];
    } else if (autoZoom && leafy && leafScore != null && shouldZoom(probs.reduce(max), leafScore)) {
      final all = zoomBoxes(prep.width, prep.height);
      final crops = await compute(_zoomInputs, (prep.rgb, prep.width, prep.height, all.sublist(1), inputSize));
      final rows = [for (final c in crops) run(c).sublist(0, classes.length)];
      final z = combineZoom(probs, rows);
      probs = z.probs;
      focus = FocusMode.zoom;
      boxes = [for (final k in z.picked) norm(all[k + 1])]; // all[0] = الصورة كاملة
    }

    final order = List<int>.generate(probs.length, (i) => i)
      ..sort((a, b) => probs[b].compareTo(probs[a]));
    total.stop();
    return ClassificationResult(
      [for (final i in order) Prediction(classes[i], probs[i])],
      prep.plantRatio,
      thumbnail: prep.thumbnail,
      modelMs: model.elapsedMicroseconds / 1000 / max(1, runs),
      totalMs: total.elapsedMicroseconds / 1000,
      leafScore: leafScore,
      leafThreshold: leafThreshold,
      focus: focus,
      focusBoxes: boxes,
      runs: runs,
      imageWidth: prep.width,
      imageHeight: prep.height,
    );
  }

  void close() => _interpreter.close();
}

/// نتيجة قراءة الصورة: مدخل الموديل، نسبة اللون الأخضر، صورة صغيرة للسجل، حجم الصورة، المربع اليدوي،
/// وبكسلات الصورة كاملة (RGB) لقطع الزوم.
typedef _Prep = ({
  Float32List pixels,
  double plantRatio,
  Uint8List thumbnail,
  int width,
  int height,
  PixelBox? manual,
  Uint8List rgb,
});

/// نفس المعالجة اللي بالتدريب: RGB، حجم 224×224، والقيم بين 0 و255
/// (الموديل نفسه بيعمل Rescaling جواه). ومعها نسبة البكسلات اللي لونها لون ورقة، وصورة صغيرة للسجل.
/// إذا في منطقة محددة، كل هاد بينعمل عليها بس.
_Prep _preprocess((Uint8List, int, (double, double, double, double)?) args) {
  final (bytes, size, crop) = args;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Unsupported image');
  }
  final upright = img.bakeOrientation(decoded); // صور الكاميرا ممكن تكون مدوّرة
  final rgb = upright.convert(format: img.Format.uint8, numChannels: 3);
  PixelBox? manual;
  var region = rgb;
  if (crop != null) {
    manual = cropBox(rgb.width, rgb.height, crop.$1, crop.$2, crop.$3, crop.$4);
    region = img.copyCrop(rgb, x: manual.x, y: manual.y, width: manual.w, height: manual.h);
  }
  final (pixels, ratio) = _toInput(region, size);
  final thumbnail = img.encodeJpg(img.copyResizeCropSquare(region, size: 192), quality: 80);
  return (
    pixels: pixels,
    plantRatio: ratio,
    thumbnail: thumbnail,
    width: rgb.width,
    height: rgb.height,
    manual: manual,
    // بكسلات الصورة بس إذا ممكن نحتاجها للزوم
    rgb: crop == null ? rgb.getBytes(order: img.ChannelOrder.rgb) : Uint8List(0),
  );
}

/// قطع الزوم كمدخلات للموديل.
List<Float32List> _zoomInputs((Uint8List, int, int, List<PixelBox>, int) args) {
  final (bytes, width, height, boxes, size) = args;
  final rgb = img.Image.fromBytes(
      width: width, height: height, bytes: bytes.buffer, bytesOffset: bytes.offsetInBytes, numChannels: 3);
  return [
    for (final b in boxes) _toInput(img.copyCrop(rgb, x: b.x, y: b.y, width: b.w, height: b.h), size).$1,
  ];
}

/// صورة → 224×224 أرقام (RGB بين 0 و255)، ونسبة البكسلات اللي لونها لون ورقة.
(Float32List, double) _toInput(img.Image image, int size) {
  // صورة كبيرة (ضعف حجم الموديل أو أكتر): average بياخد متوسط البكسلات، فبيشيل التشويش والتعرّج
  // اللي بيطلع لما نصغّر صورة كبيرة لـ 224 (نفس INTER_AREA بتطبيق الكمبيوتر).
  final big = min(image.width, image.height) >= 2 * size;
  final resized = img.copyResize(image,
      width: size, height: size, interpolation: big ? img.Interpolation.average : img.Interpolation.linear);
  final out = Float32List(size * size * 3);
  var i = 0;
  var plant = 0;
  for (final p in resized) {
    final r = p.r.toDouble(), g = p.g.toDouble(), b = p.b.toDouble();
    out[i++] = r;
    out[i++] = g;
    out[i++] = b;
    if (isPlantPixel(r, g, b)) plant++;
  }
  return (out, plant / (size * size));
}
