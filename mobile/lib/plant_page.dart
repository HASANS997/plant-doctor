// صفحة نبتة وحدة: معلوماتها، صحتها مع الوقت، التقدّم (مع مقارنة صورتين)، خطط العلاج ومهامها،
// الفحوصات والتذكيرات.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'app_services.dart';
import 'data/database.dart';
import 'field_page.dart';
import 'history_page.dart';
import 'plant_actions.dart';
import 'plant_names.dart';
import 'reminders_page.dart';
import 'strings.dart';
import 'theme.dart';

/// نقطة على خط التقدّم: سجل تقدّم أو فحص.
typedef TimelineEntry = ({DateTime date, String? imagePath, double? health, String? scanId, String? progressId});

/// سجلات التقدّم والفحوصات بترتيب الوقت (الفحص اللي انضاف للتقدّم بيطلع مرة وحدة).
List<TimelineEntry> plantTimeline(PlantDoctorDb data, String plantId) {
  final progress = data.progress.forPlant(plantId);
  final linked = {for (final p in progress) p.scanId};
  return [
    for (final p in progress)
      (date: p.recordDate, imagePath: p.imagePath, health: p.healthScore, scanId: p.scanId, progressId: p.id),
    for (final s in data.scans.forPlant(plantId))
      if (!linked.contains(s.id) && s.status != ScanStatus.uncertain)
        (date: s.scanDate, imagePath: s.imagePath, health: s.healthScore, scanId: s.id, progressId: null),
  ]..sort((a, b) => a.date.compareTo(b.date));
}

class PlantPage extends StatefulWidget {
  const PlantPage({super.key, required this.services, required this.plantId, required this.lang});

  final AppServices services;
  final String plantId;
  final String lang;

  @override
  State<PlantPage> createState() => _PlantPageState();
}

class _PlantPageState extends State<PlantPage> {
  final _picker = ImagePicker();

  String t(String key) => tr(widget.lang, key);
  PlantDoctorDb get _data => widget.services.data!;

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _edit(Plant p) async {
    if (await editPlantSheet(context, data: _data, plant: p, lang: widget.lang) != null) _refresh();
  }

