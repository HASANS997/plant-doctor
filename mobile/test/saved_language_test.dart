import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/saved_language.dart';

void main() {
  test('the chosen language is kept for the next start', () async {
    final dir = Directory.systemTemp.createTempSync('pd_lang');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(await SavedLanguage.load(dir: dir.path), isNull); // أول تشغيل
    await SavedLanguage.save('tr', dir: dir.path);
    expect(await SavedLanguage.load(dir: dir.path), 'tr');
    File('${dir.path}/language.txt').writeAsStringSync('xx'); // ملف مش مفهوم
    expect(await SavedLanguage.load(dir: dir.path), isNull);
  });
}
