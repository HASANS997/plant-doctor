// شاشة البداية جوا التطبيق: بتكمّل شاشة Android (نفس اللون ونفس الأيقونة بنفس المكان)
// وبتضل لحد ما يجهز الموديل.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const splashGreen = Color(0xFF2E7D32); // نفس @color/splash_background

class SplashView extends StatefulWidget {
  const SplashView({super.key, required this.title, required this.status, required this.tagline});

  final String title;
  final String status;
  final String tagline;

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    // الاسم والنص بيطلعوا تدريجياً من تحت الأيقونة
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..forward();
    _fade = CurvedAnimation(parent: _c, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(0, 0.25), end: Offset.zero)
        .animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Material(
        color: splashGreen,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            children: [
              // الأيقونة بنفس حجم ومكان أيقونة شاشة Android (288dp بالنص)
              Center(child: Image.asset('assets/splash_logo.png', width: 288, height: 288)),
              Positioned(
                left: 24,
                right: 24,
                top: box.maxHeight / 2 + 112,
                child: FadeTransition(
                  opacity: _fade,
                  child: SlideTransition(
                    position: _slide,
                    child: Column(
                      children: [
                        Text(
                          widget.title,
                          textAlign: TextAlign.center,
                          style: text.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 20),
                        const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white70),
                        ),
                        const SizedBox(height: 10),
                        Text(widget.status, style: text.bodyMedium?.copyWith(color: Colors.white70)),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: FadeTransition(
                      opacity: _fade,
                      child: Text(
                        widget.tagline,
                        textAlign: TextAlign.center,
                        style: text.bodySmall?.copyWith(color: Colors.white60, letterSpacing: 0.3),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
