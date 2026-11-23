// بطاقات شاشة التشخيص بتنرسم بلا أخطاء (ولا خروج عن الحدود) على عرض موبايل، بالعربي والإنجليزي.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/diagnosis_widgets.dart';
import 'package:plant_doctor/theme.dart';

const blight = PlantClass(
  id: 'Tomato___Late_blight',
  healthy: false,
  plant: {'en': 'Tomato', 'ar': 'بندورة'},
  disease: {'en': 'Late blight', 'ar': 'اللفحة المتأخرة'},
);
const ok = PlantClass(
  id: 'Tomato___healthy',
  healthy: true,
  plant: {'en': 'Tomato', 'ar': 'بندورة'},
  disease: {'en': 'Healthy', 'ar': 'سليمة'},
);
const preds = [Prediction(blight, 0.55), Prediction(ok, 0.45)];

Widget host(String lang, Brightness b, Widget child) => MaterialApp(
      theme: buildTheme(b),
      home: Directionality(
        textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])),
      ),
    );

void main() {
  for (final lang in ['en', 'ar']) {
    for (final b in Brightness.values) {
      testWidgets('result cards render ($lang, ${b.name})', (tester) async {
        tester.view.physicalSize = const Size(360, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(host(
          lang,
          b,
          Column(children: [
            DiagnosisCard(results: preds, lang: lang, timing: '120 ms', photos: 2, agree: 1, focus: FocusMode.zoom),
            RiskCard(risk: diseaseRisk(preds), lang: lang),
            BreakdownCard(results: preds, lang: lang),
            TreatmentCard(type: 'fungus', lang: lang),
          ]),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('55%'), findsWidgets);

        // التبديل للكيميائي بيبيّن تنبيه السلامة
        await tester.tap(find.byIcon(Icons.science_outlined));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
