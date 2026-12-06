// شاشة التشخيص: الصورة فوق، وبعدها النتيجة، خطر المرض، الاحتمالات، العلاج (طبيعي / كيميائي)،
// معلومات المرض، صور التأكيد، وزر "حط تذكير". التحليل الكامل (مع الزوم التلقائي) بيصير هون.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'app_services.dart';
import 'camera_page.dart';
import 'classifier.dart';
import 'data/database.dart';
import 'diagnosis_widgets.dart';
import 'plant_actions.dart';
import 'plant_names.dart';
import 'reminders_page.dart';
import 'strings.dart';
import 'theme.dart';
import 'thermal_page.dart';
import 'widgets.dart';
import 'zoom_page.dart';

/// شو بدّو المستخدم لما يرجع من شاشة النتيجة.
enum ResultAction { rescan }

class ResultPage extends StatefulWidget {
  const ResultPage({super.key, required this.bytes, required this.services, required this.lang});

  final Uint8List bytes;
  final AppServices services;
  final String lang;

  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  final _picker = ImagePicker();
  ClassificationResult? _result;
  bool _showAnyway = false;
  bool _busy = false;
  bool _imageFailed = false;

  // "أكّد التشخيص": صور إضافية لأوراق تانية من نفس النبتة (اختياري)
  static const _maxExtras = 3;
  final List<ClassificationResult> _extras = [];
  final List<Uint8List> _extraBytes = [];
  Scan? _sessionScan; // فحص هالصورة بالسجل، منحدّثه (نفس الرقم) لما تنضاف صور

  // زوم على الورقة: منطقة اختارها المستخدم من الصورة الأساسية (كنسب من 0 لـ 1)، وزوم تلقائي
  Rect? _crop;
  bool _autoZoom = false;

