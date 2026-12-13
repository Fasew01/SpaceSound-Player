// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'SpaceSound';

  @override
  String get appTagline => 'Music player aggregator';

  @override
  String get navMySpace => 'My Space';

  @override
  String get navSearch => 'Search';

  @override
  String get navLibrary => 'Library';

  @override
  String get navSettings => 'Settings';

  @override
  String get mySpaceEmptyTitle => 'Nothing here yet';

  @override
  String get mySpaceEmptyBody =>
      'Recommendations and the play queue will appear here.';

  @override
  String get searchHint => 'Track, artist or album';

  @override
  String get searchEmptyTitle => 'Type a query';

  @override
  String get searchEmptyBody => 'Source search arrives in step 6.';

  @override
  String get libraryEmptyTitle => 'No saved music';

  @override
  String get libraryEmptyBody => 'Likes and history arrive later.';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsOled => 'OLED black';

  @override
  String get settingsOledSubtitle =>
      'Pure black background instead of deep space blue';

  @override
  String get settingsSource => 'Music source';

  @override
  String get settingsSourceAuto => 'Auto';

  @override
  String get settingsSourceSoon => 'The switch arrives in step 4';

  @override
  String get settingsDiagnostics => 'Diagnostics';

  @override
  String get settingsDiagnosticsSoon => 'The screen arrives in phase 1';
}
