import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/care_notifications.dart';
import 'package:plant_doctor/reminders.dart';

Reminder rem(String id, DateTime at, {bool enabled = true}) =>
    Reminder(id: id, title: id, type: ReminderType.watering, scheduledAt: at, isEnabled: enabled);

void main() {
  final now = DateTime(2026, 12, 6, 14, 30); // بعد الساعة 9

  test('one notice per day with due or overdue tasks', () {
    final plan = CareNotifications.planFor([
      rem('today', DateTime(2026, 12, 6)),
      rem('in3', DateTime(2026, 12, 9)),
      rem('off', DateTime(2026, 12, 7), enabled: false),
    ], now);
    // اليوم: بعد شوي (الساعة 9 فاتت)
    expect(plan.first.day, DateTime(2026, 12, 6));
    expect(plan.first.at.isAfter(now), isTrue);
    expect(plan.first.at.difference(now).inMinutes, lessThan(1));
    expect(plan.first.items.map((r) => r.id), ['today']);
    // بكرة: 'today' صار متأخر، و 'off' موقّف فما بيطلع
    final tomorrow = plan.firstWhere((n) => n.day == DateTime(2026, 12, 7));
    expect(tomorrow.at, DateTime(2026, 12, 7, 9));
    expect(tomorrow.items.map((r) => r.id), ['today']);
    final d9 = plan.firstWhere((n) => n.day == DateTime(2026, 12, 9));
    expect(d9.items.map((r) => r.id).toSet(), {'today', 'in3'});
  });

  test('overdue tasks stop after a week and nothing beyond 14 days', () {
    final plan = CareNotifications.planFor([rem('old', DateTime(2026, 12, 1))], now);
    // متأخر 5 أيام: بيضل يومين كمان بس (لحد 6 أيام تأخير)
    expect(plan.map((n) => n.day), [DateTime(2026, 12, 6), DateTime(2026, 12, 7)]);
    expect(CareNotifications.planFor([rem('far', DateTime(2027, 1, 30))], now), isEmpty);
  });

  test('before 9 AM today notice is at 9', () {
    final plan = CareNotifications.planFor([rem('a', DateTime(2026, 12, 6))], DateTime(2026, 12, 6, 7));
    expect(plan.first.at, DateTime(2026, 12, 6, 9));
  });
}
