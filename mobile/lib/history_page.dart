// شاشة سجل الفحوصات، وشاشة تفاصيل الفحص.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'classifier.dart';
import 'data/database.dart';
import 'diagnosis_widgets.dart';
import 'disease_info.dart';
import 'plant_actions.dart';
import 'plant_names.dart';
import 'strings.dart';
import 'widgets.dart';

String _two(int n) => n.toString().padLeft(2, '0');

String formatTime(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}  ${_two(d.hour)}:${_two(d.minute)}';

/// بيحوّل أصناف الفحص المحفوظ لـ Predictions (بيتخطّى أي صنف مش موجود بالموديل الحالي).
List<Prediction> predictionsOf(Scan s, Map<String, PlantClass> classesById) {
  final out = <Prediction>[];
  for (final t in s.predictions) {
    final c = classesById[t.classId];
    if (c != null) out.add(Prediction(c, t.p));
  }
  return out;
}

/// صورة من مجلد البيانات، مع أيقونة مكانها إذا انمسحت أو ما وصلت (مثلاً بعد دمج من جهاز تاني).
class StoredImage extends StatelessWidget {
  const StoredImage({super.key, required this.data, required this.path, this.width, this.height, this.iconSize = 32});

  final PlantDoctorDb data;
  final String? path;
  final double? width, height;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = SizedBox(
      width: width,
      height: height,
      child: ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Center(child: Icon(Icons.eco_outlined, size: iconSize, color: scheme.primary)),
      ),
    );
    if (path == null) return placeholder;
    final File file = data.images.file(path!);
    return Image.file(file, width: width, height: height, fit: BoxFit.cover, errorBuilder: (_, __, ___) => placeholder);
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.data,
    required this.classes,
    required this.info,
    required this.lang,
    this.onRescan,
    this.initialPlant = '',
  });

  /// فلتر النبتة لما تنفتح الصفحة ([archiveFilter] = الأرشيف).
  final String initialPlant;
  final PlantDoctorDb data;
  final List<PlantClass> classes;
  final DiseaseInfoBook? info;
  final String lang;
  final Future<void> Function(Uint8List? bytes)? onRescan;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

/// قيمة فلتر النبتة لفحوصات الأرشيف (من قبل ما تتجهّز المزرعة).
const archiveFilter = '@archive';

/// فلتر السجل: النبتة ('' = الكل) والمرض ('' = الكل).
List<Scan> filterScans(List<Scan> scans, {String plant = '', String disease = ''}) => [
      for (final s in scans)
        if ((plant.isEmpty || s.plantId == plant) && (disease.isEmpty || s.diseaseName == disease)) s,
    ];

/// كم فحص لكل قيمة (نبتة أو مرض)، الأكتر أول.
List<MapEntry<String, int>> countBy(Iterable<Scan> scans, String Function(Scan) key) {
  final m = <String, int>{};
  for (final s in scans) {
    m[key(s)] = (m[key(s)] ?? 0) + 1;
  }
  return m.entries.toList()..sort((a, b) => b.value != a.value ? b.value - a.value : a.key.compareTo(b.key));
}

class _HistoryPageState extends State<HistoryPage> {
  late final Map<String, PlantClass> _byId = {for (final c in widget.classes) c.id: c};
  late String _plant = widget.initialPlant; // فلتر النبتة ('' = الكل)
  String _disease = ''; // فلتر المرض ('' = الكل)

  String t(String key) => tr(widget.lang, key);

  PlantDoctorDb get _data => widget.data;

