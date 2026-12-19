// آخر لغة اختارها المستخدم: ملف صغير بمجلد التطبيق، بينقرأ قبل شاشة البداية.

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'native.dart';
import 'strings.dart';

class SavedLanguage {
  SavedLanguage._();

  static File _file(String base) => File('$base/language.txt');

  /// اللغة المحفوظة، أو null (أول تشغيل، أو الملف مش مقروء).
  static Future<String?> load({String? dir}) async {
    try {
      final base = dir ?? await NativeBridge.filesDir();
      if (base == null) return null;
      final f = _file(base);
      final lang = f.existsSync() ? f.readAsStringSync().trim() : null;
      return supportedLangs.contains(lang) ? lang : null;
    } catch (e) {
      debugPrint('Saved language read failed: $e');
      return null;
    }
  }

  static Future<void> save(String lang, {String? dir}) async {
    try {
      final base = dir ?? await NativeBridge.filesDir();
      if (base != null) _file(base).writeAsStringSync(lang);
    } catch (e) {
      debugPrint('Saved language write failed: $e');
    }
  }
}
