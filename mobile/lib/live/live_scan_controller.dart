// منطق الفحص المباشر: بياخد إطارات الكاميرا، بيبعت واحد بكل مرة للـ isolate، بينعّم النتائج
// (لتما تضل تنطّ)، وبيقرر شو منقول للمستخدم. الواجهة بتسمع لـ ValueNotifier بس، فالمعاينة ما بتنبني من جديد.

import 'dart:io' show Platform;
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../classifier.dart';
import 'frame_analysis.dart';
import 'live_worker.dart';

/// شو منقول للمستخدم هلق.
enum LiveStatus {
  starting, // الموديل عم يجهز
  scanning, // أول إطارات، لسا ما في نتيجة
  noLeaf, // ما في ورقة بالصورة
  tooDark,
  tooBright,
  moveCloser, // الورقة صغيرة كتير بالصورة
  unsure, // في ورقة بس الموديل مش متأكد
  healthy,
  disease,
}

/// حدود القرار. نفس حد "الثقة منخفضة" بشاشة النتيجة (60%).
const double liveMinConfidence = 0.6;
const double liveDarkLuma = 45;
const double liveOverexposed = 0.3;

/// الورقة لازم تاخد أقل شي هالقد من الضلع الأقصر للصورة.
const double liveMinLeafSide = 0.3;

/// قوة التنعيم: كل إطار جديد بياخد هالنسبة من النتيجة (الباقي من اللي قبل).
const double liveSmoothing = 0.35;

/// أقل وقت بين إطارين للموديل، ليضل الموبايل بارد والواجهة سلسة (~6 إطار بالثانية كحد أقصى).
const Duration liveMinInterval = Duration(milliseconds: 160);

@immutable
class LiveScanState {
  const LiveScanState({
    this.status = LiveStatus.starting,
    this.best,
    this.confidence = 0,
    this.box,
    this.frameAspect = 1,
    this.ms = 0,
  });

  final LiveStatus status;

  /// الصنف الأعلى بعد التنعيم (null إذا ما في ورقة).
  final PlantClass? best;
  final double confidence;

  /// مربع الورقة كنسب من الإطار الواقف، ونسبة عرض الإطار لطوله (لنرسمه فوق المعاينة).
  final NormBox? box;
  final double frameAspect;

  /// وقت آخر إطار جوا الـ isolate (ms).
  final double ms;

  bool get hasResult => status == LiveStatus.healthy || status == LiveStatus.disease;
}

/// قرار الحالة من أرقام إطار واحد والاحتمالات المنعّمة. دالة صافية لتنختبر.
LiveStatus decideLiveStatus({
  required GridScan scan,
  required bool hasLeaf, // في ورقة (من هالإطار أو من إطارات قريبة)
  required double confidence,
  required bool? healthy,
  required double leafSide, // ضلع مربع الورقة الأطول كنسبة من الضلع الأقصر للإطار
}) {
  if (scan.luma < liveDarkLuma) return LiveStatus.tooDark;
  if (scan.overexposed > liveOverexposed) return LiveStatus.tooBright;
  if (!hasLeaf) return LiveStatus.noLeaf;
  if (leafSide < liveMinLeafSide) return LiveStatus.moveCloser;
  if (healthy == null || confidence < liveMinConfidence) return LiveStatus.unsure;
  return healthy ? LiveStatus.healthy : LiveStatus.disease;
}

/// تنعيم الاحتمالات بين الإطارات (متوسط متحرك أُسّي).
class ProbabilitySmoother {
  ProbabilitySmoother({this.alpha = liveSmoothing});

  final double alpha;
  Float64List? _avg;

  Float64List? get value => _avg;

  Float64List add(List<double> probs) {
    final avg = _avg;
    if (avg == null || avg.length != probs.length) {
      return _avg = Float64List.fromList(probs);
    }
    for (var k = 0; k < avg.length; k++) {
      avg[k] = alpha * probs[k] + (1 - alpha) * avg[k];
    }
    return avg;
  }

  void reset() => _avg = null;
}

NormBox lerpBox(NormBox a, NormBox b, double t) => (
      l: a.l + (b.l - a.l) * t,
      t: a.t + (b.t - a.t) * t,
      r: a.r + (b.r - a.r) * t,
      b: a.b + (b.b - a.b) * t,
    );