  Future<void> _delete(Plant p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(t('deletePlantConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('delete'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (runData(context, widget.lang, () => _data.plants.delete(p.id))) {
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _addPhoto(ImageSource source) async {
    final picked = await _picker.pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 95);
    final bytes = await picked?.readAsBytes();
    if (bytes == null || !mounted) return;
    // صورة مربعة صغيرة متل صور الفحوصات
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return;
    final side = math.min(decoded.width, decoded.height);
    final square = img.copyResizeCropSquare(decoded, size: math.min(side, 384));
    guardData(context, widget.lang, () => _data.progress.addPhoto(widget.plantId, img.encodeJpg(square, quality: 85)));
    _refresh();
  }

  void _openScan(Scan s) async {
    final preds = predictionsOf(s, widget.services.classesById);
    if (preds.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ScanDetailPage(
            scan: s,
            predictions: preds,
            data: _data,
            info: widget.services.info,
            lang: widget.lang,
            onRescan: widget.services.rescan),
      ),
    );
    _refresh();
  }

  void _progressMenu(TimelineEntry e) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (e.imagePath != null)
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: Text(t('usePlantPhoto')),
                onTap: () {
                  Navigator.pop(ctx);
                  final p = _data.plants.get(widget.plantId);
                  if (p != null) guardData(context, widget.lang, () => _data.plants.update(p..imagePath = e.imagePath));
                  _refresh();
                },
              ),
            if (e.progressId != null)
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text(t('delete')),
                onTap: () {
                  Navigator.pop(ctx);
                  guardData(context, widget.lang, () => _data.progress.delete(e.progressId!));
                  _refresh();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final plant = _data.plants.get(widget.plantId);
    if (plant == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Text(t('historyEmpty'))));
    }
    final lang = widget.lang;
    final timeline = plantTimeline(_data, plant.id);
    final trend = _data.stats.plantTrend(plant.id);
    final treatments = _data.treatments.forPlant(plant.id);
    final scans = _data.scans.forPlant(plant.id);
    final reminders = [
      for (final r in _data.reminders.forPlant(plant.id))
        if (r.isEnabled) r
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(PlantNames.title(plant, widget.lang)),
        actions: [
          IconButton(
            icon: Icon(plant.isFavorite ? Icons.star : Icons.star_border),
            tooltip: t('favorite'),
            onPressed: () {
              guardData(context, lang, () => _data.plants.update(plant..isFavorite = !plant.isFavorite));
              _refresh();
            },
          ),
          IconButton(
            icon: const Icon(Icons.qr_code_2),
            tooltip: t('printLabels'),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute<void>(builder: (_) => LabelsPage(data: _data, lang: lang, only: [plant]))),
          ),
          IconButton(icon: const Icon(Icons.edit_outlined), tooltip: t('editPlant'), onPressed: () => _edit(plant)),
          IconButton(
              icon: const Icon(Icons.delete_outline), tooltip: t('deletePlant'), onPressed: () => _delete(plant)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Glass(
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: StoredImage(data: _data, path: _data.plants.displayImage(plant), width: 84, height: 84),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          [widget.services.plantName(plant.species, lang), if (plant.variety != null) plant.variety!]
                              .join(' · '),
                          style: theme.textTheme.titleMedium),
                      if (plant.fieldCode != null)
                        Text('▦ ${plant.fieldCode}',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800)),
                      if (plant.location != null)
                        Text('📍 ${plant.location}',
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                      Text(t('scansCount').replaceAll('{n}', '${scans.length}'),
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      if (plant.notes != null) ...[
                        const SizedBox(height: 4),
                        Text(plant.notes!,
                            maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // التشخيص المؤكّد: الحالة الرسمية للشجرة (المزارع أكّدها)، مش بس آخر فحص
          _ConfirmedCard(
            plant: plant,
            services: widget.services,
            lastScan: scans.where((s) => s.status != ScanStatus.uncertain).firstOrNull,
            lang: lang,
            onChanged: _refresh,
          ),

          // الصحة مع الوقت
          if (trend.length > 1) ...[
            SectionTitle(t('healthTrend')),
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: SizedBox(height: 120, child: HealthChart(points: [for (final d in trend) d.avgHealth])),
              ),
            ),
          ],

          // التقدّم
          SectionTitle(
            t('progress'),
            action: timeline.length >= 2 ? t('compare') : null,
            onAction: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => CompareProgressPage(data: _data, entries: timeline, lang: lang)),
            ),
          ),
          if (timeline.isEmpty)
            Text(t('progressEmpty'), style: TextStyle(color: scheme.onSurfaceVariant))
          else
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: timeline.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, i) {
                  final e = timeline[timeline.length - 1 - i]; // الأحدث أول
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onLongPress: () => _progressMenu(e),
                    onTap: e.scanId == null
                        ? () => _progressMenu(e)
                        : () {
                            final s = _data.scans.get(e.scanId!);
                            if (s != null) _openScan(s);
                          },
                    child: SizedBox(
                      width: 104,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: StoredImage(data: _data, path: e.imagePath, width: 104, height: 104),
                          ),
                          const SizedBox(height: 4),
                          Text(formatTime(e.date).split('  ').first, style: theme.textTheme.labelSmall),
                          if (e.health != null)
                            Text(t('healthScore').replaceAll('{n}', e.health!.round().toString()),
                                style: theme.textTheme.labelSmall
                                    ?.copyWith(color: healthColor(e.health!, theme.brightness))),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.photo_camera_outlined, size: 18),
                label: Text(t('addProgressPhoto')),
                onPressed: () => _addPhoto(ImageSource.camera),
              ),
              ActionChip(
                avatar: const Icon(Icons.photo_library_outlined, size: 18),
                label: Text(t('gallery')),
                onPressed: () => _addPhoto(ImageSource.gallery),
              ),
            ],
          ),

          // خطط العلاج
          SectionTitle(t('treatmentPlans')),
          if (treatments.isEmpty)
            Text(t('noTreatments'), style: TextStyle(color: scheme.onSurfaceVariant))
          else
            for (final plan in treatments)
              TreatmentPlanCard(data: _data, treatment: plan, lang: lang, onChanged: _refresh),

          // الفحوصات
          SectionTitle(t('scans')),
          for (final s in scans.take(20))
            Card(
              child: ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: StoredImage(data: _data, path: s.imagePath, width: 48, height: 48, iconSize: 20),
                ),
                title: Text(widget.services.classesById[s.diseaseName]?.label(lang) ?? s.diseaseName),
                subtitle: Text('${formatTime(s.scanDate)}  ·  ${t(scanStatusKey[s.status]!)}'),
                onTap: () => _openScan(s),
              ),
            ),

          // التذكيرات
          SectionTitle(t('reminders'), action: t('addReminder'), onAction: () async {
            await showReminderSheet(context,
                data: _data,
                services: widget.services,
                lang: lang,
                plantId: plant.id,
                suggested: ReminderType.watering);
            _refresh();
          }),
          for (final r in reminders)
            ReminderTile(
              reminder: r,
              services: widget.services,
              lang: lang,
              onDone: () {
                guardData(context, lang, () => _data.reminders.markDone(r));
                _refresh();
              },
            ),
        ],
      ),
    );
  }
}

