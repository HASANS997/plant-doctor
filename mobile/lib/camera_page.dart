// شاشة الكاميرا المباشرة: المعاينة على كامل الشاشة، مربع حوالين الورقة بيتحرك معها، ولوح زجاجي تحت
// بيقول شو شايف الموديل هلق. لما تصوّر، الصورة بترجع للشاشة اللي فتحتها وبتنحلل بالتحليل الكامل.

import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'classifier.dart';
import 'live/frame_analysis.dart';
import 'live/live_scan_controller.dart';
import 'strings.dart';
import 'theme.dart';

/// بيرجع صورة (bytes) أو null إذا سكّرت.
class LiveCameraPage extends StatefulWidget {
  const LiveCameraPage({super.key, required this.classifier, required this.lang});

  final Classifier classifier;
  final String lang;

  static Future<Uint8List?> open(BuildContext context, Classifier classifier, String lang) =>
      Navigator.push<Uint8List>(
        context,
        PageRouteBuilder<Uint8List>(
          pageBuilder: (_, __, ___) => LiveCameraPage(classifier: classifier, lang: lang),
          transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
          transitionDuration: const Duration(milliseconds: 250),
        ),
      );

  @override
  State<LiveCameraPage> createState() => _LiveCameraPageState();
}

class _LiveCameraPageState extends State<LiveCameraPage> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CameraController? _camera;
  LiveScanController? _live;
  bool _liveFailed = false;
  bool _denied = false;
  bool _cameraFailed = false;
  bool _torch = false;
  bool _capturing = false;
  Offset? _focus; // مكان آخر ضغطة تركيز (كنسب)
  Timer? _focusTimer;
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat();

  String t(String key) => tr(widget.lang, key);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // المربع والإطار محسوبين للوضع العمودي
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    LiveScanController.create(widget.classifier).then((c) {
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _live = c);
    }).catchError((Object e) {
      debugPrint('Live scan unavailable: $e');
      if (mounted) setState(() => _liveFailed = true);
    });
    _startCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setPreferredOrientations(const []);
    _focusTimer?.cancel();
    _sweep.dispose();
    _camera?.dispose();
    _live?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // الكاميرا لازم تتسكّر لما التطبيق يروح للخلفية (أو يفتح المعرض)، وترجع لما يرجع
    final c = _camera;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      if (c == null) return;
      _camera = null;
      _torch = false;
      if (mounted) setState(() {});
      c.dispose();
    } else if (state == AppLifecycleState.resumed && c == null && !_capturing) {
      _startCamera();
    }
  }

  Future<void> _startCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('NoCamera', 'No camera found');
      final back = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cameras.first);
      final c = CameraController(back, ResolutionPreset.high, enableAudio: false, imageFormatGroup: liveImageFormat);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      try {
        await c.setFlashMode(FlashMode.off);
      } catch (_) {} // بعض الموبايلات ما فيها فلاش
      await c.startImageStream((image) => _live?.onImage(image, c.description.sensorOrientation));
      setState(() {
        _camera = c;
        _cameraFailed = false;
        _denied = false;
      });
    } on CameraException catch (e) {
      debugPrint('Camera failed: ${e.code} ${e.description}');
      if (!mounted) return;
      setState(() {
        _denied = e.code.contains('AccessDenied') || e.code.contains('Restricted') || e.code.contains('Permission');
        _cameraFailed = !_denied;
      });
    } catch (e) {
      debugPrint('Camera failed: $e');
      if (mounted) setState(() => _cameraFailed = true);
    }
  }

  Future<void> _capture() async {
    final c = _camera;
    if (c == null || !c.value.isInitialized || _capturing) return;
    HapticFeedback.mediumImpact();
    setState(() => _capturing = true);
    _live?.pause();
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
      final file = await c.takePicture();
      final bytes = await file.readAsBytes();
      if (mounted) Navigator.pop(context, bytes);
    } catch (e) {
      debugPrint('Capture failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cameraError'))));
      setState(() => _capturing = false);
      _live?.resume();
      try {
        await c.startImageStream((image) => _live?.onImage(image, c.description.sensorOrientation));
      } catch (_) {}
    }
  }

  Future<void> _pickFromGallery() async {
    if (_capturing) return;
    final picked =
        await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1280, maxHeight: 1280, imageQuality: 95);
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    if (mounted) Navigator.pop(context, bytes);
  }

  Future<void> _toggleTorch() async {
    final c = _camera;
    if (c == null) return;
    try {
      await c.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      setState(() => _torch = !_torch);
    } catch (e) {
      debugPrint('Torch failed: $e');
    }
  }

  void _setFocus(Offset normalized) {
    final c = _camera;
    if (c == null) return;
    c.setFocusPoint(normalized).catchError((Object _) {});
    c.setExposurePoint(normalized).catchError((Object _) {});
    _focusTimer?.cancel();
    setState(() => _focus = normalized);
    _focusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focus = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _camera;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (c != null && c.value.isInitialized)
              _preview(c)
            else if (_denied || _cameraFailed)
              _problem()
            else
              const Center(child: CircularProgressIndicator(color: Colors.white70)),
            _topBar(),
            if (!_denied && !_cameraFailed) _bottom(),
          ],
        ),
      ),
    );
  }

  Widget _preview(CameraController c) {
    final ps = c.value.previewSize;
    if (ps == null) return const SizedBox.expand();
    // previewSize بالعرض (landscape)، والشاشة واقفة
    final w = min(ps.width, ps.height), h = max(ps.width, ps.height);
    return SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: w,
          height: h,
          child: GestureDetector(
            onTapUp: (d) => _setFocus(Offset(d.localPosition.dx / w, d.localPosition.dy / h)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(c),
                _overlay(previewAspect: w / h),
                if (_focus != null)
                  Positioned(
                    left: _focus!.dx * w - 36,
                    top: _focus!.dy * h - 36,
                    child: IgnorePointer(
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 2),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _overlay({required double previewAspect}) {
    final live = _live;
    if (live == null) return IgnorePointer(child: CustomPaint(painter: _GuidePainter(_sweep, Colors.white)));
    return IgnorePointer(
      child: ValueListenableBuilder<LiveScanState>(
        valueListenable: live,
        builder: (context, s, _) {
          final box = s.box;
          final color = _statusColor(s.status);
          if (box == null) return CustomPaint(painter: _GuidePainter(_sweep, color));
          final shown = frameToPreview(box, s.frameAspect, previewAspect);
          return LayoutBuilder(builder: (context, size) {
            final rect = Rect.fromLTRB(shown.l * size.maxWidth, shown.t * size.maxHeight, shown.r * size.maxWidth,
                shown.b * size.maxHeight);
            return TweenAnimationBuilder<Rect?>(
              tween: RectTween(end: rect),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              builder: (context, r, _) => Stack(
                children: [
                  Positioned.fill(child: CustomPaint(painter: _LeafBoxPainter(r ?? rect, color))),
                  if (s.best != null && s.status != LiveStatus.moveCloser)
                    Positioned(
                      left: (r ?? rect).left,
                      top: max(0, (r ?? rect).top - 34),
                      child: _BoxChip(
                        color: color,
                        text: s.hasResult
                            ? '${s.best!.diseaseName(widget.lang)} · ${(s.confidence * 100).round()}%'
                            : '${(s.confidence * 100).round()}%',
                      ),
                    ),
                ],
              ),
            );
          });
        },
      ),
    );
  }

  Widget _topBar() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GlassIconButton(icon: Icons.close, tooltip: t('close'), onPressed: () => Navigator.pop(context)),
            const Spacer(),
            Glass(
              radius: 20,
              tint: Colors.black.withValues(alpha: 0.3),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _LiveDot(active: _live != null && !_capturing),
                  const SizedBox(width: 8),
                  Text(t('liveTitle'),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
                ],
              ),
            ),
            const Spacer(),
            GlassIconButton(
              icon: _torch ? Icons.flashlight_on : Icons.flashlight_off_outlined,
              tooltip: t('flash'),
              active: _torch,
              onPressed: _camera == null ? null : _toggleTorch,
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottom() {
    final live = _live;
    final panel = live == null
        ? _LivePanel(state: LiveScanState(status: LiveStatus.starting), lang: widget.lang, unavailable: _liveFailed)
        : ValueListenableBuilder<LiveScanState>(
            valueListenable: live,
            builder: (context, s, _) => _LivePanel(state: s, lang: widget.lang),
          );
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(onTap: _capture, child: panel),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  GlassIconButton(icon: Icons.photo_library_outlined, tooltip: t('gallery'), onPressed: _pickFromGallery),
                  live == null
                      ? _Shutter(color: Colors.white, busy: _capturing, onTap: _capture, tooltip: t('capture'))
                      : ValueListenableBuilder<LiveScanState>(
                          valueListenable: live,
                          builder: (context, s, _) => _Shutter(
                            color: s.hasResult ? _statusColor(s.status) : Colors.white,
                            busy: _capturing,
                            onTap: _capture,
                            tooltip: t('capture'),
                          ),
                        ),
                  // نفس عرض زر المعرض، ليضل زر التصوير بالنص
                  const SizedBox(width: 48),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _problem() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Glass(
          tint: Colors.white.withValues(alpha: 0.1),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_denied ? Icons.no_photography_outlined : Icons.error_outline, color: Colors.white, size: 48),
              const SizedBox(height: 12),
              Text(
                t(_denied ? 'cameraDenied' : 'cameraError'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _pickFromGallery,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(t('gallery')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _statusColor(LiveStatus s) => switch (s) {
      LiveStatus.healthy => StatusColors.liveHealthy,
      LiveStatus.disease => StatusColors.liveDisease,
      LiveStatus.tooDark || LiveStatus.tooBright || LiveStatus.moveCloser || LiveStatus.unsure => StatusColors.liveWarning,
      _ => StatusColors.liveNeutral,
    };

/// اللوح الزجاجي تحت: الحالة، النص، وشريط الثقة.
class _LivePanel extends StatelessWidget {
  const _LivePanel({required this.state, required this.lang, this.unavailable = false});

  final LiveScanState state;
  final String lang;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    String t(String key) => tr(lang, key);
    final s = state;
    final color = _statusColor(s.status);
    final pct = percent(s.confidence);
    final best = s.best;
    final (IconData icon, String title, String subtitle) = unavailable
        ? (Icons.photo_camera_outlined, t('liveUnavailable'), t('liveHint'))
        : switch (s.status) {
            LiveStatus.starting => (Icons.hourglass_top, t('liveStarting'), t('liveHint')),
            LiveStatus.scanning => (Icons.center_focus_weak, t('liveScanning'), t('liveHint')),
            LiveStatus.noLeaf => (Icons.eco_outlined, t('liveNoLeaf'), t('liveHint')),
            LiveStatus.tooDark => (Icons.flashlight_on_outlined, t('liveTooDark'), ''),
            LiveStatus.tooBright => (Icons.wb_sunny_outlined, t('liveTooBright'), ''),
            LiveStatus.moveCloser => (Icons.zoom_in, t('liveMoveCloser'), ''),
            LiveStatus.unsure => (Icons.help_outline, t('liveUnsure'), best == null ? '' : '${best.label(lang)} · $pct'),
            LiveStatus.healthy => (
                Icons.check_circle,
                t('liveHealthy').replaceAll('{p}', pct),
                '${best?.plantName(lang) ?? ''} · ${t('liveTapToDiagnose')}',
              ),
            LiveStatus.disease => (
                Icons.warning_amber_rounded,
                t('liveDisease').replaceAll('{d}', best?.diseaseName(lang) ?? ''),
                '${best?.plantName(lang) ?? ''} · $pct · ${t('liveTapToDiagnose')}',
              ),
          };
    final showBar = best != null && s.status != LiveStatus.noLeaf;

    return Glass(
      radius: 28,
      tint: Colors.black.withValues(alpha: 0.38),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.18), shape: BoxShape.circle),
                child: s.status == LiveStatus.scanning || s.status == LiveStatus.starting
                    ? Padding(
                        padding: const EdgeInsets.all(11),
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: color),
                      )
                    : Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  layoutBuilder: (current, previous) =>
                      Stack(alignment: AlignmentDirectional.centerStart, children: [...previous, if (current != null) current]),
                  child: Column(
                    key: ValueKey('${s.status}${best?.id}'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (s.hasResult) Icon(Icons.chevron_right, color: Colors.white.withValues(alpha: 0.8)),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: showBar
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: s.confidence),
                      duration: const Duration(milliseconds: 250),
                      builder: (context, v, _) => LinearProgressIndicator(
                        value: v,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(4),
                        color: color,
                        backgroundColor: Colors.white.withValues(alpha: 0.15),
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _Shutter extends StatelessWidget {
  const _Shutter({required this.color, required this.busy, required this.onTap, required this.tooltip});

  final Color color;
  final bool busy;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: GestureDetector(
          onTap: busy ? null : onTap,
          child: Container(
            width: 78,
            height: 78,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(18),
                      child: CircularProgressIndicator(strokeWidth: 3, color: Colors.black54),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _BoxChip extends StatelessWidget {
  const _BoxChip({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      constraints: const BoxConstraints(maxWidth: 260),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w700, fontSize: 13),
      ),
    );
  }
}

/// نقطة "مباشر" بتنبض.
class _LiveDot extends StatefulWidget {
  const _LiveDot({required this.active});

  final bool active;

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: widget.active ? Tween(begin: 0.35, end: 1.0).animate(_c) : const AlwaysStoppedAnimation(0.4),
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: widget.active ? StatusColors.liveHealthy : Colors.white54,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// زوايا المربع حوالين الورقة، مع تعبئة خفيفة.
class _LeafBoxPainter extends CustomPainter {
  _LeafBoxPainter(this.rect, this.color);

  final Rect rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(22));
    canvas.drawRRect(rr, Paint()..color = color.withValues(alpha: 0.08));
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = color.withValues(alpha: 0.35),
    );
    _corners(canvas, rect, color, min(rect.width, rect.height) * 0.22);
  }

  @override
  bool shouldRepaint(_LeafBoxPainter old) => old.rect != rect || old.color != color;
}

/// قبل ما نلاقي ورقة: إطار بالنص مع خط بيمسح لتحت وفوق.
class _GuidePainter extends CustomPainter {
  _GuidePainter(this.sweep, this.color) : super(repaint: sweep);

  final Animation<double> sweep;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width * 0.68;
    final rect = Rect.fromCenter(center: size.center(Offset.zero).translate(0, -size.height * 0.06), width: side, height: side);
    _corners(canvas, rect, color.withValues(alpha: 0.85), side * 0.16);
    final y = rect.top + rect.height * (0.5 - 0.5 * cos(sweep.value * 2 * pi));
    final line = Rect.fromLTWH(rect.left + 12, y - 1, rect.width - 24, 2);
    canvas.drawRect(
      line.inflate(10),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.25), color.withValues(alpha: 0)],
        ).createShader(line.inflate(10)),
    );
    canvas.drawRect(line, Paint()..color = color.withValues(alpha: 0.7));
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.color != color;
}

void _corners(Canvas canvas, Rect r, Color color, double len) {
  final p = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4
    ..strokeCap = StrokeCap.round
    ..color = color;
  const rad = 18.0;
  final path = Path()
    // فوق يسار
    ..moveTo(r.left, r.top + len)
    ..lineTo(r.left, r.top + rad)
    ..arcToPoint(Offset(r.left + rad, r.top), radius: const Radius.circular(rad))
    ..lineTo(r.left + len, r.top)
    // فوق يمين
    ..moveTo(r.right - len, r.top)
    ..lineTo(r.right - rad, r.top)
    ..arcToPoint(Offset(r.right, r.top + rad), radius: const Radius.circular(rad))
    ..lineTo(r.right, r.top + len)
    // تحت يمين
    ..moveTo(r.right, r.bottom - len)
    ..lineTo(r.right, r.bottom - rad)
    ..arcToPoint(Offset(r.right - rad, r.bottom), radius: const Radius.circular(rad))
    ..lineTo(r.right - len, r.bottom)
    // تحت يسار
    ..moveTo(r.left + len, r.bottom)
    ..lineTo(r.left + rad, r.bottom)
    ..arcToPoint(Offset(r.left, r.bottom - rad), radius: const Radius.circular(rad))
    ..lineTo(r.left, r.bottom - len);
  canvas.drawPath(path, p);
}