/// [CameraImage] → إطار بينبعت للـ isolate. null إذا الصيغة مش مدعومة.
CameraFrame? cameraFrameFrom(CameraImage image, int rotation) {
  final p = image.planes;
  if (image.format.group == ImageFormatGroup.bgra8888 && p.isNotEmpty) {
    return CameraFrame.bgra(
        width: image.width, height: image.height, rotation: rotation, bytes: p[0].bytes, rowStride: p[0].bytesPerRow);
  }
  if (image.format.group == ImageFormatGroup.yuv420 && p.length >= 3) {
    return CameraFrame.yuv420(
      width: image.width,
      height: image.height,
      rotation: rotation,
      y: p[0].bytes,
      u: p[1].bytes,
      v: p[2].bytes,
      yRowStride: p[0].bytesPerRow,
      uvRowStride: p[1].bytesPerRow,
      uvPixelStride: p[1].bytesPerPixel ?? 1,
    );
  }
  return null;
}

/// صيغة الصورة اللي منطلبها من الكاميرا.
ImageFormatGroup get liveImageFormat => Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.yuv420;

class LiveScanController extends ValueNotifier<LiveScanState> {
  LiveScanController({required this.classes, required this.leafThreshold}) : super(const LiveScanState());

  final List<PlantClass> classes;
  final double? leafThreshold;

  LiveWorker? _worker;
  bool _busy = false;
  bool _paused = false;
  bool _disposed = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  final _smoother = ProbabilitySmoother();
  NormBox? _box;
  int _missed = 0; // كم إطار ورا بعض بلا ورقة

  static Future<LiveScanController> create(Classifier classifier) async {
    final c = LiveScanController(classes: classifier.classes, leafThreshold: classifier.leafThreshold);
    final model = await rootBundle.load(Classifier.modelAsset);
    final worker = await LiveWorker.spawn(model.buffer.asUint8List(model.offsetInBytes, model.lengthInBytes), c.classes.length);
    if (c._disposed) {
      worker.dispose();
    } else {
      c._worker = worker;
      c.value = const LiveScanState(status: LiveStatus.scanning);
    }
    return c;
  }

  /// بيوقف تحليل الإطارات (مثلاً وقت التصوير)، وبيرجع بـ [resume].
  void pause() => _paused = true;

  void resume() {
    _paused = false;
    _last = DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// بيتنادى مع كل إطار من الكاميرا. أغلب الإطارات بتنرمى: واحد بس بكل مرة، وأقل شي [liveMinInterval] بيناتهم.
  void onImage(CameraImage image, int rotation) {
    final worker = _worker;
    if (worker == null || _busy || _paused || _disposed) return;
    final now = DateTime.now();
    if (now.difference(_last) < liveMinInterval) return;
    final frame = cameraFrameFrom(image, rotation);
    if (frame == null) return;
    _busy = true;
    _last = now;
    worker.analyze(frame).then((r) => _apply(r, frame)).catchError((Object e) {
      debugPrint('Live frame failed: $e');
    }).whenComplete(() => _busy = false);
  }

  void _apply(LiveFrameResult r, CameraFrame frame) {
    if (_disposed || _paused) return;
    final aspect = frame.uprightWidth / frame.uprightHeight;
    final probs = r.probs;
    final threshold = leafThreshold;
    final leafy = probs != null &&
        r.cropPlantRatio >= minPlantRatio &&
        (r.leafScore == null || threshold == null || r.leafScore! >= threshold);

    final leaf = r.scan.leaf;
    if (leafy && leaf != null) {
      _missed = 0;
      final prev = _box;
      _box = prev == null ? leaf : lerpBox(prev, leaf, 0.5);
      _smoother.add(probs);
    } else if (++_missed >= 3) {
      // بعد 3 إطارات بلا ورقة: منبلّش من جديد، لتما النتيجة القديمة "تلزق" على ورقة تانية
      _box = null;
      _smoother.reset();
    }

    final avg = _smoother.value;
    PlantClass? best;
    var conf = 0.0;
    if (avg != null) {
      var k = 0;
      for (var i = 1; i < avg.length; i++) {
        if (avg[i] > avg[k]) k = i;
      }
      best = classes[k];
      conf = avg[k];
    }
    final box = _box;
    final side = box == null
        ? 0.0
        : max((box.r - box.l) * frame.uprightWidth, (box.b - box.t) * frame.uprightHeight) /
            min(frame.uprightWidth, frame.uprightHeight);
    final status = decideLiveStatus(
      scan: r.scan,
      hasLeaf: avg != null && box != null,
      confidence: conf,
      healthy: best?.healthy,
      leafSide: side,
    );
    value = LiveScanState(
      status: status,
      best: status == LiveStatus.noLeaf ? null : best,
      confidence: conf,
      box: status == LiveStatus.noLeaf ? null : box,
      frameAspect: aspect,
      ms: r.ms,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _worker?.dispose();
    _worker = null;
    super.dispose();
  }
}
