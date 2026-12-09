// خريطة الأرض: الشجر حسب القطعة والصف والموقع، ولون كل شجرة حسب حالتها (المؤكّدة أو آخر فحص).
// ومنها: تعبئة صف كامل، مسح ملصق QR على الشجرة، وطباعة ملصقات QR (ورقة ستيكرات A4).

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import 'app_services.dart';
import 'data/database.dart';
import 'native.dart';
import 'plant_actions.dart';
import 'plant_names.dart';
import 'plant_page.dart';
import 'strings.dart';
import 'theme.dart';

/// حالة الشجرة عالخريطة: المؤكّدة من المزارع أقوى من آخر فحص.
enum TreeState { healthy, sick, unconfirmedHealthy, unconfirmedSick, noScan }

typedef LastScan = ({String classId, ScanStatus status});

TreeState treeState(Plant p, LastScan? last) {
  if (p.confirmedClass != null) return isHealthyClass(p.confirmedClass!) ? TreeState.healthy : TreeState.sick;
  if (last == null || last.status == ScanStatus.uncertain) return TreeState.noScan;
  final ok = last.status == ScanStatus.healthy || last.status == ScanStatus.resolved;
  return ok ? TreeState.unconfirmedHealthy : TreeState.unconfirmedSick;
}

/// القطعة ← الصف ← الموقع ← الشجر (أكتر من شجرة بنفس المكان = تعارض من المزامنة).
Map<String, Map<int, Map<int, List<Plant>>>> fieldLayout(List<Plant> placed) {
  final out = <String, Map<int, Map<int, List<Plant>>>>{};
  for (final p in placed) {
    out.putIfAbsent(p.block!, () => {}).putIfAbsent(p.rowNo!, () => {}).putIfAbsent(p.positionNo!, () => []).add(p);
  }
  return out;
}

/// بيمسح ملصق QR وبيرجّع الشجرة، أو null (مع رسالة إذا في مشكلة).
Future<Plant?> scanTreeLabel(BuildContext context, PlantDoctorDb data, String lang) async {
  void say(String key) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(tr(lang, key))));
  String? text;
  try {
    text = await NativeBridge.scanQr();
  } catch (_) {
    if (context.mounted) say('qrUnavailable');
    return null;
  }
  if (text == null || !context.mounted) return null;
  final id = plantIdFromQr(text);
  if (id == null) {
    say('qrNotPlant');
    return null;
  }
  final p = data.plants.get(id);
  if (p == null) say('qrUnknown');
  return p;
}

/// امسح الملصق وافتح صفحة الشجرة.
Future<void> openTreeFromLabel(BuildContext context, AppServices services, String lang) async {
  final data = services.data;
  if (data == null) return;
  final p = await scanTreeLabel(context, data, lang);
  if (p == null || !context.mounted) return;
  await Navigator.push(
      context, MaterialPageRoute<void>(builder: (_) => PlantPage(services: services, plantId: p.id, lang: lang)));
}

class FieldMapPage extends StatefulWidget {
  const FieldMapPage({super.key, required this.services, required this.lang});

  final AppServices services;
  final String lang;

  @override
  State<FieldMapPage> createState() => _FieldMapPageState();
}

class _FieldMapPageState extends State<FieldMapPage> {
  String t(String key) => tr(widget.lang, key);
  PlantDoctorDb get _data => widget.services.data!;

