import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spacesound/features/artist/presentation/artist_screen.dart';
import 'package:spacesound/features/library/presentation/library_playscreens.dart';
import 'package:spacesound/features/library/presentation/library_screen.dart';
import 'package:spacesound/features/library/presentation/playlist_detail_screen.dart';
import 'package:spacesound/features/my_space/presentation/my_space_screen.dart';
import 'package:spacesound/features/onboarding/presentation/onboarding_screen.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/features/player/presentation/queue_screen.dart';
import 'package:spacesound/features/search/presentation/search_screen.dart';
import 'package:spacesound/features/settings/presentation/backup_screen.dart';
import 'package:spacesound/features/settings/presentation/diagnostics_screen.dart';
import 'package:spacesound/features/settings/presentation/settings_screen.dart';
import 'package:spacesound/shared/widgets/app_shell.dart';

/// Root navigator key used for global back navigation (Esc / mouse back).
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Duration of the smooth transition between the main tabs and subpages.
const Duration _tabTransitionDuration = Duration(milliseconds: 200);

/// CustomTransitionPage for tabs and library/settings subpages: a short fade
/// plus a light slide (2.5% of the height) with an ease-out cubic curve.
CustomTransitionPage _tabTransitionPage(GoRouterState state, Widget child) {
  return CustomTransitionPage(
    key: state.pageKey,
    child: child,
    transitionDuration: _tabTransitionDuration,
    reverseTransitionDuration: _tabTransitionDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final primary = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return FadeTransition(
        opacity: primary,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.025),
            end: Offset.zero,
          ).animate(primary),
          child: child,
        ),
      );
    },
  );
}

/// Global router with the four main tabs (section 8.2).
final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    navigatorKey: rootNavigatorKey,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                name: 'my-space',
                pageBuilder: (context, state) =>
                    _tabTransitionPage(state, const MySpaceScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/search',
                name: 'search',
                pageBuilder: (context, state) =>
                    _tabTransitionPage(state, const SearchScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                name: 'library',
                pageBuilder: (context, state) =>
                    _tabTransitionPage(state, const LibraryScreen()),
                routes: [
                  GoRoute(
                    path: 'likes',
                    name: 'libraryLikes',
                    pageBuilder: (context, state) =>
                        _tabTransitionPage(state, const LibraryLikesView()),
                  ),
                  GoRoute(
                    path: 'history',
                    name: 'libraryHistory',
                    pageBuilder: (context, state) =>
                        _tabTransitionPage(state, const LibraryHistoryView()),
                  ),
                  GoRoute(
                    path: 'playlists/:id',
                    name: 'playlistDetail',
                    pageBuilder: (context, state) => _tabTransitionPage(
                      state,
                      PlaylistDetailScreen(
                        playlistId: int.parse(state.pathParameters['id']!),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                name: 'settings',
                pageBuilder: (context, state) =>
                    _tabTransitionPage(state, const SettingsScreen()),
                routes: [
                  GoRoute(
                    path: 'diagnostics',
                    name: 'diagnostics',
                    pageBuilder: (context, state) =>
                        _tabTransitionPage(state, const DiagnosticsScreen()),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/artist/:name',
        name: 'artist',
        pageBuilder: (context, state) => _tabTransitionPage(
          state,
          ArtistScreen(artist: state.pathParameters['name'] ?? ''),
        ),
        routes: [
          GoRoute(
            path: 'album/:album',
            name: 'artistAlbum',
            pageBuilder: (context, state) => _tabTransitionPage(
              state,
              AlbumTracksScreen(
                artist: state.pathParameters['name'] ?? '',
                album: state.pathParameters['album'] ?? '',
                releaseId: state.uri.queryParameters['id'],
                source: state.uri.queryParameters['source'],
                artworkUrl: state.uri.queryParameters['artwork'],
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/player',
        name: 'player',
        pageBuilder: (context, state) {
          return CustomTransitionPage(
            key: state.pageKey,
            child: const PlayerScreen(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const curve = Curves.easeOutCubic;
                  final primary = CurvedAnimation(
                    parent: animation,
                    curve: curve,
                  );
                  final secondary = CurvedAnimation(
                    parent: secondaryAnimation,
                    curve: curve,
                  );
                  return Stack(
                    children: [
                      FadeTransition(
                        opacity: secondary,
                        child: const SizedBox.expand(),
                      ),
                      SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.12),
                          end: Offset.zero,
                        ).animate(primary),
                        child: FadeTransition(
                          opacity: Tween<double>(
                            begin: 0.0,
                            end: 1.0,
                          ).animate(primary),
                          child: child,
                        ),
                      ),
                    ],
                  );
                },
            transitionDuration: const Duration(milliseconds: 400),
            reverseTransitionDuration: const Duration(milliseconds: 400),
          );
        },
        builder: (context, state) => const PlayerScreen(),
      ),
      GoRoute(
        path: '/queue',
        name: 'queue',
        pageBuilder: (context, state) =>
            _tabTransitionPage(state, const QueueScreen()),
      ),
      GoRoute(
        path: '/backup',
        name: 'backup',
        pageBuilder: (context, state) =>
            _tabTransitionPage(state, const BackupScreen()),
      ),
      GoRoute(
        path: '/onboarding',
        name: 'onboarding',
        pageBuilder: (context, state) =>
            _tabTransitionPage(state, const OnboardingScreen()),
      ),
    ],
  );
});