class _ConfirmedCard extends StatelessWidget {
  const _ConfirmedCard(
      {required this.plant,
      required this.services,
      required this.lastScan,
      required this.lang,
      required this.onChanged});

  final Plant plant;
  final AppServices services;
  final Scan? lastScan;
  final String lang;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final confirmed = plant.confirmedClass;
    final cls = confirmed == null ? null : services.classesById[confirmed];
    final healthy = confirmed != null && isHealthyClass(confirmed);
    final color = confirmed == null
        ? theme.colorScheme.outline
        : (healthy ? StatusColors.healthy(theme.brightness) : StatusColors.disease(theme.brightness));
    final lastName = lastScan == null
        ? null
        : (services.classesById[lastScan!.diseaseName]?.diseaseName(lang) ?? lastScan!.diseaseName);
    return Card(
      child: ListTile(
        leading: Icon(confirmed == null ? Icons.help_outline : Icons.verified, color: color),
        title: Text(confirmed == null
            ? tr(lang, 'notConfirmed')
            : '${tr(lang, 'confirmedDx')}: ${cls?.diseaseName(lang) ?? confirmed}'),
        subtitle: Text([
          if (plant.confirmedAt != null) formatTime(plant.confirmedAt!).split('  ').first,
          if (lastName != null) tr(lang, 'lastScanSays').replaceAll('{d}', lastName),
        ].join('  ·  ')),
        trailing: TextButton(
          onPressed: () async {
            if (await confirmDiagnosisSheet(context,
                data: services.data!,
                plant: plant,
                classes: services.classifier.classes,
                lang: lang,
                suggested: lastScan?.diseaseName)) {
              onChanged();
            }
          },
          child: Text(tr(lang, 'confirmDx')),
        ),
      ),
    );
  }
}

Color healthColor(double health, Brightness b) =>
    health >= 70 ? StatusColors.healthy(b) : (health >= 30 ? StatusColors.warning(b) : StatusColors.disease(b));

/// خط بسيط لعلامة الصحة (0–100) مع الوقت.
class HealthChart extends StatelessWidget {
  const HealthChart({super.key, required this.points});

  final List<double> points;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CustomPaint(
      painter: _HealthPainter(points, theme.colorScheme.primary, theme.colorScheme.outlineVariant),
      size: Size.infinite,
    );
  }
}

class _HealthPainter extends CustomPainter {
  _HealthPainter(this.points, this.color, this.grid);

  final List<double> points;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final g = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final v in [0.0, 50.0, 100.0]) {
      final y = size.height * (1 - v / 100);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    if (points.isEmpty) return;
    Offset at(int i) => Offset(
          points.length == 1 ? size.width / 2 : size.width * i / (points.length - 1),
          size.height * (1 - points[i].clamp(0, 100) / 100),
        );
    final path = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
    final dot = Paint()..color = color;
    for (var i = 0; i < points.length; i++) {
      canvas.drawCircle(at(i), 4, dot);
    }
  }

  @override
  bool shouldRepaint(_HealthPainter old) => old.points != points || old.color != color;
}

/// خطة علاج مع مهامها (علّم اللي خلص)، وقائمة للإلغاء أو المسح.
class TreatmentPlanCard extends StatelessWidget {
  const TreatmentPlanCard(
      {super.key, required this.data, required this.treatment, required this.lang, required this.onChanged});

