// الجسر بين Dart و Android (android/app/src/main/kotlin/.../MainActivity.kt).

import 'dart:typed_data';

import 'package:flutter/services.dart';

class NativeBridge {
  static const _channel = MethodChannel('plant_doctor/native');

  /// الصورة المنسوخة بالحافظة، أو null.
  static Future<Uint8List?> clipboardImage() => _channel.invokeMethod<Uint8List>('getClipboardImage');

  /// صورة انشاركت للتطبيق وهو مسكّر، أو null. بترجع مرة وحدة بس.
  static Future<Uint8List?> sharedImage() => _channel.invokeMethod<Uint8List>('getSharedImage');

  /// مجلد التطبيق الخاص على الموبايل.
  static Future<String?> filesDir() => _channel.invokeMethod<String>('getFilesDir');

  /// بيتنادى لما تنشارك صورة والتطبيق مفتوح.
  static void onSharedImage(void Function(Uint8List bytes) handler) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method == 'sharedImage' && args is Uint8List) handler(args);
    });
  }
}
