// بطاقات شاشة التشخيص: النتيجة، خطر المرض، الاحتمالات، وخطوات العلاج (طبيعي / كيميائي).
// بتستعملها شاشة النتيجة وشاشة تفاصيل الفحص بالسجل.

import 'package:flutter/material.dart';

import 'classifier.dart';
import 'strings.dart';
import 'theme.dart';
import 'treatments.dart';
import 'widgets.dart';

/// خطر المرض = مجموع احتمالات كل الأصناف المريضة (0 لـ 1).
double diseaseRisk(List<Prediction> predictions) =>
    predictions.where((p) => !p.cls.healthy).fold(0.0, (a, p) => a + p.probability).clamp(0.0, 1.0);

/// منخفض / متوسط / عالي.
String riskLevelKey(double risk) => risk < 0.3 ? 'riskLow' : (risk < 0.7 ? 'riskMedium' : 'riskHigh');

class DiagnosisCard extends StatelessWidget {
  const DiagnosisCard({
    super.key,
    required this.results,
    required this.lang,
    this.notLeafWarning = false,
    this.timing,
    this.photos = 1,
    this.agree = 1,
    this.focus = FocusMode.whole,
  });

  final List<Prediction> results;
  final String lang;
  final bool notLeafWarning;
  final String? timing;

  /// كم صورة انحسبت، وكم وحدة منهم متفقة مع النتيجة.
  final int photos;
  final int agree;

