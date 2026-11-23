// شاشة العرض الحراري: الصورة بألوان الكاميرا الحرارية، مع شريط للمزج مع الصورة الأصلية.


import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'strings.dart';
import 'theme.dart';
import 'thermal.dart';
import 'widgets.dart';

class ThermalPage extends StatefulWidget {
  const ThermalPage({super.key, required this.bytes, required this.lang, this.onRendered});

  final Uint8List bytes;
  final String lang;

  /// بعد ما تجهز الصورة الحرارية (مثلاً لتنحفظ مع الفحص).
  final void Function(ThermalResult result)? onRendered;

  static Future<void> open(BuildContext context, Uint8List bytes, String lang,
          {void Function(ThermalResult result)? onRendered}) =>
      Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => ThermalPage(bytes: bytes, lang: lang, onRendered: onRendered)),
      );

  @override
  State<ThermalPage> createState() => _ThermalPageState();
}

class _ThermalPageState extends State<ThermalPage> {
  ThermalResult? _result;
  bool _failed = false;
  double _blend = 1; // 1 = حراري كامل، 0 = الصورة الأصلية

  String t(String key) => tr(widget.lang, key);

  @override
  void initState() {
    super.initState();
    compute(renderThermal, widget.bytes).then(
      (r) {
        widget.onRendered?.call(r);
        if (mounted) setState(() => _result = r);
      },
      onError: (Object _) {
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final b = Theme.of(context).brightness;
    final r = _result;
    final noLeaf = r != null && r.leafShare < 0.03;
    return Scaffold(
      appBar: AppBar(title: Text(t('thermalView'))),
      body: ListView(
        padding: padBottom(context, const EdgeInsets.fromLTRB(16, 0, 16, 24)),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: ColoredBox(
              color: Colors.black,
              child: r == null
                  ? AspectRatio(
                      aspectRatio: 1,
                      child: Center(
                        child: _failed
                            ? Icon(Icons.broken_image_outlined, color: scheme.error, size: 48)
                            : const CircularProgressIndicator(),
                      ),
                    )
                  : Stack(
                      children: [
                        Image.memory(r.photo, width: double.infinity, fit: BoxFit.fitWidth, gaplessPlayback: true),
                        Positioned.fill(
                          child: Opacity(
                            opacity: _blend,
                            child: Image.memory(r.thermal, fit: BoxFit.fitWidth, gaplessPlayback: true),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
          if (_failed) Notice(icon: Icons.broken_image_outlined, text: t('imageError'), color: scheme.error),
          if (r != null) ...[
            const SizedBox(height: 12),
            const _Legend(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Text(t('thermalCooler'), style: Theme.of(context).textTheme.labelMedium),
                  const Spacer(),
                  Text(t('thermalWarmer'), style: Theme.of(context).textTheme.labelMedium),
                ],
              ),
            ),
            Row(
              children: [
                const Icon(Icons.photo_outlined, size: 20),
                Expanded(
                  child: Slider(
                    value: _blend,
                    onChanged: (v) => setState(() => _blend = v),
                    semanticFormatterCallback: (v) => '${t('thermalBlend')} ${(v * 100).round()}%',
                  ),
                ),
                const Icon(Icons.thermostat, size: 20),
              ],
            ),
            if (noLeaf)
              Notice(icon: Icons.eco_outlined, text: t('thermalNoLeaf'), color: StatusColors.warning(b))
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        r.warmShare >= 0.25 ? Icons.local_fire_department_outlined : Icons.ac_unit,
                        color: r.warmShare >= 0.25 ? StatusColors.disease(b) : StatusColors.healthy(b),
                        size: 32,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t(r.warmShare >= 0.25 ? 'thermalWarmTitle' : 'thermalCoolTitle'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(t('thermalWarmArea').replaceAll('{p}', percent(r.warmShare))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          Notice(icon: Icons.info_outline, text: t('thermalNote'), color: scheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        gradient: LinearGradient(
          // من البداية للنهاية: بالعربي البارد يمين، متل الكلمات تحت
          begin: AlignmentDirectional.centerStart,
          end: AlignmentDirectional.centerEnd,
          colors: thermalColors,
          stops: [for (final s in thermalStops) s.$1],
        ),
      ),
    );
  }
}
