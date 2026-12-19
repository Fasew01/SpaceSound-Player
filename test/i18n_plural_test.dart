import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/i18n/generated/app_localizations_en.dart';
import 'package:spacesound/core/i18n/generated/app_localizations_ru.dart';

void main() {
  test('English plTracks uses ICU plural forms', () {
    final l10n = AppLocalizationsEn();
    expect(l10n.plTracks(1), '1 track');
    expect(l10n.plTracks(2), '2 tracks');
    expect(l10n.plTracks(0), '0 tracks');
  });

  test('Russian plTracks uses ICU plural forms', () {
    final l10n = AppLocalizationsRu();
    expect(l10n.plTracks(1), '1 трек');
    expect(l10n.plTracks(2), '2 трека');
    expect(l10n.plTracks(5), '5 треков');
    expect(l10n.plTracks(11), '11 треков');
  });
}
