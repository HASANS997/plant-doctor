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

  /// إشعارات التذكيرات: الخطة الجديدة بتحل محل القديمة (قائمة فاضية = ولا إشعار).
  static Future<void> scheduleCareNotifications(List<Map<String, Object>> plan, String channelName) =>
      _channel.invokeMethod<bool>('scheduleCareNotifications', {'plan': plan, 'channel': channelName});

  /// إذن الإشعارات (Android 13+ بيسأل المستخدم). true = مسموح.
  static Future<bool> requestNotificationPermission() async =>
      await _channel.invokeMethod<bool>('requestNotificationPermission') ?? false;

  /// بيفتح رابط بالمتصفح. false = ما انفتح.
  static Future<bool> openUrl(String url) async {
    try {
      return await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// بيمسح ملصق QR. بيرجّع النص، أو null إذا لغى. بيرمي خطأ إذا الماسح مش موجود عالتلفون.
  static Future<String?> scanQr() => _channel.invokeMethod<String>('scanQr');

  /// بيفتح شاشة الطباعة لصفحات A4 (PNG)، وفيها "حفظ كـ PDF".
  static Future<void> printPages(String name, List<Uint8List> pages) =>
      _channel.invokeMethod<bool>('printPages', {'name': name, 'pages': pages});

  /// بيتنادى لما تنشارك صورة والتطبيق مفتوح.
  static void onSharedImage(void Function(Uint8List bytes) handler) {
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments;
      if (call.method == 'sharedImage' && args is Uint8List) handler(args);
    });
  }
}