  /// الفحص بيختفي فوراً، وبيطلع شريط فيه "تراجع" لكم ثانية. الصف والصورة بيضلّوا بالداتابيز
  /// (deleted_at) لحد ما يسكّر الشريط، وبعدها بينمسحوا نهائياً (إلا الصور اللي سجل تاني بيستعملها).
  Future<void> _deleteWithUndo(Scan s) async {
    if (!runData(context, widget.lang, () => _data.scans.markDeleted(s.id))) {
      setState(() {}); // ما انمسح: منرجّعه للقائمة
      return;
    }
    setState(() {});
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final reason = await messenger
        .showSnackBar(SnackBar(
          content: Text(t('scanDeleted')),
          duration: _data.undoDuration,
          persist: false,
          action: SnackBarAction(label: t('undo'), onPressed: () {}),
        ))
        .closed;
    try {
      if (reason == SnackBarClosedReason.action) {
        _data.scans.restore(s.id);
        if (mounted) setState(() {});
      } else {
        _data.scans.purge(s.id);
      }
    } catch (e) {
      // بيتنضّف أول ما ينفتح التطبيق المرة الجاية (purgeExpired)
      debugPrint('Undo/purge failed: $e');
    }
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(t('clearConfirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('delete'))),
        ],
      ),
    );
    if (ok == true && mounted) {
      runData(context, widget.lang, _data.scans.clear);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = _data.scans.all();
    // فحوصات المزرعة بتبيّن عادةً، وفحوصات النباتات القديمة (الأرشيف) بس لما تختار "الأرشيف"
    final archivedIds = {for (final p in _data.plants.archived()) p.id};
    final archive = [
      for (final s in all)
        if (archivedIds.contains(s.plantId)) s
    ];
    final every = [
      for (final s in all)
        if (!archivedIds.contains(s.plantId)) s
    ];
    // فلتر: النبتة (مع عدد فحوصاتها) والمرض عند هالنبتة. إذا النبتة/المرض ما عاد إلن فحوصات، منرجع للكل
    final plantCounts = countBy(every, (s) => s.plantId);
    if (_plant == archiveFilter ? archive.isEmpty : !plantCounts.any((e) => e.key == _plant)) _plant = '';
    final ofPlant = _plant == archiveFilter ? archive : filterScans(every, plant: _plant);
    final diseaseCounts = countBy(ofPlant, (s) => s.diseaseName);
    if (!diseaseCounts.any((e) => e.key == _disease)) _disease = '';
    final scans = filterScans(ofPlant, disease: _disease);
    String plantLabel(String id) {
      final p = _data.plants.get(id);
      return p == null ? '?' : PlantNames.title(p, widget.lang);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(t('history')),
        actions: [
          if (all.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: t('clearHistory'),
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: all.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, size: 56, color: scheme.onSurfaceVariant),
                  const SizedBox(height: 8),
                  Text(t('historyEmpty'), style: TextStyle(color: scheme.onSurfaceVariant)),
                ],
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: _FilterBox(
                          label: t('filterPlant'),
                          icon: Icons.local_florist_outlined,
                          value: _plant,
                          options: [
                            MapEntry('', '${t('filterAll')} (${every.length})'),
                            for (final e in plantCounts) MapEntry(e.key, '${plantLabel(e.key)} (${e.value})'),
                            if (archive.isNotEmpty)
                              MapEntry(archiveFilter, '${t('filterArchive')} (${archive.length})'),
                          ],
                          onChanged: (v) => setState(() {
                            _plant = v;
                            _disease = '';
                          }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _FilterBox(
                          label: t('filterDisease'),
                          icon: Icons.coronavirus_outlined,
                          value: _disease,
                          options: [
                            MapEntry('', '${t('filterAll')} (${ofPlant.length})'),
                            for (final e in diseaseCounts)
                              MapEntry(e.key,
                                  '${isHealthyClass(e.key) ? '✅' : '⚠️'} ${_byId[e.key]?.label(widget.lang) ?? e.key} (${e.value})'),
                          ],
                          onChanged: (v) => setState(() => _disease = v),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: scans.isEmpty
                      ? Center(child: Text(t('filterEmpty'), style: TextStyle(color: scheme.onSurfaceVariant)))
                      : _grid(scans, scheme),
                ),
              ],
            ),
    );
  }

