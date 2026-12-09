import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plant_doctor/classifier.dart';
import 'package:plant_doctor/widgets.dart';

PlantClass cls(String id, String plant, String disease, {bool healthy = false}) =>
    PlantClass(id: id, healthy: healthy, plant: {'en': plant, 'ar': 'x'}, disease: {'en': disease, 'ar': 'y'});

void main() {
  test('Google Images words are English and drop the bracket note', () {
    expect(googleImagesQuery(cls('Apple___Apple_scab', 'Apple', 'Apple scab')), 'Apple Apple scab leaf');
    expect(googleImagesQuery(cls('Corn___Cercospora', 'Corn', 'Gray leaf spot (Cercospora)')), 'Corn Gray leaf spot leaf');
    expect(googleImagesQuery(cls('Blueberry___healthy', 'Blueberry', 'Healthy', healthy: true)), 'healthy Blueberry leaf');
  });

  testWidgets('AboveSystemBar keeps pages off the phone navigation bar', (tester) async {
    double? seen;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(400, 800), padding: EdgeInsets.only(bottom: 48), viewPadding: EdgeInsets.only(bottom: 48)),
      child: MaterialApp(
        builder: (context, child) => AboveSystemBar(child: child!),
        home: Builder(builder: (context) {
          seen = MediaQuery.viewPaddingOf(context).bottom;
          return const SizedBox.expand(key: Key('page'));
        }),
      ),
    ));
    final h = tester.getSize(find.byType(AboveSystemBar)).height;
    expect(tester.getBottomLeft(find.byKey(const Key('page'))).dy, h - 48);
    expect(seen, 0);
  });

}