  final PlantDoctorDb data;
  final Treatment treatment;
  final String lang;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tasks = data.treatments.tasks(treatment.id);
    final done = tasks.where((x) => x.isCompleted).length;
    final active = treatment.isActive;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(treatment.name, style: theme.textTheme.titleSmall)),
                StatusPill(
                  text: tr(lang, treatmentStatusKey[treatment.status]!),
                  color: treatment.status == TreatmentStatus.completed
                      ? StatusColors.healthy(theme.brightness)
                      : (active ? StatusColors.warning(theme.brightness) : theme.colorScheme.outline),
                ),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    guardData(context, lang, () {
                      if (v == 'cancel') data.treatments.setStatus(treatment, TreatmentStatus.cancelled);
                      if (v == 'delete') data.treatments.delete(treatment.id);
                    });
                    onChanged();
                  },
                  itemBuilder: (_) => [
                    if (active) PopupMenuItem(value: 'cancel', child: Text(tr(lang, 'cancelTreatment'))),
                    PopupMenuItem(value: 'delete', child: Text(tr(lang, 'deleteTreatment'))),
                  ],
                ),
              ],
            ),
            Text(
              '${formatTime(treatment.startDate).split('  ').first}  ·  '
              '${tr(lang, 'tasksDone').replaceAll('{k}', '$done').replaceAll('{n}', '${tasks.length}')}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (tasks.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 12),
                child: LinearProgressIndicator(
                    value: done / tasks.length, minHeight: 5, borderRadius: BorderRadius.circular(4)),
              ),
            for (final task in tasks)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: task.isCompleted,
                onChanged: treatment.status == TreatmentStatus.cancelled
                    ? null
                    : (v) {
                        guardData(context, lang, () => data.treatments.setTaskDone(task, v ?? false));
                        onChanged();
                      },
                title: Text(task.title,
                    style: task.isCompleted ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
                subtitle: task.dueDate == null ? null : Text(formatTime(task.dueDate!).split('  ').first),
              ),
            if (treatment.description != null)
              Padding(
                padding: const EdgeInsets.only(right: 12, bottom: 4),
                child: Text(treatment.description!, style: theme.textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}

/// صورتين جنب بعض ("قبل" و"بعد") مع التاريخ والصحة. افتراضياً الأقدم والأحدث.
class CompareProgressPage extends StatefulWidget {
  const CompareProgressPage({super.key, required this.data, required this.entries, required this.lang});

  final PlantDoctorDb data;
  final List<TimelineEntry> entries;
  final String lang;

  @override
  State<CompareProgressPage> createState() => _CompareProgressPageState();
}

class _CompareProgressPageState extends State<CompareProgressPage> {
  late int _a = 0;
  late int _b = widget.entries.length - 1;

  Widget _side(String label, int index, ValueChanged<int> onPick) {
    final theme = Theme.of(context);
    final e = widget.entries[index];
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr(widget.lang, label), style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: StoredImage(data: widget.data, path: e.imagePath, iconSize: 48),
            ),
          ),
          const SizedBox(height: 6),
          Text(formatTime(e.date), style: theme.textTheme.bodySmall),
          if (e.health != null)
            Text(
              tr(widget.lang, 'healthScore').replaceAll('{n}', e.health!.round().toString()),
              style: theme.textTheme.titleMedium?.copyWith(color: healthColor(e.health!, theme.brightness)),
            ),
          DropdownButton<int>(
            isExpanded: true,
            value: index,
            items: [
              for (var i = 0; i < widget.entries.length; i++)
                DropdownMenuItem(value: i, child: Text(formatTime(widget.entries[i].date))),
            ],
            onChanged: (v) => v == null ? null : onPick(v),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.entries[_a].health, b = widget.entries[_b].health;
    final diff = a == null || b == null ? null : (b - a).round();
    return Scaffold(
      appBar: AppBar(title: Text(tr(widget.lang, 'compare'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _side('before', _a, (v) => setState(() => _a = v)),
              const SizedBox(width: 12),
              _side('after', _b, (v) => setState(() => _b = v)),
            ],
          ),
          if (diff != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: Text(
                  '${diff >= 0 ? '▲' : '▼'} ${diff.abs()}',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        color: diff >= 0
                            ? StatusColors.healthy(Theme.of(context).brightness)
                            : StatusColors.disease(Theme.of(context).brightness),
                      ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