  /// شو انحلل من الصورة الأساسية: كاملة، زوم تلقائي، أو جزء اختاره المستخدم.
  final FocusMode focus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final best = results.first;
    final healthy = best.cls.healthy;
    final color = healthy ? StatusColors.healthy(theme.brightness) : StatusColors.disease(theme.brightness);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notLeafWarning) ...[
              Notice(icon: Icons.info_outline, text: tr(lang, 'notLeafNote'), color: scheme.tertiary),
              const SizedBox(height: 8),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StatusPill(
                        text: tr(lang, healthy ? 'healthy' : 'disease'),
                        color: color,
                        icon: healthy ? Icons.check_circle : Icons.warning_amber_rounded,
                      ),
                      const SizedBox(height: 10),
                      Text(best.cls.plantName(lang),
                          style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 2),
                      Text(best.cls.diseaseName(lang), style: theme.textTheme.headlineSmall),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _ConfidenceRing(value: best.probability, color: color, label: tr(lang, 'confidence')),
              ],
            ),
            if (focus != FocusMode.whole) ...[
              const SizedBox(height: 10),
              Notice(
                icon: focus == FocusMode.zoom ? Icons.zoom_in : Icons.crop,
                text: tr(lang, focus == FocusMode.zoom ? 'zoomNote' : 'manualNote'),
                color: scheme.primary,
              ),
            ],
            if (photos > 1) ...[
              const SizedBox(height: 6),
              Text(
                tr(lang, 'photos').replaceAll('{k}', '$agree').replaceAll('{n}', '$photos'),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
            if (agree < photos) Notice(icon: Icons.compare_arrows, text: tr(lang, 'disagree'), color: scheme.error),
            if (best.probability < 0.6) ...[
              const SizedBox(height: 6),
              Notice(icon: Icons.info_outline, text: tr(lang, 'low'), color: scheme.tertiary),
              if (focus != FocusMode.manual)
                Notice(icon: Icons.lightbulb_outline, text: tr(lang, 'pickTip'), color: scheme.primary),
            ],
            if (timing != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.timer_outlined, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(timing!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConfidenceRing extends StatelessWidget {
  const _ConfidenceRing({required this.value, required this.color, required this.label});

  final double value;
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 76,
      height: 76,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => Stack(
          fit: StackFit.expand,
          children: [
            CircularProgressIndicator(
              value: v,
              strokeWidth: 7,
              strokeCap: StrokeCap.round,
              color: color,
              backgroundColor: color.withValues(alpha: 0.15),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${(v * 100).round()}%', style: theme.textTheme.titleMedium?.copyWith(color: color)),
                  Text(label, style: theme.textTheme.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// شريط خطر المرض: متدرّج من الأخضر للأحمر، مع علامة عند النسبة.
class RiskCard extends StatelessWidget {
  const RiskCard({super.key, required this.risk, required this.lang});

  final double risk;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = theme.brightness;
    final levelColor = risk < 0.3
        ? StatusColors.healthy(b)
        : (risk < 0.7 ? StatusColors.warning(b) : StatusColors.disease(b));
    final small = theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(tr(lang, 'diseaseRisk'), style: theme.textTheme.titleMedium)),
                Text('${(risk * 100).round()}%', style: theme.textTheme.titleMedium?.copyWith(color: levelColor)),
                const SizedBox(width: 8),
                StatusPill(text: tr(lang, riskLevelKey(risk)), color: levelColor),
              ],
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, box) => TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: risk),
                duration: const Duration(milliseconds: 800),
                curve: Curves.easeOutCubic,
                builder: (context, v, _) => SizedBox(
                  height: 18,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: AlignmentDirectional.centerStart,
                    children: [
                      Container(
                        height: 10,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [StatusColors.healthy(b), StatusColors.warning(b), StatusColors.disease(b)],
                          ),
                        ),
                      ),
                      PositionedDirectional(
                        start: (box.maxWidth - 18) * v,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: theme.cardTheme.color,
                            shape: BoxShape.circle,
                            border: Border.all(color: levelColor, width: 4),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(tr(lang, 'riskLow'), style: small),
                const Spacer(),
                Text(tr(lang, 'riskMedium'), style: small),
                const Spacer(),
                Text(tr(lang, 'riskHigh'), style: small),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// أعلى 3 احتمالات بأشرطة.
class BreakdownCard extends StatelessWidget {
  const BreakdownCard({super.key, required this.results, required this.lang});

  final List<Prediction> results;
  final String lang;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr(lang, 'breakdown'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final p in results.take(3))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(p.cls.label(lang), style: theme.textTheme.bodyMedium)),
                        const SizedBox(width: 8),
                        Text(percent(p.probability), style: theme.textTheme.labelLarge),
                      ],
                    ),
                    const SizedBox(height: 6),
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: p.probability),
                      duration: const Duration(milliseconds: 700),
                      curve: Curves.easeOutCubic,
                      builder: (context, v, _) => LinearProgressIndicator(
                        value: v,
                        borderRadius: BorderRadius.circular(6),
                        color: p.cls.healthy
                            ? StatusColors.healthy(theme.brightness)
                            : StatusColors.disease(theme.brightness),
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

/// خطوات العلاج السريعة: طبيعي أو كيميائي.
class TreatmentCard extends StatefulWidget {
  const TreatmentCard({super.key, required this.type, required this.lang});

  /// نوع المرض من disease_info.json (fungus, bacteria, ...).
  final String type;
  final String lang;

  @override
  State<TreatmentCard> createState() => _TreatmentCardState();
}

class _TreatmentCardState extends State<TreatmentCard> {
  String _kind = 'natural';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lang = widget.lang;
    final steps = treatmentSteps(widget.type, _kind, lang);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.healing_outlined, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(tr(lang, 'treatment'), style: theme.textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'natural', icon: const Icon(Icons.eco_outlined), label: Text(tr(lang, 'natural'))),
                  ButtonSegment(
                      value: 'chemical', icon: const Icon(Icons.science_outlined), label: Text(tr(lang, 'chemical'))),
                ],
                selected: {_kind},
                // بلا علامة ✓: الأيقونة واللون كافيين، والمكان ضيق على الموبايل
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _kind = s.first),
              ),
            ),
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Column(
                key: ValueKey(_kind),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, step) in steps.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 12,
                            backgroundColor: scheme.primaryContainer,
                            child: Text('${i + 1}',
                                style: theme.textTheme.labelSmall?.copyWith(color: scheme.onPrimaryContainer)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(step)),
                        ],
                      ),
                    ),
                  if (_kind == 'chemical')
                    Notice(icon: Icons.shield_outlined, text: tr(lang, 'chemicalNote'), color: scheme.tertiary),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