  Future<void> _open(Plant p) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => PlantPage(services: widget.services, plantId: p.id, lang: widget.lang)));
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    await openTreeFromLabel(context, widget.services, widget.lang);
    if (mounted) setState(() {});
  }

  Future<void> _fillRow() async {
    final r = await fillRowSheet(context, data: _data, lang: widget.lang);
    if (r == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('fillRowDone')
            .replaceAll('{a}', '${r.placed}')
            .replaceAll('{b}', '${r.created}')
            .replaceAll('{c}', '${r.skipped}'))));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final placed = _data.plants.placed();
    final unplaced = _data.plants.unplaced();
    final last = _data.plants.latestScans();
    final layout = fieldLayout(placed);

    return Scaffold(
      appBar: AppBar(
        title: Text(t('fieldMap')),
        actions: [
          IconButton(icon: const Icon(Icons.qr_code_scanner), tooltip: t('scanLabel'), onPressed: _scan),
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: t('printLabels'),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute<void>(builder: (_) => LabelsPage(data: _data, lang: widget.lang))),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _fillRow,
        icon: const Icon(Icons.view_week_outlined),
        label: Text(t('fillRow')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _Legend(lang: widget.lang),
          if (layout.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child:
                  Text(t('fieldEmpty'), textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant)),
            ),
          for (final block in layout.entries) ...[
            SectionTitle(t('blockN').replaceAll('{b}', block.key)),
            Card(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final row in block.value.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 52,
                              child: Text(t('rowN').replaceAll('{r}', '${row.key}'),
                                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                            ),
                            for (var pos = 1; pos <= row.value.keys.reduce((a, b) => a > b ? a : b); pos++)
                              _TreeCell(
                                pos: pos,
                                trees: row.value[pos] ?? const [],
                                last: last,
                                lang: widget.lang,
                                onTap: _open,
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (unplaced.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              child: ExpansionTile(
                leading: const Icon(Icons.help_outline),
                title: Text(t('unplaced').replaceAll('{n}', '${unplaced.length}')),
                children: [
                  for (final p in unplaced.take(200))
                    ListTile(
                      dense: true,
                      leading: _Dot(state: treeState(p, last[p.id])),
                      title: Text(PlantNames.title(p, widget.lang)),
                      subtitle: p.variety == null ? null : Text(p.variety!),
                      onTap: () => _open(p),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Color treeColor(TreeState s, ThemeData theme) => switch (s) {
      TreeState.healthy || TreeState.unconfirmedHealthy => StatusColors.healthy(theme.brightness),
      TreeState.sick || TreeState.unconfirmedSick => StatusColors.disease(theme.brightness),
      TreeState.noScan => theme.colorScheme.outline,
    };

bool _confirmed(TreeState s) => s == TreeState.healthy || s == TreeState.sick;

class _TreeCell extends StatelessWidget {
  const _TreeCell(
      {required this.pos, required this.trees, required this.last, required this.lang, required this.onTap});

  final int pos;
  final List<Plant> trees;
  final Map<String, LastScan> last;
  final String lang;
  final void Function(Plant) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const size = 40.0;
    if (trees.isEmpty) {
      return Container(
        width: size,
        height: size,
        margin: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
      );
    }
    final p = trees.first;
    final state = treeState(p, last[p.id]);
    final color = treeColor(state, theme);
    final solid = _confirmed(state);
    final clash = trees.length > 1;
    return Tooltip(
      message: clash
          ? tr(lang, 'spotClash')
          : '${p.fieldCode}  ${PlantNames.title(p, lang)}${p.variety == null ? '' : ' · ${p.variety}'}',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onTap(p),
        child: Container(
          width: size,
          height: size,
          margin: const EdgeInsets.all(2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: solid ? color : color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: clash ? theme.colorScheme.error : color, width: clash ? 3 : 2),
          ),
          child: Text(
            clash ? '!' : '$pos',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: clash ? theme.colorScheme.error : (solid ? Colors.white : color),
            ),
          ),
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.state});

  final TreeState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = treeColor(state, theme);
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: _confirmed(state) ? color : color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color, width: 2),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.lang});

  final String lang;

  @override
  Widget build(BuildContext context) {
    Widget item(TreeState s, String key) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Dot(state: s),
            const SizedBox(width: 6),
            Text(tr(lang, key), style: Theme.of(context).textTheme.bodySmall)
          ],
        );
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        item(TreeState.healthy, 'statusHealthy'),
        item(TreeState.sick, 'needsCare'),
        item(TreeState.unconfirmedSick, 'legendUnconfirmed'),
        item(TreeState.noScan, 'legendNoScan'),
      ],
    );
  }
}

