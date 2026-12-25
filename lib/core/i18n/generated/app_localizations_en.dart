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
      'Like a track or play something — the selection builds itself.';

  @override
  String get mySpaceLoadMore => 'Load more';

  @override
  String get mySpaceEnd => 'No more new tracks';

  @override
  String get moodAny => 'Normal';

  @override
  String get moodCalm => 'Calm';

  @override
  String get moodEnergy => 'Energy';

  @override
  String get moodFocus => 'Focus';

  @override
  String get moodNight => 'Night';

  @override
  String get moodSleep => 'Sleep';

  @override
  String get playerError => 'This track failed to play';

  @override
  String get playerNoConnection =>
      'No internet connection. Playback is paused.';

  @override
  String get lyricsTitle => 'Lyrics';

  @override
  String get lyricsNotFound => 'No lyrics';

  @override
  String get lyricsVariantNext => 'Another lyrics version';

  @override
  String get searchHint => 'Track, artist or album';

  @override
  String get searchNothing => 'Nothing found';

  @override
  String get searchNothingHint =>
      'Check the network on the diagnostics screen.';

  @override
  String get searchPreview => 'preview';

  @override
  String get searchRetry => 'Retry';

  @override
  String get searchFilterAll => 'All';

  @override
  String get searchFilterTracks => 'Tracks';

  @override
  String get searchFilterArtists => 'Artists';

  @override
  String get searchFilterAlbums => 'Albums';

  @override
  String get playerNowPlaying => 'Now playing';

  @override
  String get playerPlay => 'Play';

  @override
  String get playerPause => 'Pause';

  @override
  String get playerNext => 'Next';

  @override
  String get playerPrevious => 'Previous';

  @override
  String get playerAddToQueue => 'Add to queue';

  @override
  String get playerLike => 'Like';

  @override
  String get playerUnlike => 'Remove like';

  @override
  String get playerDislike => 'Dislike';

  @override
  String get playerUndislike => 'Remove dislike';

  @override
  String get playerMinimize => 'Minimize';

  @override
  String get queueTitle => 'Queue';

  @override
  String get queueEmptyTitle => 'Queue is empty';

  @override
  String get queueEmptyBody => 'Add tracks with “Add to queue”.';

  @override
  String get queueRemove => 'Remove';

  @override
  String get queueClear => 'Clear upcoming';

  @override
  String get searchEmptyTitle => 'Type a query';

  @override
  String get searchEmptyBody => 'Type at least two characters.';

  @override
  String get libraryEmptyTitle => 'No saved music';

  @override
  String get libraryEmptyBody => 'Likes and history arrive later.';

  @override
  String get settingsGeneral => 'General';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsStorage => 'Storage';

  @override
  String get settingsOled => 'OLED black';

  @override
  String get settingsOledSubtitle =>
      'Pure black background instead of deep space blue';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get languageRu => 'Русский';

  @override
  String get languageEn => 'English';

  @override
  String get settingsUiScale => 'Interface scale';

  @override
  String get uiScaleAuto => 'Auto';

  @override
  String get uiScale100 => '100%';

  @override
  String get uiScale115 => '115%';

  @override
  String get uiScale130 => '130%';

  @override
  String get libraryLikes => 'Liked';

  @override
  String get libraryHistory => 'History';

  @override
  String get settingsSource => 'Music source';

  @override
  String get settingsSourceAuto => 'Auto';

  @override
  String get settingsSourceSoon => 'SoundCloud + backup routes';

  @override
  String get settingsCovers => 'Covers';

  @override
  String get settingsCoverCache => 'Cover cache, MB';

  @override
  String get settingsMegabytesShort => 'MB';

  @override
  String get settingsClearCoverCache => 'Clear cover cache';

  @override
  String get backupTitle => 'Import and backup';

  @override
  String get backupImportPlaylist => 'Import playlist';

  @override
  String get backupImport => 'Import';

  @override
  String get backupExport => 'Export profile';

  @override
  String get backupExportButton => 'Export';

  @override
  String get backupImportFile => 'Import from file';

  @override
  String get backupWebDav => 'WebDAV';

  @override
  String get backupUpload => 'Upload';

  @override
  String get backupDownload => 'Download';

  @override
  String get backupImportHint =>
      'Playlist link (SoundCloud, YouTube Music, Yandex Music, Spotify, VK) or a track list, one “Artist - Title” per line';

  @override
  String backupPlaylistImporting(Object done, Object total) {
    return 'Importing tracks: $done of $total…';
  }

  @override
  String backupPlaylistDone(String name, String tracks) {
    return 'Playlist “$name” imported: $tracks';
  }

  @override
  String get backupPlaylistEmpty => 'No tracks found';

  @override
  String get backupPlaylistCaptcha =>
      'Yandex Music asked for a captcha check or an account sign-in. Open the public link in a browser, try again later, or paste the track list as text.';

  @override
  String get backupPlaylistVkPrivate =>
      'VK did not return the tracks: the playlist is closed or needs a sign-in. Open the link in a browser, or paste the track list as text, one “Artist - Title” line per track.';

  @override
  String get backupPlaylistProxy =>
      'Spotify is not reachable from this connection. Turn on the proxy in the settings and import again.';

  @override
  String get backupJsonExport => 'Export to JSON';

  @override
  String get backupJsonImport => 'Import from JSON';

  @override
  String get backupWebDavUrl => 'WebDAV URL';

  @override
  String get backupUsername => 'Username';

  @override
  String get backupPassword => 'Password';

  @override
  String get backupShowPassword => 'Show password';

  @override
  String get backupHidePassword => 'Hide password';

  @override
  String backupExportDone(Object path) {
    return 'Backup saved: $path';
  }

  @override
  String get backupImported => 'Profile imported';

  @override
  String get backupUploaded => 'Uploaded';

  @override
  String get backupDownloaded => 'Downloaded';

  @override
  String get settingsCoverCacheCleared => 'Cache cleared';

  @override
  String get settingsDiagnostics => 'Diagnostics';

  @override
  String get settingsDiagnosticsSoon => 'Source availability, proxy and logs';

  @override
  String get diagRunAll => 'Run all checks';

  @override
  String get diagCopyReport => 'Copy report';

  @override
  String get diagReportCopied => 'Report copied';

  @override
  String get diagAppInfo => 'App';

  @override
  String get diagLogs => 'Logs';

  @override
  String get diagCopyLogPath => 'Copy path';

  @override
  String get diagLogPathCopied => 'Log path copied';

  @override
  String get diagShareLog => 'Share log';

  @override
  String get diagLogCopied => 'Log copied to clipboard';

  @override
  String get diagLogShareFailed => 'Could not read the log';

  @override
  String get diagSoundCloud => 'SoundCloud: search';

  @override
  String get diagSoundCloudAudio => 'SoundCloud: stream';

  @override
  String get diagYoutubeMusic => 'YouTube Music (InnerTube)';

  @override
  String get diagYoutube => 'YouTube and mirrors';

  @override
  String get diagLrcLib => 'LrcLib: lyrics';

  @override
  String get diagGenius => 'Genius: lyrics';

  @override
  String get diagRecommendationSources => 'Recommendation source order';

  @override
  String get diagRusMp3 => 'RusMp3 (hitmotop / muzofond)';

  @override
  String get diagAdaptiveSources => 'Live source availability and ping';

  @override
  String get diagProxy => 'Proxy';

  @override
  String diagProxyCurrent(String label) {
    return 'Now: $label';
  }

  @override
  String get diagProxyHttp => 'HTTP';

  @override
  String get diagProxySocks5 => 'SOCKS5';

  @override
  String get diagProxyHost => 'Host';

  @override
  String get diagProxyPort => 'Port';

  @override
  String get diagProxyApply => 'Apply';

  @override
  String get diagProxyOff => 'No proxy';

  @override
  String get mySpaceLaunch => 'Launch My Space';

  @override
  String get mySpacePause => 'Pause';

  @override
  String get mySpaceTune => 'Tune wave';

  @override
  String get mySpaceQueue => 'Wave queue';

  @override
  String get mySpaceQuickRecent => 'Recent tracks';

  @override
  String get mySpaceQuickPlaylists => 'Playlists';

  @override
  String get mySpaceSad => 'Sad';

  @override
  String get mySpaceDrive => 'Drive';

  @override
  String get mySpaceAny => 'Any';

  @override
  String get mySpaceVocal => 'With vocals';

  @override
  String get mySpaceRemix => 'Remixes';

  @override
  String get mySpaceRu => 'Russian';

  @override
  String get mySpaceForeign => 'Foreign';

  @override
  String get mySpaceFavorites => 'Favorites';

  @override
  String get mySpaceBalance => 'Balance';

  @override
  String get mySpaceDiscover => 'Discover';

  @override
  String get mySpaceFilterMood => 'Mood';

  @override
  String get mySpaceFilterGenre => 'Genre';

  @override
  String get mySpaceFilterCharacter => 'Character';

  @override
  String get mySpaceFilterLanguage => 'Language';

  @override
  String get mySpaceFilterFamiliarity => 'Familiarity';

  @override
  String get mySpaceReset => 'Reset';

  @override
  String get mySpaceApply => 'Apply';

  @override
  String get onboardingTitle => 'Pick your favorite artists';

  @override
  String get onboardingSubtitle =>
      'We will tune the wave to your taste from the first second.';

  @override
  String get onboardingSearchHint => 'Find an artist';

  @override
  String onboardingAddArtist(Object name) {
    return 'Add “$name”';
  }

  @override
  String get onboardingNothingFound =>
      'Nothing found. Add the artist manually.';

  @override
  String onboardingSelectedCount(Object count) {
    return 'Selected: $count';
  }

  @override
  String get onboardingStart => 'Start listening';

  @override
  String get onboardingSkip => 'Skip';

  @override
  String get settingsFavoriteGenres => 'Favorite genres';

  @override
  String get settingsFavoriteArtists => 'Favorite artists';

  @override
  String get lyricsCollapse => 'Collapse';

  @override
  String get genrePop => 'Pop';

  @override
  String get genreRock => 'Rock';

  @override
  String get genreRap => 'Rap / Hip-hop';

  @override
  String get genreElectronic => 'Electronic';

  @override
  String get genrePhonk => 'Phonk';

  @override
  String get genreIndie => 'Indie';

  @override
  String get genreMetal => 'Metal';

  @override
  String get genreLofi => 'Lo-fi';

  @override
  String get genreClassical => 'Classical / Soundtracks';

  @override
  String get genreRnb => 'R&B';

  @override
  String get plCreate => 'Create playlist';

  @override
  String get plAddTo => 'Add to playlist';

  @override
  String get plNewTitle => 'New playlist';

  @override
  String get plNameHint => 'Playlist name';

  @override
  String get plRename => 'Rename playlist';

  @override
  String get plDelete => 'Delete playlist';

  @override
  String get plListenAll => 'Play all';

  @override
  String get plEmpty => 'No playlists yet';

  @override
  String plTracks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks',
      one: '$count track',
    );
    return '$_temp0';
  }

  @override
  String get sidebarCollapse => 'Collapse';

  @override
  String get sidebarExpand => 'Expand';

  @override
  String get settingsMobileDataSaver => 'Mobile data saver';

  @override
  String get settingsMobileDataSaverSubtitle =>
      'Use a lower audio bitrate on tracks of 10 minutes or longer';

  @override
  String get plCreateAction => 'Create';

  @override
  String get plDeleteAction => 'Delete';

  @override
  String get plCancel => 'Cancel';

  @override
  String plAddedTo(String name) {
    return 'Added to playlist \"$name\"';
  }

  @override
  String plAlreadyIn(String name) {
    return 'Already in playlist \"$name\"';
  }

  @override
  String plRemovedFrom(String name) {
    return 'Removed from playlist \"$name\"';
  }

  @override
  String get plUpdateFailed => 'Could not update playlist';

  @override
  String get plPinHome => 'Pin a playlist';

  @override
  String get plPin => 'Pin to home';

  @override
  String get plUnpin => 'Unpin from home';

  @override
  String get plPinLimit => 'You can pin up to 3 playlists';

  @override
  String get plPinDialogTitle => 'Pin a playlist';

  @override
  String get plNoPlaylistsToPin => 'No playlists to pin yet';

  @override
  String get plGoLibrary => 'Open library';

  @override
  String get plChangeCover => 'Change cover';

  @override
  String get plResetCover => 'Reset cover';

  @override
  String get plCoverFailed => 'Could not change the cover';

  @override
  String get artistWave => 'Start artist wave';

  @override
  String get artistPopular => 'Popular tracks';

  @override
  String get artistReleases => 'Releases and albums';

  @override
  String get artistEmpty => 'Could not load artist data';

  @override
  String get artistTracksEmpty => 'No tracks found';

  @override
  String get artistOpenAlbum => 'Open album';

  @override
  String get artistSubtitle => 'Artist';

  @override
  String get artistShuffle => 'Shuffle';

  @override
  String get artistLoading => 'Loading artist…';

  @override
  String get artistNoData => 'This artist has no tracks or releases yet';

  @override
  String get artistAlbums => 'Albums';

  @override
  String get artistSingles => 'Singles and EPs';

  @override
  String get artistShowAll => 'Show all';

  @override
  String get artistShowLess => 'Show less';

  @override
  String get artistLike => 'Like';

  @override
  String get artistLiked => 'Liked';

  @override
  String get artistDislike => 'Dislike artist';

  @override
  String get artistUndislike => 'Remove dislike';

  @override
  String get settingsPreferences => 'Preferences';

  @override
  String get settingsLikedArtists => 'Liked artists';

  @override
  String get settingsDislikes => 'Dislikes';

  @override
  String get settingsDislikedTracks => 'Disliked tracks';

  @override
  String get settingsDislikedArtists => 'Disliked artists';

  @override
  String get settingsNoLikedArtists => 'No liked artists yet';

  @override
  String get settingsNoDislikes => 'No dislikes yet';

  @override
  String get settingsRemove => 'Remove';

  @override
  String get settingsMinimizeToTray => 'Minimize to system tray on close';

  @override
  String get settingsMinimizeToTraySubtitle =>
      'Closing the window hides SpaceSound to the tray; music keeps playing';

  @override
  String get trayOpen => 'Open SpaceSound';

  @override
  String get trayPlayPause => 'Play / Pause';

  @override
  String get trayNext => 'Next track';

  @override
  String get trayQuit => 'Quit';
}