  Widget _grid(List<Scan> scans, ColorScheme scheme) => GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.78,
        ),
        itemCount: scans.length,
        itemBuilder: (context, i) {
          final s = scans[i];
          final preds = predictionsOf(s, _byId);
          final best = preds.isEmpty ? null : preds.first;
          final healthy = best?.cls.healthy ?? false;
          final plant = _data.plants.get(s.plantId);
          final badge = healthy ? Colors.green.shade600 : Colors.deepOrange.shade400;
          return Card(
            key: ValueKey(s.id),
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onLongPress: () => _askDelete(s),
              onTap: preds.isEmpty
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ScanDetailPage(
                            scan: s,
                            predictions: preds,
                            data: _data,
                            info: widget.info,
                            lang: widget.lang,
                            onRescan: widget.onRescan,
                          ),
                        ),
                      );
                      if (mounted) setState(() {});
                    },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        StoredImage(data: _data, path: s.imagePath, iconSize: 36),
                        PositionedDirectional(
                          top: 6,
                          end: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: badge, borderRadius: BorderRadius.circular(10)),
                            child: Text(percent(s.confidence),
                                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                        ),
                        if (s.photoCount > 1)
                          PositionedDirectional(
                            top: 6,
                            start: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
                              child:
                                  Text('📷 ${s.photoCount}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(healthy ? Icons.check_circle : Icons.warning_amber_rounded, size: 16, color: badge),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(best?.cls.label(widget.lang) ?? s.diseaseName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${plant != null ? '${PlantNames.title(plant, widget.lang)} · ' : ''}${formatTime(s.scanDate)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

  /// ضغطة طويلة على فحص بالشبكة: قائمة صغيرة فيها مسح (مع تراجع).
  Future<void> _askDelete(Scan s) async {
    final del = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListTile(
          leading: const Icon(Icons.delete_outline),
          title: Text(t('delete')),
          onTap: () => Navigator.pop(ctx, true),
        ),
      ),
    );
    if (del == true && mounted) await _deleteWithUndo(s);
  }
}

/// قائمة منسدلة صغيرة لفلتر السجل.
class _FilterBox extends StatelessWidget {
  const _FilterBox({
    required this.label,
    required this.icon,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final IconData icon;
  final String value;
  final List<MapEntry<String, String>> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      key: ValueKey('$label|$value|${options.length}'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20),
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final o in options)
          DropdownMenuItem(value: o.key, child: Text(o.value, maxLines: 1, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) => onChanged(v ?? ''),
    );
  }
}

class ScanDetailPage extends StatefulWidget {
  const ScanDetailPage({
    super.key,
    required this.scan,
    required this.predictions,
    required this.data,
    required this.info,
    required this.lang,
    this.onRescan,
  });

  final Scan scan;
  final List<Prediction> predictions;
  final PlantDoctorDb data;
  final DiseaseInfoBook? info;
  final String lang;

  /// فحص تاني (صورة = تحليل نفس الصورة من جديد، null = الكاميرا). null = ما في زر.
  final Future<void> Function(Uint8List? bytes)? onRescan;

  @override
  State<ScanDetailPage> createState() => _ScanDetailPageState();
}

class _ScanDetailPageState extends State<ScanDetailPage> {
  bool _thermal = false;

  String t(String key) => tr(widget.lang, key);

  Future<void> _rescan(Scan scan) async {
    final file = widget.data.images.file(scan.imagePath);
    final hasPhoto = file.existsSync();
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.image_search),
                title: Text(t('reanalyzePhoto')),
                subtitle: Text(t('reanalyzePhotoHint')),
                onTap: () => Navigator.pop(ctx, 'same'),
              ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(t('takeNewPhoto')),
              onTap: () => Navigator.pop(ctx, 'camera'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    await widget.onRescan!(choice == 'same' ? await file.readAsBytes() : null);
    if (mounted) setState(() {});
  }

  /// النتايج بترتيب الفحص المحفوظ (بيتغيّر لما ينتقل لنبتة من نوع تاني).
  List<Prediction> _ordered(Scan scan) {
    final byId = {for (final p in widget.predictions) p.cls.id: p};
    final out = [
      for (final x in scan.predictions)
        if (byId[x.classId] != null) byId[x.classId]!
    ];
    return out.isEmpty ? widget.predictions : out;
  }

