import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Throwaway audio spike for gate Г1. Android/iOS only.
const List<_TestTrack> _testTracks = [
  _TestTrack(
    url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
    title: 'SoundHelix Song 1',
    artist: 'SoundHelix',
  ),
  _TestTrack(
    url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
    title: 'SoundHelix Song 2',
    artist: 'SoundHelix',
  ),
  _TestTrack(
    url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3',
    title: 'SoundHelix Song 3',
    artist: 'SoundHelix',
  ),
];

late final SpikeAudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!Platform.isAndroid && !Platform.isIOS) {
    runApp(const _UnsupportedApp());
    return;
  }

  if (Platform.isAndroid) {
    try {
      final dir = await getExternalStorageDirectory();
      if (dir != null) {
        final file = File('${dir.path}${Platform.pathSeparator}spike.log');
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // Best-effort log reset; never block startup.
    }
  }

  _audioHandler = await AudioService.init(
    builder: SpikeAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.fasew01.spacesound.channel.audio',
      androidNotificationChannelName: 'SpaceSound playback',
      androidNotificationChannelDescription: 'Background playback spike',
    ),
  );

  var notificationGranted = false;
  if (Platform.isAndroid) {
    var status = await Permission.notification.status;
    if (!status.isGranted) {
      status = await Permission.notification.request();
    }
    notificationGranted = status.isGranted;
  }

  _log('app ready (notification granted=$notificationGranted)');

  runApp(const SpikeApp());
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpaceSound audio spike',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF7C4DFF),
          brightness: Brightness.dark,
        ),
      ),
      home: const SpikeScreen(),
    );
  }
}

class SpikeScreen extends StatelessWidget {
  const SpikeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('SpaceSound — audio spike')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              Expanded(
                child: StreamBuilder<MediaItem?>(
                  stream: _audioHandler.mediaItem,
                  builder: (context, snapshot) {
                    final item = snapshot.data;
                    final queue = _audioHandler.queue.value;
                    final index = item == null
                        ? -1
                        : queue.indexWhere((track) => track.id == item.id);
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _Cover(artUri: item?.artUri),
                        const SizedBox(height: 16),
                        Text(
                          item?.title ?? 'Загрузка…',
                          style: theme.textTheme.titleLarge,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item?.artist ?? '',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (index >= 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Трек ${index + 1} из ${queue.length} · повтор всех',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              _SeekBar(handler: _audioHandler),
              _Controls(handler: _audioHandler),
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: Text(
                  'Проверка Г1: Play → выключить экран на 10 минут → шторка, '
                  'перемотка, наушники, звонок, свайп из «Недавних».',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.artUri});

  final Uri? artUri;

  @override
  Widget build(BuildContext context) {
    final uri = artUri;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: 240,
        height: 240,
        child: uri == null
            ? ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Icon(Icons.music_note, size: 64),
              )
            : Image.file(
                File(uri.toFilePath()),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.music_note, size: 64),
                ),
              ),
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({required this.handler});

  final SpikeAudioHandler handler;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<MediaItem?>(
      stream: handler.mediaItem,
      builder: (context, itemSnapshot) {
        final duration = itemSnapshot.data?.duration ?? Duration.zero;
        final maxMs = duration.inMilliseconds;
        return StreamBuilder<Duration>(
          stream: AudioService.position,
          builder: (context, positionSnapshot) {
            final position = positionSnapshot.data ?? Duration.zero;
            final value = maxMs == 0
                ? 0.0
                : position.inMilliseconds.clamp(0, maxMs).toDouble();
            return Column(
              children: [
                Slider(
                  value: value,
                  max: maxMs == 0 ? 1 : maxMs.toDouble(),
                  onChanged: maxMs == 0
                      ? null
                      : (value) {
                          handler.seek(Duration(milliseconds: value.round()));
                        },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_formatTime(position)),
                      Text(_formatTime(duration)),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.handler});

  final SpikeAudioHandler handler;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          iconSize: 44,
          tooltip: 'Предыдущий',
          onPressed: handler.skipToPrevious,
          icon: const Icon(Icons.skip_previous),
        ),
        StreamBuilder<PlaybackState>(
          stream: handler.playbackState,
          builder: (context, snapshot) {
            final state = snapshot.data;
            final processingState = state?.processingState;
            final playing = state?.playing ?? false;
            if (processingState == AudioProcessingState.loading ||
                processingState == AudioProcessingState.buffering) {
              return const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: CircularProgressIndicator(),
                ),
              );
            }
            return IconButton(
              iconSize: 80,
              tooltip: playing ? 'Пауза' : 'Играть',
              onPressed: () => _togglePlayback(playing),
              icon: Icon(
                playing ? Icons.pause_circle_filled : Icons.play_circle_filled,
              ),
            );
          },
        ),
        IconButton(
          iconSize: 44,
          tooltip: 'Следующий',
          onPressed: handler.skipToNext,
          icon: const Icon(Icons.skip_next),
        ),
      ],
    );
  }

  Future<void> _togglePlayback(bool playing) async {
    if (playing) {
      await handler.pause();
      return;
    }
    if (Platform.isAndroid) {
      final status = await Permission.notification.status;
      if (!status.isGranted) {
        final result = await Permission.notification.request();
        debugPrint(
          'SPIKE: notification permission granted=${result.isGranted}',
        );
      }
    }
    await handler.play();
  }
}

class _UnsupportedApp extends StatelessWidget {
  const _UnsupportedApp();

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(
        body: Center(child: Text('The audio spike runs on Android/iOS only.')),
      ),
    );
  }
}

class _TestTrack {
  const _TestTrack({
    required this.url,
    required this.title,
    required this.artist,
  });