  String t(String key) => tr(widget.lang, key);
  Classifier get _classifier => widget.services.classifier;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  Future<void> _analyze() async {
    setState(() => _busy = true);
    try {
      final result = await _classifier.classify(widget.bytes, autoZoom: _autoZoom);
      debugPrint('Plant pixels: ${(result.plantRatio * 100).toStringAsFixed(1)}% | '
          'model ${result.modelMs.toStringAsFixed(1)} ms x ${result.runs} | total ${result.totalMs.toStringAsFixed(1)} ms | '
          'focus ${result.focus.name}');
      if (!mounted) return;
      setState(() => _result = result);
      if (result.looksLikeLeaf) _saveToHistory();
    } catch (e) {
      debugPrint('Classification failed: $e');
      if (mounted) setState(() => _imageFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// نتايج كل الصور (الأساسية + الإضافية).
  List<List<Prediction>> get _allPredictions => [
        if (_result != null) _result!.predictions,
        for (final e in _extras) e.predictions,
      ];

  /// النتيجة النهائية: متوسط كل الصور، أو الصورة الأساسية لحالها.
  List<Prediction> get _combined => _extras.isEmpty ? _result!.predictions : combinePredictions(_allPredictions);

  int get _agree => agreementCount(_allPredictions, _combined.first.cls);

  /// بيحفظ الفحص بالنبتة: أول مرة بآخر نبتة من نفس النوع (أو نبتة جديدة)، وبعدها بيحدّث نفس الفحص.
  void _saveToHistory() {
    final data = widget.services.data;
    final main = _result;
    if (data == null || main == null) return;
    final preds = _combined;
    final best = preds.first.cls;
    final previous = _sessionScan == null ? null : data.scans.get(_sessionScan!.id);
    Scan build(String id, String plantId, String imagePath) => Scan(
          id: id,
          plantId: plantId,
          scanDate: previous?.scanDate ?? clockNow(),
          imagePath: imagePath,
          predictions: [for (final p in preds.take(3)) (classId: p.cls.id, p: p.probability.clamp(0.0, 1.0))],
          symptoms: widget.services.info.forClass(best)?.symptomsIn('en'),
          thermalImagePath: previous?.thermalImagePath,
          thermalType: previous?.thermalType,
          plantRatio: main.plantRatio.clamp(0.0, 1.0),
          looksLikeLeaf: main.looksLikeLeaf,
          photoCount: 1 + _extras.length,
          agreeCount: _agree,
          modelMs: main.modelMs,
          totalMs: main.totalMs,
          device: 'Android',
        );
    try {
      if (previous == null) {
        final plant = data.plants.forSpecies(best.plantId, name: best.plantName(widget.lang));
        _sessionScan = data.scans.create(build: (path) => build(newId(), plant.id, path), jpeg: main.thumbnail);
        // عند المزارع أكتر من نبتة من هالنوع (تفاح #1، #2، #3): منسأله أي وحدة هي
        if (!_askedWhich && data.plants.ofSpecies(best.plantId).length > 1) {
          _askedWhich = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _changePlant(ask: true);
          });
        }
      } else {
        _sessionScan = data.scans.replace(previous, (path) => build(previous.id, previous.plantId, path), main.thumbnail);
      }
    } catch (e) {
      debugPrint('Saving to history failed: $e');
    }
    if (mounted) setState(() {});
  }

  bool _askedWhich = false; // سألنا "أي نبتة هاي؟" مرة بهالفحص

  Future<void> _changePlant({bool ask = false}) async {
    final data = widget.services.data;
    final s = _sessionScan == null ? null : data?.scans.get(_sessionScan!.id);
    if (data == null || s == null) return;
    final best = _combined.first.cls;
    final p = await choosePlantSheet(context,
        data: data,
        species: best.plantId,
        currentId: s.plantId,
        newName: best.plantName(widget.lang),
        lang: widget.lang,
        speciesName: (sp) => widget.services.plantName(sp, widget.lang),
        title: ask ? t('whichPlantOf').replaceAll('{s}', PlantNames.kind(best.plantId, widget.lang)) : null,
        hint: ask ? t('whichPlantHint') : null);
    if (p == null || !mounted) return;
    guardData(context, widget.lang, () => _sessionScan = data.scans.update(s..plantId = p.id));
    setState(() {});
  }

  /// العرض الحراري بينحفظ مع الفحص (صغير، JPEG) أول ما يجهز.
  void _openThermal() {
    ThermalPage.open(context, widget.bytes, widget.lang, onRendered: (r) async {
      final data = widget.services.data;
      final id = _sessionScan?.id;
      if (data == null || id == null) return;
      try {
        final jpg = await compute(smallThermalJpeg, r.thermal);
        final s = data.scans.get(id);
        if (s != null) _sessionScan = data.scans.setThermal(s, jpg);
      } catch (e) {
        debugPrint('Saving thermal image failed: $e');
      }
    });
  }

  /// صورة إضافية لورقة تانية من نفس النبتة.
  Future<void> _addExtra(ImageSource source) async {
    if (_busy || _result == null || _extras.length >= _maxExtras) return;
    Uint8List? bytes;
    if (source == ImageSource.camera) {
      bytes = await LiveCameraPage.open(context, _classifier, widget.lang);
    } else {
      final picked = await _picker.pickImage(source: source, maxWidth: 1280, maxHeight: 1280, imageQuality: 95);
      bytes = await picked?.readAsBytes();
    }
    if (bytes == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await _classifier.classify(bytes, autoZoom: _autoZoom);
      if (!mounted) return;
      if (!r.looksLikeLeaf) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('extraNotLeaf'))));
        return;
      }
      setState(() {
        _extras.add(r);
        _extraBytes.add(bytes!);
      });
      _saveToHistory();
    } catch (e) {
      debugPrint('Extra photo failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('imageError'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// منعيد تحليل نفس الصورة بعد ما تغيّر المنطقة أو الزوم التلقائي. السجل بيتبدّل، ما بينضاف فحص جديد.
  /// [extras]: كمان الصور الإضافية (لما يتغيّر الزوم التلقائي).
  Future<void> _rerun({bool extras = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await _classifier.classify(widget.bytes, crop: _crop, autoZoom: _autoZoom);
      final again = <ClassificationResult>[];
      if (extras) {
        for (final b in List.of(_extraBytes)) {
          again.add(await _classifier.classify(b, autoZoom: _autoZoom));
        }
      }
      if (!mounted) return;
      setState(() {
        _result = r;
        _imageFailed = false;
        if (extras) {
          _extras
            ..clear()
            ..addAll(again);
        }
      });
      if (r.looksLikeLeaf || _showAnyway) _saveToHistory();
    } catch (e) {
      debugPrint('Re-analysis failed: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('imageError'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// شاشة "قرّب على الورقة".
  Future<void> _openZoom() async {
    if (_busy) return;
    final rect = await Navigator.push<Rect>(
      context,
      MaterialPageRoute<Rect>(builder: (_) => LeafZoomPage(bytes: widget.bytes, lang: widget.lang)),
    );
    if (rect == null || !mounted) return;
    // ما كبّر تقريباً: يعني الصورة كاملة
    setState(() => _crop = rect.width * rect.height >= 0.95 ? null : rect);
    await _rerun();
  }

  void _useWholePhoto() {
    setState(() => _crop = null);
    _rerun();
  }

  void _setAutoZoom(bool value) {
    setState(() => _autoZoom = value);
    _rerun(extras: true);
  }

  Future<void> _schedule(PlantClass best) async {
    final data = widget.services.data;
    if (data == null) return;
    await showReminderSheet(
      context,
      data: data,
      services: widget.services,
      lang: widget.lang,
      plantId: _sessionScan?.plantId,
      suggested: best.healthy ? ReminderType.watering : ReminderType.treatment,
    );
  }

  String _timing(ClassificationResult r) =>
      '${t('timing')}: ${r.totalMs.toStringAsFixed(0)} ms  ·  ${t('modelTime')}: ${r.modelMs.toStringAsFixed(0)} ms'
      '${r.runs > 1 ? ' × ${r.runs}' : ''}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final result = _result;
    final hideResult = result != null && !result.looksLikeLeaf && !_showAnyway;
    final data = widget.services.data;
    final session = _sessionScan == null ? null : data?.scans.get(_sessionScan!.id);
    final modelOrder = result != null && !hideResult ? _combined : null;
    // النتيجة حسب نوع النبتة اللي انحفظ فيها الفحص: نفس قاعدة الداتابيز (أول 3 تخمينات بس)،
    // فاللي بالشاشة هو نفس اللي انحفظ
    final plantSpecies = session == null ? null : data?.plants.get(session.plantId)?.species;
    final fit = modelOrder == null
        ? null
        : fitToSpecies<Prediction>(modelOrder.take(3).toList(), plantSpecies,
            classOf: (p) => p.cls.id, probOf: (p) => p.probability);
    final combined = fit == null ? null : [...fit.list, ...modelOrder!.skip(3)];
    final best = combined?.first.cls;
    // التأكيد أقل من 50%: منوصّي بفحص تاني (بغير هيك زر الفحص التاني موجود عادي واختياري)
    final lowConfidence = combined != null && !hideResult && combined.first.probability < 0.5;
    final info = widget.services.info;
    final details = best != null ? info.forClass(best) : null;
    final speciesName = plantSpecies == null ? '' : widget.services.plantName(plantSpecies, widget.lang);
    final String? speciesNote = fit == null || plantSpecies == null || !result!.looksLikeLeaf
        ? null
        : !fit.match
            ? tr(widget.lang, 'speciesMismatch').replaceAll('{s}', speciesName)
            : best!.id != modelOrder!.first.cls.id
                ? tr(widget.lang, 'speciesAdjusted')
                    .replaceAll('{m}', modelOrder.first.cls.label(widget.lang))
                    .replaceAll('{p}', percent(modelOrder.first.probability))
                    .replaceAll('{s}', speciesName)
                : null;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            stretch: true,
            expandedHeight: 360,
            backgroundColor: scheme.surface,
            leading: Padding(
              padding: const EdgeInsets.all(6),
              child: GlassIconButton(icon: Icons.arrow_back, onPressed: () => Navigator.maybePop(context)),
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Stack(
                fit: StackFit.expand,
                children: [
                  FocusPhoto(bytes: widget.bytes, imageSize: result?.imageSize, boxes: result?.focusBoxes ?? const []),
                  // تدرّج تحت ليبيّن النص فوق الصورة
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0, 0.25, 0.75, 1],
                        colors: [
                          Colors.black.withValues(alpha: 0.35),
                          Colors.transparent,
                          Colors.transparent,
                          scheme.surface,
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverList.list(
              children: [
                // زوم على الورقة (اختياري): بإيدك، أو تلقائي
                if (result != null && !_imageFailed)
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.crop, size: 18),
                        label: Text(t(_crop == null ? 'zoomToLeaf' : 'zoomAgain')),
                        onPressed: _busy ? null : _openZoom,
                      ),
                      if (_crop != null)
                        ActionChip(
                          avatar: const Icon(Icons.crop_free, size: 18),
                          label: Text(t('wholePhoto')),
                          onPressed: _busy ? null : _useWholePhoto,
                        )
                      else
                        FilterChip(
                          label: Text(t('autoZoom')),
                          selected: _autoZoom,
                          onSelected: _busy ? null : _setAutoZoom,
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.thermostat, size: 18),
                        label: Text(t('thermalView')),
                        onPressed: _openThermal,
                      ),
                    ],
                  ),
                // النبتة اللي انحفظ فيها الفحص، وخطة العلاج
                if (session != null && data != null && best != null)
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.local_florist_outlined, size: 18),
                        label: Text(t('savedToPlant').replaceAll('{p}', widget.services.plantLabel(session.plantId, widget.lang))),
                        onPressed: _changePlant,
                      ),
                      if (!best.healthy && session.status != ScanStatus.uncertain && !hasActiveTreatment(data, session))
                        ActionChip(
                          avatar: const Icon(Icons.healing_outlined, size: 18),
                          label: Text(t('startTreatment')),
                          onPressed: () {
                            startTreatment(context, data: data, scan: session, cls: best, info: info, lang: widget.lang);
                            setState(() {});
                          },
                        ),
                    ],
                  ),
                if (_busy)
                  result == null
                      ? Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: ProgressLine(text: t('analyzing')),
                          ),
                        )
                      : const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: LinearProgressIndicator(minHeight: 4),
                        ),
                if (_imageFailed) Notice(icon: Icons.broken_image_outlined, text: t('imageError'), color: scheme.error),
                if (hideResult)
                  NotLeafCard(
                    lang: widget.lang,
                    onShowAnyway: () {
                      setState(() => _showAnyway = true);
                      _saveToHistory();
                    },
                  ),
                if (result != null && combined != null && best != null) ...[
                  if (speciesNote != null)
                    Notice(
                      icon: fit!.match ? Icons.info_outline : Icons.warning_amber_rounded,
                      text: speciesNote,
                      color: fit.match ? scheme.primary : scheme.error,
                    ),
                  if (lowConfidence)
                    Card(
                      color: scheme.tertiaryContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.replay_circle_filled_outlined, color: scheme.onTertiaryContainer),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(t('lowConfidenceRescan'),
                                      style: TextStyle(color: scheme.onTertiaryContainer)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: () => Navigator.pop(context, ResultAction.rescan),
                              icon: const Icon(Icons.center_focus_strong),
                              label: Text(t('rescanRecommended')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  DiagnosisCard(
                    results: combined,
                    lang: widget.lang,
                    notLeafWarning: !result.looksLikeLeaf,
                    timing: _timing(result),
                    photos: 1 + _extras.length,
                    agree: _agree,
                    focus: result.focus,
                  ),
                  RiskCard(risk: diseaseRisk(combined), lang: widget.lang),
                  BreakdownCard(results: combined, lang: widget.lang),
                  if (!best.healthy && details != null) TreatmentCard(type: details.type, lang: widget.lang),
                  if (details != null) DiseaseInfoCard(info: details, book: info, healthy: best.healthy, lang: widget.lang),
                  ConfirmPhotosCard(
                    lang: widget.lang,
                    thumbnails: [result.thumbnail, for (final e in _extras) e.thumbnail],
                    canAdd: _extras.length < _maxExtras,
                    onCamera: !_busy ? () => _addExtra(ImageSource.camera) : null,
                    onGallery: !_busy ? () => _addExtra(ImageSource.gallery) : null,
                  ),
                ],
                const SizedBox(height: 12),
                Text(t('disclaimer'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: lowConfidence
                    ? FilledButton.icon(
                        onPressed: () => Navigator.pop(context, ResultAction.rescan),
                        icon: const Icon(Icons.center_focus_strong),
                        label: Text(t('rescanRecommended'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => Navigator.pop(context, ResultAction.rescan),
                        icon: const Icon(Icons.center_focus_strong),
                        label: Text(t('scanAgain')),
                      ),
              ),
              if (best != null && data != null) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: lowConfidence
                      ? OutlinedButton.icon(
                          onPressed: () => _schedule(best),
                          icon: const Icon(Icons.alarm_add),
                          label: Text(t('scheduleReminder'), maxLines: 1, overflow: TextOverflow.ellipsis),
                        )
                      : FilledButton.icon(
                          onPressed: () => _schedule(best),
                          icon: const Icon(Icons.alarm_add),
                          label: Text(t('scheduleReminder'), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// الصورة الحرارية (PNG) بحجم صغير (أطول ضلع 512، JPEG) للحفظ مع الفحص.
Uint8List smallThermalJpeg(Uint8List png) {
  final im = img.decodePng(png)!;
  final scale = 512 / (im.width > im.height ? im.width : im.height);
  final small = scale < 1 ? img.copyResize(im, width: (im.width * scale).round(), height: (im.height * scale).round()) : im;
  return img.encodeJpg(small, quality: 85);
}