  Future<void> _changePlant(Scan scan, PlantClass cls) async {
    final p = await choosePlantSheet(context,
        data: widget.data,
        species: cls.plantId,
        currentId: scan.plantId,
        newName: cls.plantName(widget.lang),
        lang: widget.lang);
    if (p == null || p.id == scan.plantId || !mounted) return;
    guardData(context, widget.lang, () => widget.data.scans.update(scan..plantId = p.id));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final lang = widget.lang;
    final data = widget.data;
    // ممكن الحالة تغيّرت (خطة علاج)، فمنقرا الفحص من جديد
    final scan = data.scans.get(widget.scan.id) ?? widget.scan;
    final preds = _ordered(scan);
    final best = preds.first;
    final details = widget.info?.forClass(best.cls);
    final plant = data.plants.get(scan.plantId);
    final canTreat = !best.cls.healthy && scan.status != ScanStatus.uncertain && !hasActiveTreatment(data, scan);
    return Scaffold(
      appBar: AppBar(title: Text(formatTime(scan.scanDate))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: StoredImage(
                data: data,
                path: _thermal && scan.thermalImagePath != null ? scan.thermalImagePath : scan.imagePath,
                iconSize: 64,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              // افحص مرة تانية: نفس الصورة من جديد (شاشة النتيجة الكاملة: زوم، حراري، صور تأكيد) أو صورة جديدة
              if (widget.onRescan != null)
                ActionChip(
                  avatar: const Icon(Icons.center_focus_strong, size: 18),
                  label: Text(t('scanAgain')),
                  onPressed: () => _rescan(scan),
                ),
              // النبتة كبسة: بتنقل الفحص لنبتة تانية (والنتيجة بتتعدّل حسب نوعها)
              if (plant != null)
                ActionChip(
                  avatar: const Icon(Icons.local_florist_outlined, size: 18),
                  label: Text(PlantNames.title(plant, lang)),
                  onPressed: () => _changePlant(scan, best.cls),
                ),
              Chip(label: Text(t(scanStatusKey[scan.status]!))),
              // المزارع بيأكّد التشخيص للشجرة (حالتها الرسمية، مش بس تخمين الموديل)
              if (plant != null && plant.species == best.cls.plantId && scan.status != ScanStatus.uncertain)
                plant.confirmedClass == best.cls.id
                    ? Chip(avatar: const Icon(Icons.verified, size: 18), label: Text(t('confirmedDx')))
                    : ActionChip(
                        avatar: const Icon(Icons.verified_outlined, size: 18),
                        label: Text(t('confirmThis')),
                        onPressed: () {
                          if (guardData(context, lang, () => data.plants.setConfirmed(plant, best.cls.id)) != null) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text(t('dxConfirmed').replaceAll('{p}', PlantNames.title(plant, lang)))));
                            setState(() {});
                          }
                        },
                      ),
              if (scan.thermalImagePath != null)
                FilterChip(
                  avatar: const Icon(Icons.thermostat, size: 18),
                  label: Text(t('thermalView')),
                  selected: _thermal,
                  onSelected: (v) => setState(() => _thermal = v),
                ),
              ActionChip(
                avatar: const Icon(Icons.timeline, size: 18),
                label: Text(t('addToProgress')),
                onPressed: () => addScanToProgress(context, data, scan, lang),
              ),
              if (canTreat)
                ActionChip(
                  avatar: const Icon(Icons.healing_outlined, size: 18),
                  label: Text(t('startTreatment')),
                  onPressed: () {
                    startTreatment(context, data: data, scan: scan, cls: best.cls, info: widget.info, lang: lang);
                    setState(() {});
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          DiagnosisCard(
            results: preds,
            lang: lang,
            notLeafWarning: !scan.looksLikeLeaf || (scan.plantRatio ?? 1) < minPlantRatio,
            timing: (scan.modelMs ?? 0) > 0 ? '${t('modelTime')}: ${scan.modelMs!.toStringAsFixed(0)} ms' : null,
            photos: scan.photoCount,
            agree: scan.agreeCount,
          ),
          // السجل بيحفظ أعلى 3 بس، فالخطر تقريبي
          RiskCard(risk: diseaseRisk(preds), lang: lang),
          BreakdownCard(results: preds, lang: lang),
          if (!best.cls.healthy && details != null) TreatmentCard(type: details.type, lang: lang),
          if (details != null && widget.info != null)
            DiseaseInfoCard(info: details, book: widget.info!, healthy: best.cls.healthy, lang: lang),
        ],
      ),
    );
  }
}
