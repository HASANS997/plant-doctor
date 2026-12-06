// تذكيرات العناية (سقاية، تسميد، علاج، فحص): بالداتابيز المشتركة (data/database.dart).
// بتطلع عالشاشة الرئيسية، وكإشعارات من النظام إذا زر الجرس مفعّل (care_notifications.dart).

import 'data/entities.dart';

export 'data/entities.dart' show Reminder, ReminderType, dateOnly, everyDaysRule;

/// مفتاح النص لكل نوع.
const reminderTypeKey = {
  ReminderType.watering: 'reminderWater',
  ReminderType.fertilizing: 'reminderFertilize',
  ReminderType.treatment: 'reminderTreat',
  ReminderType.reScan: 'reminderCheck',
};

/// كل قديش بالأيام، افتراضياً لكل نوع.
int defaultEveryDays(ReminderType type) => switch (type) {
      ReminderType.watering => 3,
      ReminderType.fertilizing => 14,
      ReminderType.treatment => 7,
      ReminderType.reScan => 7,
    };