  final String url;
  final String title;
  final String artist;
}

/// Audio handler backed by just_audio. Spike quality only.
class SpikeAudioHandler extends BaseAudioHandler with SeekHandler {
  SpikeAudioHandler() {
    _ready = _init();
  }

  final AudioPlayer _player = AudioPlayer();
  final List<MediaItem> _items = [];

  late final Future<void> _ready;

  bool? _lastPlaying;
  int? _lastIndex;

  Future<void> _init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _log('audio session configured');

    // Headphones unplugged / Bluetooth disconnected.
    session.becomingNoisyEventStream.listen((_) {
      _log('becoming noisy -> pause');
      _player.pause();
    });

    // Phone call or alarm: pause and resume afterwards. A permanent audio
    // focus loss is handled by just_audio itself (pause, no resume).
    var resumeAfterInterruption = false;
    session.interruptionEventStream.listen((event) async {
      _log('interruption begin=${event.begin} type=${event.type.name}');
      if (event.begin) {
        resumeAfterInterruption = _player.playing;
        await _player.pause();
        return;
      }
      if (resumeAfterInterruption) {
        resumeAfterInterruption = false;
        _log('interruption ended -> resume');
        unawaited(_player.play());
      }
    });

    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (Object error, StackTrace stackTrace) {
        _log('playback error: $error');
      },
    );

    _player.currentIndexStream.listen((index) {
      if (index == null || index < 0 || index >= _items.length) return;
      mediaItem.add(_items[index]);
      if (_lastIndex == index) return;
      _lastIndex = index;
      _log('index=$index title="${_items[index].title}"');
    });

    _player.durationStream.listen((duration) {
      final index = _player.currentIndex;
      if (duration == null ||
          index == null ||
          index < 0 ||
          index >= _items.length) {
        return;
      }
      final updated = _items[index].copyWith(duration: duration);
      _items[index] = updated;
      mediaItem.add(updated);
    });

    // Evidence for the "start <= 2 s" gate: time between the play request and
    // the first non-zero playback position (log timestamps are compared).
    var loggedFirstPosition = false;
    _player.positionStream.listen((position) {
      if (loggedFirstPosition || position <= Duration.zero) return;
      loggedFirstPosition = true;
      _log('first position ${position.inMilliseconds} ms');
    });

    // Periodic evidence for the screen-off test: timers keep running as long
    // as the audio foreground service keeps the process alive.
    Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_player.playing) return;
      _log(
        'progress ${_player.position.inSeconds}s '
        '/ ${_player.duration?.inSeconds ?? '?'}s',
      );
    });

    await _loadQueue();
    _log('ready');
  }

  Future<void> _loadQueue() async {
    final artUri = await _copyCover();
    _items
      ..clear()
      ..addAll([
        for (final track in _testTracks)
          MediaItem(
            id: track.url,
            album: 'SpaceSound audio spike',
            title: track.title,
            artist: track.artist,
            artUri: artUri,
          ),
      ]);
    queue.add(List<MediaItem>.unmodifiable(_items));

    await _player.setAudioSources([
      for (final item in _items) AudioSource.uri(Uri.parse(item.id), tag: item),
    ], initialIndex: 0);
    await _player.setLoopMode(LoopMode.all);
    _broadcastState(_player.playbackEvent);
    _log('loaded ${_items.length} tracks, loop=all, art=$artUri');
  }

  Future<Uri?> _copyCover() async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}spike_cover.png');
      if (!await file.exists()) {
        final data = await rootBundle.load('assets/branding/test_cover.png');
        await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      }
      return Uri.file(file.path);
    } catch (error) {
      _log('cover failed: $error');
      return null;
    }
  }

  @override
  Future<void> play() async {
    await _ready;
    _log('play requested (processing=${_player.processingState.name})');
    // just_audio's play() future completes when playback stops or pauses,
    // so it must not be awaited here.
    unawaited(_player.play());
    _log('play started, playing=${_player.playing}');
  }

  @override
  Future<void> pause() async {
    _log('pause requested');
    await _player.pause();
  }

  @override
  Future<void> seek(Duration position) {
    _log('seek ${position.inMilliseconds} ms');
    return _player.seek(position);
  }

  @override
  Future<void> skipToNext() async {
    _log('skip to next');
    await _player.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    _log('skip to previous');
    await _player.seekToPrevious();
  }

  @override
  Future<void> stop() async {
    _log('stop requested');
    await _player.stop();
    await super.stop();
  }

  void _broadcastState(PlaybackEvent _) {
    final playing = _player.playing;
    if (_lastPlaying != playing) {
      _lastPlaying = playing;
      _log('playing=$playing processing=${_player.processingState.name}');
    }
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [0, 1, 3],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _player.currentIndex,
      ),
    );
  }
}

String _formatTime(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  final hours = duration.inHours;
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}

/// Appends a timestamped line to the spike log. Logging must never break
/// playback, so every error is swallowed.
void _log(String message) {
  final line = '${DateTime.now().toIso8601String()} $message\n';
  debugPrint('SPIKE: $message');
  // Serialize writes: concurrent appends would interleave inside one line.
  _logQueue = _logQueue.then((_) => _writeLog(line));
}

Future<void> _logQueue = Future<void>.value();

Future<void> _writeLog(String line) async {
  try {
    final dir = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    final target = dir ?? await getTemporaryDirectory();
    final file = File('${target.path}${Platform.pathSeparator}spike.log');
    await file.writeAsString(line, mode: FileMode.append, flush: true);
  } catch (_) {
    // Ignored on purpose: diagnostics must not affect playback.
  }
}
