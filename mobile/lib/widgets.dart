// بطاقات الواجهة: صورة الورقة، معلومات المرض، "مش ورقة"، صور التأكيد، والتنبيهات.

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show applyBoxFit;

import 'classifier.dart';
import 'disease_info.dart';
import 'native.dart';
import 'strings.dart';

/// كل التطبيق بيوقف فوق بار التلفون السفلي (أزرار الرجوع/الرئيسية). Android 15 بيرسم التطبيق
/// لتحت البار، فمنحط هالمسافة مرة وحدة هون (MaterialApp.builder) بدل كل صفحة لحالها:
/// الصفحات والقوائم السفلية والنوافذ كلها تحت هالـ widget. الكيبورد ما بيتأثّر (Scaffold بيتعامل معه).
class AboveSystemBar extends StatelessWidget {
  const AboveSystemBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(top: false, left: false, right: false, child: child),
      );
}

/// كلمات البحث عن صور ورقة الصنف (بالإنجليزي، فيها نتايج أكتر): "Apple Apple scab leaf".
String googleImagesQuery(PlantClass c) {
  final plant = c.plantName('en');
  final disease = c.diseaseName('en').replaceAll(RegExp(r'\s*\(.*?\)'), '');
  return c.healthy ? 'healthy $plant leaf' : '$plant $disease leaf';
}

/// بيفتح صور Google لورقة هالصنف بالمتصفح.
Future<void> openGoogleImages(BuildContext context, PlantClass c, String lang) async {
  final url = 'https://www.google.com/search?tbm=isch&q=${Uri.encodeQueryComponent(googleImagesQuery(c))}';
  final ok = await NativeBridge.openUrl(url);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr(lang, 'linkFailed'))));
  }
}

/// لما الصورة ما بتشبه ورقة نبات.
class NotLeafCard extends StatelessWidget {
  const NotLeafCard({super.key, required this.lang, required this.onShowAnyway});

  final String lang;
  final VoidCallback onShowAnyway;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.image_not_supported_outlined, color: theme.colorScheme.tertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(lang, 'notLeafTitle'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(tr(lang, 'notLeafBody')),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(onPressed: onShowAnyway, child: Text(tr(lang, 'showAnyway'))),
            ),
          ],
        ),
      ),
    );
  }
}

/// صورة الورقة كاملة، ومعها المربعات اللي انحللت (زوم تلقائي أو جزء اختاره المستخدم):
/// الأبيض هو الأوضح، والأصفر الباقي، والصورة برّا الأبيض بتغمق شوي.
class FocusPhoto extends StatelessWidget {
  const FocusPhoto({super.key, required this.bytes, this.imageSize, this.boxes = const []});

  final Uint8List bytes;

  /// حجم الصورة (لنعرف وين بتنرسم جوا المربع). null = منعرض الصورة بس.
  final Size? imageSize;

  /// المربعات كنسب من الصورة (0 لـ 1)، الأوضح أول.
  final List<Rect> boxes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final photo = Image.memory(
      bytes,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) =>
          Center(child: Icon(Icons.broken_image_outlined, size: 48, color: scheme.onSurfaceVariant)),
    );
    final size = imageSize;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: size == null || size.isEmpty || boxes.isEmpty
          ? SizedBox.expand(child: photo)
          : LayoutBuilder(
              builder: (context, constraints) {
                final view = constraints.biggest;
                final fitted = applyBoxFit(BoxFit.contain, size, view).destination;
                final shown = Alignment.center.inscribe(fitted, Offset.zero & view);
                return Stack(
                  fit: StackFit.expand,
                  children: [photo, CustomPaint(painter: _FocusPainter(shown, boxes))],
                );
              },
            ),
    );
  }
}

class _FocusPainter extends CustomPainter {
  _FocusPainter(this.shown, this.boxes);

  /// وين الصورة مرسومة جوا المربع.
  final Rect shown;
  final List<Rect> boxes;

  Rect _toView(Rect r) => Rect.fromLTRB(
        shown.left + r.left * shown.width,
        shown.top + r.top * shown.height,
        shown.left + r.right * shown.width,
        shown.top + r.bottom * shown.height,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final main = _toView(boxes.first);
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(shown)
      ..addRect(main);
    canvas.drawPath(outside, Paint()..color = const Color(0x80000000));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFFFFD600);
    for (final b in boxes.skip(1)) {
      canvas.drawRect(_toView(b).deflate(1), line);
    }
    line
      ..strokeWidth = 3
      ..color = Colors.white;
    canvas.drawRect(main.deflate(1.5), line);
  }

  @override
  bool shouldRepaint(_FocusPainter old) => old.shown != shown || !listEquals(old.boxes, boxes);
}

/// "أكّد التشخيص": صور إضافية لأوراق تانية من نفس النبتة (اختياري).
class ConfirmPhotosCard extends StatelessWidget {
  const ConfirmPhotosCard({
    super.key,
    required this.lang,
    required this.thumbnails,
    required this.canAdd,
    required this.onCamera,
    required this.onGallery,
  });

  final String lang;

  /// صور صغيرة للصور اللي انحسبت (الأساسية أول).
  final List<Uint8List> thumbnails;
  final bool canAdd;
  final VoidCallback? onCamera;
  final VoidCallback? onGallery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.add_a_photo_outlined, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(lang, 'confirmTitle'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(tr(lang, 'confirmBody')),
            if (thumbnails.length > 1) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 56,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: thumbnails.length,
                  separatorBuilder: (context, i) => const SizedBox(width: 8),
                  itemBuilder: (context, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(thumbnails[i], width: 56, height: 56, fit: BoxFit.cover),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (canAdd)
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onCamera,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(tr(lang, 'camera')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onGallery,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: Text(tr(lang, 'gallery')),
                    ),
                  ),
                ],
              )
            else
              Text(tr(lang, 'extrasMax'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// نوع المرض، أعراضه، ونصايح عامة.
class DiseaseInfoCard extends StatelessWidget {
  const DiseaseInfoCard({
    super.key,
    required this.info,
    required this.book,
    required this.healthy,
    required this.lang,
  });

  final DiseaseInfo info;
  final DiseaseInfoBook book;
  final bool healthy;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(healthy ? Icons.spa_outlined : Icons.menu_book_outlined, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(lang, healthy ? 'careTips' : 'aboutDisease'),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (!healthy) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  book.typeName(info.type, lang),
                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(info.symptomsIn(lang)),
            const SizedBox(height: 12),
            if (!healthy) Text(tr(lang, 'whatToDo'), style: theme.textTheme.labelLarge),
            if (!healthy) const SizedBox(height: 6),
            for (final tip in info.tipsIn(lang))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.check, size: 16, color: scheme.primary),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tip)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ],
      ),
    );
  }
}

class ProgressLine extends StatelessWidget {
  const ProgressLine({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Text(text),
        ],
      ),
    );
  }
}
