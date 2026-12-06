// إشعارات تذكيرات العناية: زر الجرس بيشغّلها ويوقّفها (الإعداد محفوظ بملف صغير بمجلد التطبيق).
// الخطة: إشعار واحد بكل يوم فيه مهام (الساعة 9 الصبح) للأسبوعين الجايين، فيه المهام اللي
// موعدها هاليوم أو متأخرة (لأسبوع). Android بيطلّعها حتى لو التطبيق مسكّر (CareNotifier.kt).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'data/database.dart';
import 'native.dart';
import 'plant_names.dart';
import 'reminders.dart';
import 'strings.dart';

/// إشعار يوم واحد.
class DayNotice {
  DayNotice(this.day, this.at, this.items);

  final DateTime day; // اليوم (بدون ساعة)
  final DateTime at; // وقت الإشعار
  final List<Reminder> items;
}

class CareNotifications {
  CareNotifications._();

  /// الساعة اللي بيطلع فيها الإشعار.
  static const hour = 9;

  /// كم يوم لقدّام منحط إشعارات.
  static const days = 14;

  /// المتأخرة منذكّر فيها لهالقد أيام بس.
  static const overdueDays = 7;

  static final enabled = ValueNotifier<bool>(false);
  static File? _file;
  static String? _lastSig;

  /// بيقرأ الإعداد المحفوظ. بيتنادى مرة وقت فتح التطبيق.
  static Future<void> init() async {
    try {
      final base = await NativeBridge.filesDir();
      if (base == null) return;
      _file = File('$base/notifications.json');
      if (_file!.existsSync()) {
        final m = jsonDecode(_file!.readAsStringSync());
        enabled.value = m is Map && m['enabled'] == true;
      }
    } catch (e) {
      debugPrint('Notification settings read failed: $e');
    }
  }

  /// زر الجرس. بيرجّع النص اللي بيبيّن للمستخدم.
  static Future<String> toggle(PlantDoctorDb? data, String lang) async {
    final on = !enabled.value;
    if (on && !await NativeBridge.requestNotificationPermission()) return tr(lang, 'notifDenied');
    enabled.value = on;
    try {
      _file?.writeAsStringSync(jsonEncode({'enabled': on}));
    } catch (e) {
      debugPrint('Notification settings write failed: $e');
    }
    await sync(data, lang);
    return tr(lang, on ? 'notifEnabled' : 'notifDisabled');
  }

  /// بيحسب الخطة من التذكيرات وبيبعتها لـ Android إذا تغيّرت.
  /// بيتنادى بعد أي تغيير (رجعة لشاشة البداية، رجعة التطبيق من الخلفية، تبديل اللغة).
  static Future<void> sync(PlantDoctorDb? data, String lang) async {
    if (_file == null) return; // مش على موبايل (اختبارات) أو لسا ما خلص init
    final plan = <Map<String, Object>>[];
    if (enabled.value && data != null) {
      final notices = planFor(data.reminders.all(), DateTime.now());
      for (final n in notices) {
        plan.add({
          'day': _dayKey(n.day),
          'at': n.at.millisecondsSinceEpoch,
          'title': n.items.length == 1
              ? tr(lang, 'notifTitleOne')
              : tr(lang, 'notifTitle').replaceAll('{n}', '${n.items.length}'),
          'body': [
            for (final r in n.items)
              [
                if (r.daysLeft(n.day) < 0) '⚠️',
                tr(lang, reminderTypeKey[r.type]!),
                if (r.plantId != null && data.plants.get(r.plantId!) != null) '· ${PlantNames.title(data.plants.get(r.plantId!)!, lang)}',
              ].join(' '),
          ].join('\n'),
        });
      }
    }
    final sig = jsonEncode(plan);
    if (sig == _lastSig) return;
    try {
      await NativeBridge.scheduleCareNotifications(plan, tr(lang, 'reminders'));
      _lastSig = sig;
    } catch (e) {
      debugPrint('Scheduling notifications failed: $e');
    }
  }

  /// الخطة (بدون Android، فبتنفحص بالاختبارات): لكل يوم من اليوم لـ [days] يوم،
  /// المهام المفعّلة اللي موعدها هاليوم أو متأخرة بأقل من [overdueDays] أيام.
  /// إشعار اليوم: الساعة [hour]، أو بعد شوي إذا الساعة فاتت (Android بيطلّعه مرة وحدة باليوم).
  static List<DayNotice> planFor(List<Reminder> reminders, DateTime now) {
    final today = dateOnly(now);
    final out = <DayNotice>[];
    for (var d = 0; d < days; d++) {
      final day = today.add(Duration(days: d));
      final items = [
        for (final r in reminders)
          if (r.isEnabled && r.daysLeft(day) <= 0 && r.daysLeft(day) > -overdueDays) r,
      ];
      if (items.isEmpty) continue;
      var at = DateTime(day.year, day.month, day.day, hour);
      if (d == 0 && at.isBefore(now)) at = now.add(const Duration(seconds: 5));
      out.add(DayNotice(day, at, items));
    }
    return out;
  }

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// زر الجرس (شاشة البداية وشاشة التذكيرات).
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key, required this.data, required this.lang});

  final PlantDoctorDb? data;
  final String lang;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CareNotifications.enabled,
      builder: (context, on, _) => IconButton(
        icon: Icon(on ? Icons.notifications_active : Icons.notifications_off_outlined),
        color: on ? Theme.of(context).colorScheme.primary : null,
        tooltip: tr(lang, on ? 'notifOn' : 'notifOff'),
        onPressed: data == null
            ? null
            : () async {
                final messenger = ScaffoldMessenger.of(context);
                final msg = await CareNotifications.toggle(data, lang);
                messenger
                  ..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(content: Text(msg)));
              },
      ),
    );
  }
}