/// نافذة "عبّي صف": النوع، الصنف، القطعة، الصف، كم شجرة ومن أي رقم.
Future<({int placed, int created, int skipped})?> fillRowSheet(BuildContext context,
    {required PlantDoctorDb data, required String lang}) {
  final species = PlantNames.species;
  String? kind = data.plants.unplaced().map((p) => p.species).firstOrNull ?? species.firstOrNull;
  final variety = TextEditingController();
  final block = TextEditingController(text: data.plants.placed().map((p) => p.block).lastOrNull ?? 'A');
  final row = TextEditingController();
  final count = TextEditingController();
  final start = TextEditingController(text: '1');
  final formKey = GlobalKey<FormState>();
  String? posInt(String? v) => int.tryParse(v ?? '') is int && int.parse(v!) >= 1 ? null : '≥ 1';
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(lang, 'fillRow'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(tr(lang, 'fillRowHint'), style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  isExpanded: true,
                  items: [for (final s in species) DropdownMenuItem(value: s, child: Text(PlantNames.kind(s, lang)))],
                  onChanged: (v) => setSheet(() => kind = v),
                  validator: (v) => v == null ? '!' : null,
                ),
                TextFormField(
                    controller: variety, maxLength: 80, decoration: InputDecoration(labelText: tr(lang, 'variety'))),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: block,
                        maxLength: 8,
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(labelText: tr(lang, 'fieldBlock')),
                        validator: (v) => normalizeBlock(v) == null ? '!' : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: row,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr(lang, 'fieldRow'), counterText: ''),
                        maxLength: 4,
                        validator: posInt,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: count,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr(lang, 'fillRowCount'), counterText: ''),
                        maxLength: 3,
                        validator: posInt,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: start,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr(lang, 'fillRowStart'), counterText: ''),
                        maxLength: 4,
                        validator: posInt,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      if (!formKey.currentState!.validate()) return;
                      final v = variety.text.trim();
                      final r = guardData(
                        context,
                        lang,
                        () => data.plants.fillRow(
                          species: kind!,
                          name: PlantNames.kind(kind!, lang),
                          block: normalizeBlock(block.text)!,
                          row: int.parse(row.text),
                          count: int.parse(count.text).clamp(1, 500),
                          start: int.parse(start.text),
                          variety: v.isEmpty ? null : v,
                        ),
                      );
                      if (r != null) Navigator.pop(context, r);
                    },
                    child: Text(tr(lang, 'save')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ ملصقات QR

/// ورقة ستيكرات A4 بـ 21 ملصق (3 × 7، كل ملصق 63.5 × 38.1 مم، متل Avery L7160).
class LabelSheet {
  static const pageMm = Size(210, 297);
  static const cols = 3, rows = 7;
  static const labelMm = Size(63.5, 38.1);
  static const pitchXMm = 66.04, pitchYMm = 38.1;
  static const leftMm = 7.21, topMm = 15.15;
  static const perPage = cols * rows;

  /// 150 نقطة بالإنش: كافية للـ QR والكتابة، والصفحة ما بتكبر كتير.
  static const dpi = 150.0;
  static double px(double mm) => mm * dpi / 25.4;
}

/// الكتابة على الملصق: الرمز الكبير (المكان، أو "تفاح #3" إذا ما إلها مكان)، وتحته النوع والصنف.
({String big, String small}) labelText(Plant p, String lang) {
  final kind = PlantNames.title(p, lang);
  final code = p.fieldCode;
  if (code == null) return (big: kind, small: p.variety ?? '');
  return (big: code, small: [kind, if (p.variety != null) p.variety!].join('\n'));
}

/// صفحات PNG للملصقات (كل صفحة 21 ملصق).
Future<List<Uint8List>> renderLabelPages(List<Plant> plants, String lang) async {
  final w = LabelSheet.px(LabelSheet.pageMm.width).round();
  final h = LabelSheet.px(LabelSheet.pageMm.height).round();
  final rtl = lang == 'ar';
  final pages = <Uint8List>[];
  for (var start = 0; start < plants.length; start += LabelSheet.perPage) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = Colors.white);
    final chunk = plants.skip(start).take(LabelSheet.perPage).toList();
    for (var i = 0; i < chunk.length; i++) {
      final col = i % LabelSheet.cols, row = i ~/ LabelSheet.cols;
      final rect = Rect.fromLTWH(
        LabelSheet.px(LabelSheet.leftMm + col * LabelSheet.pitchXMm),
        LabelSheet.px(LabelSheet.topMm + row * LabelSheet.pitchYMm),
        LabelSheet.px(LabelSheet.labelMm.width),
        LabelSheet.px(LabelSheet.labelMm.height),
      );
      _drawLabel(c, rect, chunk[i], lang, rtl);
    }
    final image = await rec.endRecording().toImage(w, h);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    pages.add(bytes!.buffer.asUint8List());
  }
  return pages;
}

