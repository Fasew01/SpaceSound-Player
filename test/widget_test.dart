import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/app.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.pumpWidget(
    const ProviderScope(child: SpaceSoundApp(locale: Locale('ru'))),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the four tabs and starts on My Space', (tester) async {
    await _pumpApp(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Мой космос'), findsNWidgets(2));
    expect(find.text('Поиск'), findsOneWidget);
    expect(find.text('Медиатека'), findsOneWidget);
    expect(find.text('Настройки'), findsOneWidget);
    expect(find.text('Пока пусто'), findsOneWidget);
  });

  testWidgets('switches to Search and then to Settings', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.text('Поиск'));
    await tester.pumpAndSettle();
    expect(find.text('Трек, артист или альбом'), findsOneWidget);

    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('OLED-чёрный'), findsOneWidget);
  });

  testWidgets('OLED switch repaints the app in pure black', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();

    expect(_theme(tester).scaffoldBackgroundColor, const Color(0xFF0B0E17));

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(_theme(tester).scaffoldBackgroundColor, Colors.black);
  });
}

ThemeData _theme(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;
