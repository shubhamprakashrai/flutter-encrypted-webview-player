import 'package:flutter_test/flutter_test.dart';

import 'package:player_assessment/main.dart';

void main() {
  testWidgets('Home screen renders the prepare action', (tester) async {
    await tester.pumpWidget(const PlayerApp());

    expect(find.text('Download & Prepare'), findsOneWidget);
    expect(find.text('Open Player'), findsOneWidget);
  });
}
