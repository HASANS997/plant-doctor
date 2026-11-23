// الألوان والثيم (فاتح وغامق)، وعناصر الزجاج (glassmorphism) اللي بتستعملها كل الشاشات.

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// أخضر الورق، نفس لون شاشة البداية.
const brandGreen = Color(0xFF2E7D32);

/// ألوان الحالات: سليمة، مرض، ومش متأكد.
class StatusColors {
  static Color healthy(Brightness b) => b == Brightness.dark ? const Color(0xFF81C784) : const Color(0xFF2E7D32);
  static Color disease(Brightness b) => b == Brightness.dark ? const Color(0xFFFFB74D) : const Color(0xFFE65100);
  static Color warning(Brightness b) => b == Brightness.dark ? const Color(0xFFFFE082) : const Color(0xFFB28704);

  // فوق الكاميرا الخلفية دايماً غامقة، فمنستعمل الألوان الفاتحة
  static const liveHealthy = Color(0xFF69F0AE);
  static const liveDisease = Color(0xFFFFAB40);
  static const liveWarning = Color(0xFFFFE57F);
  static const liveNeutral = Colors.white;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brandGreen,
    brightness: brightness,
    surface: dark ? const Color(0xFF0F1712) : const Color(0xFFF5F9F3),
  );
  final base = ThemeData(colorScheme: scheme, brightness: brightness);
  final text = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.5),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
    titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
    titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
  );
  final rounded16 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      color: dark ? const Color(0xFF17221B) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.5)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(0, 52), shape: rounded16, textStyle: text.labelLarge),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), shape: rounded16, textStyle: text.labelLarge),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: rounded16)),
    chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder()),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(shape: rounded16, minimumSize: const Size(0, 44)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: rounded16,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      showDragHandle: true,
    ),
    dialogTheme: DialogThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28))),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearTrackColor: scheme.surfaceContainerHighest,
      linearMinHeight: 8,
    ),
  );
}

/// لوح زجاجي: خلفية مغبّشة ونص شفافة مع حد فاتح.
/// [tint] null = حسب الثيم؛ فوق الكاميرا منمرّق لون غامق.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding = const EdgeInsets.all(16),
    this.tint,
    this.blur = 18,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = tint ?? (dark ? const Color(0xFF17221B) : Colors.white).withValues(alpha: dark ? 0.55 : 0.6);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.08 : 0.35)),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// زر دائري زجاجي فوق الكاميرا.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, required this.onPressed, this.tooltip, this.active = false});

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: 28,
      padding: EdgeInsets.zero,
      tint: (active ? Colors.white : Colors.black).withValues(alpha: active ? 0.85 : 0.3),
      child: IconButton(
        icon: Icon(icon),
        color: active ? Colors.black87 : Colors.white,
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }
}

/// خلفية خفيفة بلون الطبيعة (تدرّج أخضر من فوق) للشاشة الرئيسية.
class NatureBackground extends StatelessWidget {
  const NatureBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, 0.45],
          colors: [
            dark ? const Color(0xFF1B3A24) : const Color(0xFFDDEFD8),
            scheme.surface,
          ],
        ),
      ),
      child: child,
    );
  }
}

/// عنوان قسم صغير، مع زر اختياري بآخر السطر.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(top: 20, bottom: 8, start: 4),
      child: Row(
        children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

/// شارة الحالة (سليمة / مرض) بلون خفيف.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
