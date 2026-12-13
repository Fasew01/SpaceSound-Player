/// Public links shown in the app. Empty strings are hidden in the UI
/// (section 9.6), so placeholders never lead to a dead page.
abstract final class Links {
  /// Project repository.
  static const String repository =
      'https://github.com/Fasew01/SpaceSound-Player';

  /// Releases page.
  static const String releases = '$repository/releases';

  /// Telegram channel; empty until the channel exists.
  static const String telegram = '';

  /// Donation page; empty until it exists.
  static const String donations = '';
}
