import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/onboarding/presentation/onboarding_screen.dart';
import 'package:spacesound/features/sources/artist_search_service.dart';
import 'package:spacesound/features/sources/models/artist_hit.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

final class _SearchAdapter implements HttpClientAdapter {
  _SearchAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<String> hosts = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) {
    hosts.add(options.uri.host);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object data, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

ResponseBody _text(String data, {int status = 200}) => ResponseBody.fromString(
  data,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/plain'],
  },
);

void main() {
  group('ArtistSearchService', () {
    test('short queries do not hit the network', () async {
      var calls = 0;
      final adapter = _SearchAdapter((options) async {
        calls++;
        return _json(const {'data': <Object>[]});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ArtistSearchService(
        dio: dio,
        youtube: YouTubeMusicSource(dio: dio),
      );
      expect(await service.search('K'), isEmpty);
      expect(await service.search(' '), isEmpty);
      expect(calls, 0);
    });

    test('youtube failure falls back to Deezer artists', () async {
      final adapter = _SearchAdapter((options) async {
        if (options.uri.host == 'music.youtube.com') {
          return _text('', status: 503);
        }
        if (options.uri.host == 'api.deezer.com') {
          return _json({
            'data': [
              {
                'name': 'Кино',
                'picture_xl':
                    'https://cdn-images.dzcdn.net/images/artist/kino.jpg',
              },
            ],
          });
        }
        return _json(const {'results': <Object>[]});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ArtistSearchService(
        dio: dio,
        youtube: YouTubeMusicSource(dio: dio),
      );

      final hits = await service.search('Кино');
      expect(hits, hasLength(1));
      expect(hits.single.name, 'Кино');
      expect(hits.single.source, 'deezer');
      expect(hits.single.avatarUrl, contains('dzcdn.net'));
      expect(adapter.hosts, contains('api.deezer.com'));
      expect(adapter.hosts, isNot(contains('itunes.apple.com')));
    });

    test('uses iTunes musicArtist when YouTube and Deezer fail', () async {
      final adapter = _SearchAdapter((options) async {
        if (options.uri.host == 'itunes.apple.com') {
          expect(options.uri.queryParameters['entity'], 'musicArtist');
          return _json({
            'results': [
              {'artistName': 'Баста'},
              {'artistName': 'Basta'},
            ],
          });
        }
        return _text('', status: 503);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ArtistSearchService(
        dio: dio,
        youtube: YouTubeMusicSource(dio: dio),
      );

      final hits = await service.search('Баста');
      expect(hits.map((hit) => hit.name), ['Баста', 'Basta']);
      expect(hits.every((hit) => hit.source == 'itunes'), isTrue);
      expect(adapter.hosts.last, 'itunes.apple.com');
    });
  });

  test('YtMusicParser keeps artist channels and skips songs', () {
    Map<String, dynamic> renderer({
      required String title,
      required bool artist,
      String? thumb,
    }) {
      return {
        'musicResponsiveListItemRenderer': {
          'flexColumns': [
            {
              'musicResponsiveListItemFlexColumnRenderer': {
                'text': {
                  'runs': [
                    {
                      'text': title,
                      'navigationEndpoint': artist
                          ? {
                              'browseEndpoint': {
                                'browseId': 'UC123',
                                'browseEndpointContextSupportedConfigs': {
                                  'browseEndpointContextMusicConfig': {
                                    'pageType': 'MUSIC_PAGE_TYPE_ARTIST',
                                  },
                                },
                              },
                            }
                          : {
                              'watchEndpoint': {'videoId': 'v1'},
                            },
                    },
                  ],
                },
              },
            },
          ],
          'thumbnail': {
            'musicThumbnailRenderer': {
              'thumbnail': {
                'thumbnails': [
                  if (thumb != null) {'url': thumb},
                ],
              },
            },
          },
        },
      };
    }

    final json = {
      'contents': [
        renderer(title: 'Kanye West Song', artist: false),
        renderer(
          title: 'Kanye West',
          artist: true,
          thumb: 'https://yt3.googleusercontent.com/abc=w60-h60-l90-rj',
        ),
        renderer(title: 'Kanye West', artist: true),
      ],
    };

    final hits = YtMusicParser.parseArtists(json);
    expect(hits, hasLength(1));
    expect(hits.single.name, 'Kanye West');
    expect(hits.single.avatarUrl, contains('googleusercontent.com'));
  });

  testWidgets('onboarding searches live artists and keeps selection on clear', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'settings.favoriteArtists': ['Сохранённый'],
    });
    final prefs = await SharedPreferences.getInstance();
    final searcher = _FakeSearcher();

    final router = GoRouter(
      initialLocation: '/onboarding',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('HOME')),
        ),
        GoRoute(
          path: '/onboarding',
          builder: (context, state) => const OnboardingScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          artistSearchServiceProvider.overrideWithValue(searcher),
        ],
        child: MaterialApp.router(
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();

    // Empty field shows the curated starters and the saved artist chip.
    expect(
      find.byKey(const ValueKey('onboarding_artist_The Weeknd')),
      findsOneWidget,
    );
    expect(find.widgetWithText(InputChip, 'Сохранённый'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('onboarding_search')),
      'Ки',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(searcher.queries, isEmpty);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(searcher.queries, ['Ки']);
    expect(
      find.byKey(const ValueKey('onboarding_artist_Кино')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('onboarding_artist_Кино')));
    await tester.pump();
    expect(find.widgetWithText(InputChip, 'Кино'), findsOneWidget);

    // Clearing the query must not lose the selected live artist.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('onboarding_artist_The Weeknd')),
      findsOneWidget,
    );
    expect(find.widgetWithText(InputChip, 'Кино'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Сохранённый'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('onboarding_start')));
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
    final saved = SettingsRepository(prefs: prefs).load().favoriteArtists;
    expect(saved, containsAll(<String>['Сохранённый', 'Кино']));
  });

  testWidgets(
    'onboarding favorite artists are stored in the unified liked-artist table',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final router = GoRouter(
        initialLocation: '/onboarding',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(body: Text('HOME')),
          ),
          GoRoute(
            path: '/onboarding',
            builder: (context, state) => const OnboardingScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(
              SettingsRepository(prefs: prefs),
            ),
            artistSearchServiceProvider.overrideWithValue(_FakeSearcher()),
          ],
          child: MaterialApp.router(
            locale: const Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(
        find.byKey(const ValueKey('onboarding_artist_The Weeknd')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('onboarding_start')));
      await tester.pumpAndSettle();
      expect(find.text('HOME'), findsOneWidget);

      final likes = LikedArtistsRepository(db);
      // Stored under the normalized lower-case key, so any spelling/case
      // matches immediately across Search and Artist.
      expect(await likes.isLiked('  the weeknd  '), isTrue);
      final rows = await likes.all();
      expect(rows.single.name, 'The Weeknd');
      expect(rows.single.key, 'the weeknd');
      expect(
        SettingsRepository(prefs: prefs).load().favoriteArtists,
        contains('The Weeknd'),
      );
    },
  );
  testWidgets('liked artist repository normalizes case and whitespace', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final likes = LikedArtistsRepository(db);

    expect(await likes.toggle('  The Weeknd '), isTrue);
    expect(await likes.isLiked('the weeknd'), isTrue);
    expect(await likes.toggle('THE WEEKND'), isFalse);
    expect(await likes.all(), isEmpty);
  });
}

final class _FakeSearcher implements ArtistSearcher {
  final List<String> queries = <String>[];

  @override
  Future<List<ArtistHit>> search(String query, {int limit = 24}) async {
    queries.add(query);
    if (query == 'Ки') {
      return const <ArtistHit>[ArtistHit(name: 'Кино', source: 'deezer')];
    }
    return const <ArtistHit>[];
  }
}
