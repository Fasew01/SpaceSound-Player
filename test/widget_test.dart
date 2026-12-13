import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/app.dart';

void main() {
  testWidgets('app starts and shows its title', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: SpaceSoundApp()));
    await tester.pumpAndSettle();

    expect(find.text('SpaceSound'), findsOneWidget);
  });
}
