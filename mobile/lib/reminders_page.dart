// شاشة تذكيرات العناية، ونافذة "حط تذكير" اللي بتنفتح من النتيجة أو الحديقة أو الشاشة الرئيسية.

import 'package:flutter/material.dart';

import 'app_services.dart';
import 'care_notifications.dart';
import 'data/database.dart';
import 'reminders.dart';
import 'strings.dart';
import 'theme.dart';
import 'widgets.dart';

const _typeIcons = {
  ReminderType.watering: Icons.water_drop_outlined,
  ReminderType.fertilizing: Icons.grass,
  ReminderType.treatment: Icons.healing_outlined,
  ReminderType.reScan: Icons.search,
};

const _repeatChoices = [1, 2, 3, 7, 14, 30];

String everyLabel(int? days, String lang) => days == null
    ? tr(lang, 'once')
    : days == 1 ? tr(lang, 'everyDay') : tr(lang, 'everyNDays').replaceAll('{n}', '$days');

String dueLabel(Reminder r, String lang, DateTime now) {
  final d = r.daysLeft(now);
  if (d < 0) return tr(lang, 'overdue');
  if (d == 0) return tr(lang, 'dueToday');
  if (d == 1) return tr(lang, 'dueTomorrow');
  return tr(lang, 'dueInDays').replaceAll('{n}', '$d');
}

/// "حط تذكير": نوع العناية وكل قديش. بترجع true إذا انحفظ.
Future<bool> showReminderSheet(
  BuildContext context, {
  required PlantDoctorDb data,
  required AppServices services,
  required String lang,
  String? plantId,
  ReminderType suggested = ReminderType.watering,
}) async {
  var type = suggested;
  var every = defaultEveryDays(suggested);
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) {
        final theme = Theme.of(context);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(lang, 'scheduleReminder'), style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  services.plantLabel(plantId, lang),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final rt in ReminderType.values)
                      ChoiceChip(
                        avatar: Icon(_typeIcons[rt], size: 18),
                        label: Text(tr(lang, reminderTypeKey[rt]!)),
                        selected: type == rt,
                        onSelected: (_) => setSheet(() => type = rt),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(tr(lang, 'reminderRepeat'), style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final d in _repeatChoices)
                      ChoiceChip(
                        label: Text(everyLabel(d, lang)),
                        selected: every == d,
                        onSelected: (_) => setSheet(() => every = d),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  tr(lang, 'remindersInApp'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.alarm_add),
                    label: Text(tr(lang, 'save')),
                    onPressed: () async {
                      try {
                        data.reminders.insert(Reminder(
                          id: newId(),
                          plantId: plantId,
                          title: tr(lang, reminderTypeKey[type]!),
                          type: type,
                          scheduledAt: dateOnly(clockNow()).add(Duration(days: every)),
                          repeatRule: everyDaysRule(every),
                        ));
                      } catch (e) {
                        debugPrint('Saving reminder failed: $e');
                        if (context.mounted) Navigator.pop(context, false);
                        return;
                      }
                      if (context.mounted) Navigator.pop(context, true);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(lang, 'reminderSaved'))));
  }
  return saved == true;
}

/// سطر تذكير واحد، مع زر "خلصت".
class ReminderTile extends StatelessWidget {
  const ReminderTile({
    super.key,
    required this.reminder,
    required this.services,
    required this.lang,
    required this.onDone,
  });

  final Reminder reminder;
  final AppServices services;
  final String lang;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = clockNow();
    final left = reminder.daysLeft(now);
    final dueColor = left < 0
        ? scheme.error
        : (left == 0 ? StatusColors.disease(theme.brightness) : scheme.onSurfaceVariant);
    final plant = services.plantLabel(reminder.plantId, lang);
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
        leading: CircleAvatar(
          backgroundColor: scheme.primaryContainer,
          child: Icon(_typeIcons[reminder.type], color: scheme.onPrimaryContainer),
        ),
        title: Text('${reminder.title} · $plant',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
        subtitle: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: dueLabel(reminder, lang, now), style: TextStyle(color: dueColor, fontWeight: FontWeight.w700)),
            TextSpan(text: '  ·  ${everyLabel(reminder.everyDays, lang)}'),
          ]),
        ),
        trailing: left <= 0
            ? FilledButton.tonal(
                onPressed: onDone,
                style: FilledButton.styleFrom(minimumSize: const Size(0, 36)),
                child: Text(tr(lang, 'markDone')),
              )
            : IconButton(icon: const Icon(Icons.check_circle_outline), tooltip: tr(lang, 'markDone'), onPressed: onDone),
      ),
    );
  }
}

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key, required this.data, required this.services, required this.lang});

  final PlantDoctorDb data;
  final AppServices services;
  final String lang;

  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  String t(String key) => tr(widget.lang, key);

  Future<void> _add() async {
    if (await showReminderSheet(context, data: widget.data, services: widget.services, lang: widget.lang)) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    WidgetsBinding.instance.addPostFrameCallback((_) => CareNotifications.sync(widget.data, widget.lang));
    final items = [for (final r in widget.data.reminders.all()) if (r.isEnabled) r];
    return Scaffold(
      appBar: AppBar(title: Text(t('reminders')), actions: [NotificationBell(data: widget.data, lang: widget.lang)]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.alarm_add),
        label: Text(t('addReminder')),
      ),
      body: items.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.notifications_none, size: 64, color: scheme.primary),
                    const SizedBox(height: 12),
                    Text(t('remindersEmpty'), textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            )
          : ListView(
              padding: padBottom(context, const EdgeInsets.fromLTRB(16, 8, 16, 96)),
              children: [
                for (final r in List.of(items))
                  Dismissible(
                    key: ValueKey(r.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(24)),
                      alignment: AlignmentDirectional.centerEnd,
                      padding: const EdgeInsetsDirectional.only(end: 24),
                      child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
                    ),
                    onDismissed: (_) {
                      widget.data.reminders.delete(r.id);
                      setState(() {});
                    },
                    child: ReminderTile(
                      reminder: r,
                      services: widget.services,
                      lang: widget.lang,
                      onDone: () {
                        widget.data.reminders.markDone(r);
                        setState(() {});
                      },
                    ),
                  ),
                const SizedBox(height: 8),
                Text(t('remindersInApp'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
    );
  }
}
