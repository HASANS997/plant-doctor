// شاشة "قرّب على الورقة": المستخدم بيكبّر بإصبعين لحد ما الورقة المريضة تعبّي المربع،
// والتحليل بيصير على اللي جوا المربع بس. مفيد لصور الحقل (أوراق كتير، خلفية، إيدين).

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show MatrixUtils, applyBoxFit;

import 'strings.dart';

/// الجزء الظاهر من الصورة جوا المربع، كنسب من الصورة (0 لـ 1).
/// [transform]: تكبير وتحريك InteractiveViewer، [viewport]: حجم المربع، [image]: حجم الصورة
/// (الصورة معروضة كاملة جوا المربع، BoxFit.contain).
Rect visibleImageRect(Matrix4 transform, Size viewport, Size image) {
  final fitted = applyBoxFit(BoxFit.contain, image, viewport).destination;
  final shown = Alignment.center.inscribe(fitted, Offset.zero & viewport);
  final inverse = Matrix4.inverted(transform);
  final a = MatrixUtils.transformPoint(inverse, Offset.zero);
  final b = MatrixUtils.transformPoint(inverse, Offset(viewport.width, viewport.height));
  double nx(double x) => ((x - shown.left) / shown.width).clamp(0.0, 1.0).toDouble();
  double ny(double y) => ((y - shown.top) / shown.height).clamp(0.0, 1.0).toDouble();
  return Rect.fromLTRB(nx(a.dx), ny(a.dy), nx(b.dx), ny(b.dy));
}

/// بترجّع المنطقة المختارة (Rect كنسب من الصورة)، أو null إذا المستخدم لغى.
class LeafZoomPage extends StatefulWidget {
  const LeafZoomPage({super.key, required this.bytes, required this.lang});

  final Uint8List bytes;
  final String lang;

  @override
  State<LeafZoomPage> createState() => _LeafZoomPageState();
}

class _LeafZoomPageState extends State<LeafZoomPage> {
  final _controller = TransformationController();
  Size? _imageSize;
  Size _viewport = Size.zero;

  String t(String key) => tr(widget.lang, key);

  @override
  void initState() {
    super.initState();
    _readSize();
  }

  /// حجم الصورة متل ما Flutter بيعرضها (بعد تدويرها).
  Future<void> _readSize() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      final size = Size(frame.image.width.toDouble(), frame.image.height.toDouble());
      frame.image.dispose();
      codec.dispose();
      if (mounted) setState(() => _imageSize = size);
    } catch (e) {
      debugPrint('Zoom: could not read the image size: $e');
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() {
    final size = _imageSize;
    if (size == null || _viewport.isEmpty) return;
    Navigator.pop(context, visibleImageRect(_controller.value, _viewport, size));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(t('zoomTitle'))),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.zoom_in, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text(t('zoomHint'))),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        _viewport = constraints.biggest;
                        return DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            border: Border.all(color: scheme.primary, width: 3),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: ColoredBox(
                              color: Colors.black,
                              child: InteractiveViewer(
                                transformationController: _controller,
                                minScale: 1,
                                maxScale: 10,
                                child: SizedBox.fromSize(
                                  size: constraints.biggest,
                                  child: Image.memory(widget.bytes, fit: BoxFit.contain, gaplessPlayback: true),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(t('cancel')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _imageSize == null ? null : _done,
                      icon: const Icon(Icons.search),
                      label: Text(t('analyzePart')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
