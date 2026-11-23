// isolate منفصل للكاميرا المباشرة: عنده نسخة موديل خاصة فيه، وبيعمل كل شي تقيل (قراءة البكسلات،
// مربع الورقة، والموديل) بعيد عن الواجهة. الواجهة بتبعتله إطار وبتستنى النتيجة، إطار واحد بكل مرة.

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'frame_analysis.dart';

/// نتيجة إطار واحد.
class LiveFrameResult {
  const LiveFrameResult({
    required this.scan,
    required this.ms,
    this.crop,
    this.probs,
    this.leafScore,
    this.cropPlantRatio = 0,
  });

  final GridScan scan;

  /// المربع اللي انبعت للموديل، واحتمالات الأصناف (null إذا ما في ورقة كفاية، فما اشتغل الموديل).
  final NormBox? crop;
  final Float32List? probs;
  final double? leafScore;
  final double cropPlantRatio;

  /// وقت الإطار كامل جوا الـ isolate (ms).
  final double ms;
}

class LiveWorker {
  LiveWorker._(this._isolate, this._responses);

  final Isolate _isolate;
  final ReceivePort _responses;
  SendPort? _commands;

  /// الرد اللي منستناه هلق (أول شي الـ SendPort، بعدين "جاهز"، بعدين نتيجة كل إطار).
  Completer<dynamic>? _pending;
  bool _closed = false;

  /// [classCount]: كم صنف (الموديل ممكن يطلّع واحد زيادة: فاحص الأوراق).
  static Future<LiveWorker> spawn(Uint8List modelBytes, int classCount) async {
    final responses = ReceivePort();
    final worker = LiveWorker._(
      await Isolate.spawn(
        _main,
        (responses.sendPort, TransferableTypedData.fromList([modelBytes]), classCount),
        debugName: 'live-scan',
      ),
      responses,
    );
    final ready = worker._expect();
    responses.listen(worker._onMessage);
    final port = await ready;
    if (port is! SendPort) {
      worker.dispose();
      throw StateError('Live worker did not start');
    }
    worker._commands = port;
    final ok = await worker._expect();
    if (ok is String) {
      worker.dispose();
      throw StateError('Live model failed: $ok');
    }
    return worker;
  }

  Future<dynamic> _expect() => (_pending = Completer<dynamic>()).future;

  void _onMessage(dynamic m) {
    final p = _pending;
    _pending = null;
    if (p != null && !p.isCompleted) p.complete(m);
  }

  /// بيحلّل إطار. لازم تستنى النتيجة قبل ما تبعت التاني.
  Future<LiveFrameResult> analyze(CameraFrame frame) async {
    final commands = _commands;
    if (_closed || commands == null) throw StateError('Live worker closed');
    final reply = _expect();
    commands.send(frame);
    final r = await reply;
    if (r is String) throw StateError(r);
    return r as LiveFrameResult;
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _commands?.send(null);
    _responses.close();
    final p = _pending;
    _pending = null;
    if (p != null && !p.isCompleted) p.complete('Live worker closed');
    // إذا علقت شي، منقتله بعد شوي
    Future<void>.delayed(const Duration(seconds: 1), () => _isolate.kill(priority: Isolate.immediate));
  }
}

void _main((SendPort, TransferableTypedData, int) args) {
  final (out, model, classCount) = args;
  final commands = ReceivePort();
  // الـ SendPort تبع الأوامر بالأول، بعدين "جاهز" أو رسالة خطأ
  out.send(commands.sendPort);

  final Interpreter interpreter;
  final int inputSize, outputSize;
  try {
    interpreter = Interpreter.fromBuffer(model.materialize().asUint8List(), options: InterpreterOptions()..threads = 2);
    interpreter.allocateTensors();
    final input = interpreter.getInputTensor(0);
    inputSize = input.shape[1];
    outputSize = interpreter.getOutputTensor(0).shape.last;
    if (input.numBytes() != inputSize * inputSize * 3 * 4) {
      throw StateError('Expected a float32 [1, $inputSize, $inputSize, 3] input');
    }
  } catch (e) {
    out.send('$e');
    commands.close();
    return;
  }
  out.send(true);

  commands.listen((msg) {
    if (msg is! CameraFrame) {
      interpreter.close();
      commands.close();
      return;
    }
    try {
      out.send(_analyze(msg, interpreter, inputSize, outputSize, classCount));
    } catch (e) {
      out.send('$e');
    }
  });
}

LiveFrameResult _analyze(CameraFrame frame, Interpreter interpreter, int inputSize, int outputSize, int classCount) {
  final watch = Stopwatch()..start();
  final sampler = FrameSampler(frame);
  final scan = scanGrid(sampler);
  final leaf = scan.leaf;
  if (leaf == null) return LiveFrameResult(scan: scan, ms: watch.elapsedMicroseconds / 1000);

  final crop = squareAround(leaf, frame.uprightWidth, frame.uprightHeight);
  final (pixels, cropPlant) = cropToInput(sampler, crop, inputSize);
  interpreter.getInputTensor(0).data = pixels.buffer.asUint8List();
  interpreter.invoke();
  final bytes = ByteData.sublistView(interpreter.getOutputTensor(0).data);
  final probs = Float32List(classCount);
  for (var k = 0; k < classCount; k++) {
    probs[k] = bytes.getFloat32(k * 4, Endian.host);
  }
  return LiveFrameResult(
    scan: scan,
    crop: crop,
    probs: probs,
    leafScore: outputSize > classCount ? bytes.getFloat32(classCount * 4, Endian.host) : null,
    cropPlantRatio: cropPlant,
    ms: watch.elapsedMicroseconds / 1000,
  );
}