void _drawLabel(Canvas c, Rect r, Plant p, String lang, bool rtl) {
  // خط رمادي فاتح للقص (إذا انطبعت على ورق عادي)
  c.drawRRect(
    RRect.fromRectAndRadius(r, Radius.circular(LabelSheet.px(2))),
    Paint()
      ..color = const Color(0xFFDDDDDD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1,
  );
  final pad = LabelSheet.px(3);
  final qrSize = r.height - 2 * pad;
  final qrLeft = rtl ? r.right - pad - qrSize : r.left + pad;
  _drawQr(c, Rect.fromLTWH(qrLeft, r.top + pad, qrSize, qrSize), plantQr(p));

  final textW = r.width - qrSize - 3 * pad;
  final textLeft = rtl ? r.left + pad : qrLeft + qrSize + pad;
  final dir = rtl ? TextDirection.rtl : TextDirection.ltr;
  final text = labelText(p, lang);
  ui.Paragraph para(String s, double sizeMm, FontWeight weight, int lines) {
    final b = ui.ParagraphBuilder(ui.ParagraphStyle(textDirection: dir, maxLines: lines, ellipsis: '…'))
      ..pushStyle(ui.TextStyle(color: Colors.black, fontSize: LabelSheet.px(sizeMm), fontWeight: weight))
      ..addText(s);
    return b.build()..layout(ui.ParagraphConstraints(width: textW));
  }

  final big = para(text.big, text.big.length > 9 ? 3.4 : 4.6, FontWeight.w800, 2);
  final small = para(text.small, 2.9, FontWeight.w500, 3);
  var y = r.top + pad + LabelSheet.px(1);
  c.drawParagraph(big, Offset(textLeft, y));
  y += big.height + LabelSheet.px(1.5);
  if (text.small.isNotEmpty) c.drawParagraph(small, Offset(textLeft, y));
}

void _drawQr(Canvas c, Rect r, String data) {
  final qr = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
  final n = qr.moduleCount;
  final m = r.width / n;
  final paint = Paint()..color = Colors.black;
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      if (qr.isDark(y, x)) c.drawRect(Rect.fromLTWH(r.left + x * m, r.top + y * m, m + 0.6, m + 0.6), paint);
    }
  }
}

/// اختار أي شجر (الكل، قطعة، أو اللي بلا مكان)، شوف الصفحات، واطبع.
class LabelsPage extends StatefulWidget {
  const LabelsPage({super.key, required this.data, required this.lang, this.only});

  final PlantDoctorDb data;
  final String lang;

  /// ملصقات لشجر معيّن بس (مثلاً من صفحة الشجرة).
  final List<Plant>? only;

  @override
  State<LabelsPage> createState() => _LabelsPageState();
}

class _LabelsPageState extends State<LabelsPage> {
  /// '' = الكل، '-' = بلا مكان، غير هيك = القطعة.
  String _filter = '';
  late Future<List<Uint8List>> _pages = _render();

  String t(String key) => tr(widget.lang, key);

  List<Plant> get _plants {
    if (widget.only != null) return widget.only!;
    final placed = widget.data.plants.placed();
    if (_filter == '-') return widget.data.plants.unplaced();
    if (_filter.isNotEmpty) return [for (final p in placed) if (p.block == _filter) p];
    return [...placed, ...widget.data.plants.unplaced()];
  }

  Future<List<Uint8List>> _render() => renderLabelPages(_plants, widget.lang);

  @override
  Widget build(BuildContext context) {
    final blocks = {for (final p in widget.data.plants.placed()) p.block!}.toList();
    final count = _plants.length;
    return Scaffold(
      appBar: AppBar(title: Text(t('printLabels'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('labelsHint'), style: Theme.of(context).textTheme.bodySmall),
                if (widget.only == null)
                  DropdownButton<String>(
                    isExpanded: true,
                    value: _filter,
                    items: [
                      DropdownMenuItem(value: '', child: Text(t('allTrees'))),
                      for (final b in blocks) DropdownMenuItem(value: b, child: Text(t('blockN').replaceAll('{b}', b))),
                      DropdownMenuItem(
                          value: '-',
                          child: Text(t('unplaced').replaceAll('{n}', '${widget.data.plants.unplaced().length}'))),
                    ],
                    onChanged: (v) => setState(() {
                      _filter = v ?? '';
                      _pages = _render();
                    }),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Uint8List>>(
              future: _pages,
              builder: (context, snap) {
                final pages = snap.data;
                if (pages == null) return const Center(child: CircularProgressIndicator());
                return Column(
                  children: [
                    Text(t('pagesN').replaceAll('{n}', '${pages.length}').replaceAll('{k}', '$count')),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          for (final png in pages)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: AspectRatio(
                                aspectRatio: 210 / 297,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(boxShadow: kElevationToShadow[2]),
                                  child: Image.memory(png, fit: BoxFit.contain),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed:
                                pages.isEmpty ? null : () => NativeBridge.printPages('PlantDoctor-labels', pages),
                            icon: const Icon(Icons.print_outlined),
                            label: Text(t('print')),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
