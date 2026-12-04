import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:glitch_tv/features/home/data/models/radio_station_dto.dart';
import 'package:glitch_tv/features/home/domain/entities/radio_station_entity.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

/// Persistent singleton controller for live radio playback and cross-player
/// audio coordination.
///
/// Keeping player listeners, watchdogs, and reconnect timers here ensures live
/// radio keeps recovering automatically after the user navigates away from
/// `RadioPlayerPage` or puts the app in the background.
class RadioAudioController extends ChangeNotifier with WidgetsBindingObserver {
  RadioAudioController._() {
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // Safe when constructed before binding in isolated unit tests.
    }
  }

  static final RadioAudioController instance = RadioAudioController._();

  static const int maxReconnectAttempts = 12;
  static const Duration stallTimeout = Duration(seconds: 20);
  static const Duration healthyPlaybackThreshold = Duration(seconds: 10);
  static const Duration _bufferProgressEpsilon = Duration(milliseconds: 500);

  static const List<Duration> _retryDelays = [
    Duration(milliseconds: 500),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 6),
    Duration(seconds: 10),
    Duration(seconds: 15),
    Duration(seconds: 20),
    Duration(seconds: 30),
  ];

  AudioPlayer? _radioPlayer;
  AudioPlayer? _externalPlayer;

  List<RadioStationEntity> _playlist = const [];
  int _currentIndex = 0;

  bool _shouldBePlaying = false;
  bool _isPlaying = false;
  bool _isLoading = false;
  bool _isReconnecting = false;
  bool _isSwitching = false;
  double _volume = 1.0;
  bool _isMuted = false;
  String _nowPlayingMetadata = '';
  int _retryCount = 0;
  int _loadGeneration = 0;
  int _errorVersion = 0;
  String? _lastErrorMessage;
  Duration _watchdogStartBuffered = Duration.zero;

  Timer? _switchDebounceTimer;
  Timer? _reconnectTimer;
  Timer? _bufferingWatchdogTimer;
  Timer? _stabilityResetTimer;

  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<IcyMetadata?>? _icyMetadataSub;
  StreamSubscription<PlaybackEvent>? _playbackEventSub;
  StreamSubscription<PlayerException>? _errorSub;

  List<RadioStationEntity> get playlist => _playlist;
  int get currentIndex => _currentIndex;
  RadioStationEntity? get currentStation =>
      (_currentIndex >= 0 && _currentIndex < _playlist.length)
          ? _playlist[_currentIndex]
          : null;
  bool get shouldBePlaying => _shouldBePlaying;
  bool get isPlaying => _isPlaying;
  bool get isLoading => _isLoading;
  bool get isReconnecting => _isReconnecting;
  double get volume => _volume;
  bool get isMuted => _isMuted;
  String get nowPlayingMetadata => _nowPlayingMetadata;
  int get errorVersion => _errorVersion;
  String? get lastErrorMessage => _lastErrorMessage;

  static Duration nextRetryDelay(int attempt, {bool immediateFirst = false}) {
    if (immediateFirst && attempt <= 0) {
      return const Duration(milliseconds: 300);
    }
    final safeIndex = min(max(0, attempt), _retryDelays.length - 1);
    return _retryDelays[safeIndex];
  }

  static bool shouldAutoReconnect({
    required bool shouldBePlaying,
    required ProcessingState processingState,
    required bool hasError,
    required int retryCount,
  }) {
    if (!shouldBePlaying || retryCount >= maxReconnectAttempts) return false;
    if (hasError) return true;
    return processingState == ProcessingState.completed ||
        processingState == ProcessingState.idle;
  }

  /// Avoids resetting an active stream while bytes are still arriving on a slow
  /// connection; only triggers reconnect if buffering has truly stalled.
  static bool shouldReconnectOnStall({
    required bool isPlaying,
    required ProcessingState processingState,
    required Duration currentBuffered,
    required Duration previousBuffered,
  }) {
    final isStuck = !isPlaying ||
        processingState == ProcessingState.loading ||
        processingState == ProcessingState.buffering ||
        processingState == ProcessingState.idle;
    if (!isStuck) return false;
    return currentBuffered <= previousBuffered + _bufferProgressEpsilon;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _shouldBePlaying &&
        currentStation != null &&
        !_isPlaying &&
        !_isSwitching &&
        !(_reconnectTimer?.isActive ?? false)) {
      final proc = _radioPlayer?.processingState;
      // Do not override an explicit pause from the notification shade when ready.
      if (_isReconnecting ||
          proc == null ||
          proc != ProcessingState.ready) {
        _retryCount = 0;
        _scheduleReconnect(immediate: true);
      }
    }
  }

  AudioPlayer _ensureRadioPlayer() {
    if (_radioPlayer != null) return _radioPlayer!;

    final player = AudioPlayer(
      useProxyForRequestHeaders: false,
      userAgent: 'GlitchTV/1.0 (Linux; Android) ExoPlayerLib/2.19',
      audioLoadConfiguration: const AudioLoadConfiguration(
        androidLoadControl: AndroidLoadControl(
          minBufferDuration: Duration(seconds: 8),
          maxBufferDuration: Duration(seconds: 20),
          bufferForPlaybackDuration: Duration(milliseconds: 1500),
          bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 2500),
          prioritizeTimeOverSizeThresholds: true,
        ),
      ),
    );
    _radioPlayer = player;
    player.setVolume(_isMuted ? 0.0 : _volume);
    _attachPlayerListeners(player);
    return player;
  }

  void _attachPlayerListeners(AudioPlayer player) {
    _cancelPlayerSubscriptions();

    _playerStateSub = player.playerStateStream.listen((state) {
      if (!identical(_radioPlayer, player)) return;

      _isPlaying = state.playing;
      final isBuffering =
          state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;

      if (state.playing && state.processingState == ProcessingState.ready) {
        _bufferingWatchdogTimer?.cancel();
        _bufferingWatchdogTimer = null;
        _isReconnecting = false;
        _isLoading = _isSwitching;
        _armStabilityResetTimer();
        notifyListeners();
        return;
      }

      _stabilityResetTimer?.cancel();
      _stabilityResetTimer = null;

      if (_shouldBePlaying &&
          (isBuffering || state.processingState == ProcessingState.completed)) {
        _isLoading = true;
      } else if (!_shouldBePlaying) {
        _isLoading = _isSwitching;
      }

      if (_shouldBePlaying && isBuffering) {
        _ensureBufferingWatchdog();
      } else if (!isBuffering) {
        _bufferingWatchdogTimer?.cancel();
        _bufferingWatchdogTimer = null;
      }

      notifyListeners();

      if (!_isSwitching &&
          shouldAutoReconnect(
            shouldBePlaying: _shouldBePlaying,
            processingState: state.processingState,
            hasError: false,
            retryCount: _retryCount,
          )) {
        _scheduleReconnect(
          immediate: state.processingState == ProcessingState.completed,
        );
      }
    });

    _icyMetadataSub = player.icyMetadataStream.listen((metadata) {
      if (!identical(_radioPlayer, player)) return;
      final title = metadata?.info?.title?.trim() ?? '';
      if (title.isNotEmpty && title != _nowPlayingMetadata) {
        _nowPlayingMetadata = title;
        notifyListeners();
      }
    });

    _errorSub = player.errorStream.listen((error) {
      if (!identical(_radioPlayer, player)) return;
      debugPrint('Radio player error (${error.code}): ${error.message}');
      _handlePlaybackFailure();
    });

    _playbackEventSub = player.playbackEventStream.listen(
      (_) {},
      onError: (Object e, StackTrace st) {
        if (!identical(_radioPlayer, player)) return;
        debugPrint('Radio playbackEventStream error: $e');
        _handlePlaybackFailure();
      },
    );
  }

  void _armStabilityResetTimer() {
    if (_stabilityResetTimer?.isActive ?? false) return;
    _stabilityResetTimer = Timer(healthyPlaybackThreshold, () {
      if (_isPlaying && _shouldBePlaying) {
        _retryCount = 0;
      }
    });
  }

  void _ensureBufferingWatchdog() {
    if (_bufferingWatchdogTimer?.isActive ?? false) return;
    final player = _radioPlayer;
    _watchdogStartBuffered = player?.bufferedPosition ?? Duration.zero;
    _bufferingWatchdogTimer = Timer(stallTimeout, () {
      _bufferingWatchdogTimer = null;
      if (!_shouldBePlaying || currentStation == null) return;
      final activePlayer = _radioPlayer;
      if (activePlayer == null) return;
      final st = activePlayer.processingState;
      final currentBuffered = activePlayer.bufferedPosition;
      if (shouldReconnectOnStall(
        isPlaying: activePlayer.playing,
        processingState: st,
        currentBuffered: currentBuffered,
        previousBuffered: _watchdogStartBuffered,
      )) {
        debugPrint('Radio buffering watchdog triggered; reconnecting...');
        _scheduleReconnect(immediate: true);
      } else if (!activePlayer.playing ||
          st == ProcessingState.loading ||
          st == ProcessingState.buffering) {
        // Data is still arriving slowly; keep the connection and re-arm watchdog.
        _ensureBufferingWatchdog();
      }
    });
  }

  void _handlePlaybackFailure() {
    if (!_shouldBePlaying) {
      _isLoading = false;
      _isReconnecting = false;
      notifyListeners();
      return;
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect({bool immediate = false}) {
    if (!_shouldBePlaying || currentStation == null) return;
    if (_reconnectTimer?.isActive ?? false) return;

    if (_retryCount >= maxReconnectAttempts) {
      _shouldBePlaying = false;
      _isLoading = false;
      _isReconnecting = false;
      _errorVersion++;
      _lastErrorMessage = 'Failed to maintain radio stream connection.';
      notifyListeners();
      return;
    }

    final delay = nextRetryDelay(_retryCount, immediateFirst: immediate);
    _retryCount++;
    _isReconnecting = true;
    _isLoading = true;
    notifyListeners();

    final gen = _loadGeneration;
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      if (gen != _loadGeneration || !_shouldBePlaying || currentStation == null) {
        return;
      }
      _loadAndPlayCurrent(isReconnect: true);
    });
  }

  AudioSource _createAudioSource(RadioStationEntity station) {
    final normalized = RadioStationDto.normalizeStreamUrl(station.streamUrl);
    final streamUrl = normalized.isNotEmpty
        ? normalized
        : 'http://stream.zeno.fm/f3wvbbqmdg8uv';

    Uri? artUri;
    if (station.favicon.isNotEmpty) {
      artUri = Uri.tryParse(station.favicon.trim());
    }

    return AudioSource.uri(
      Uri.parse(streamUrl),
      tag: MediaItem(
        id: station.id.isNotEmpty ? station.id : streamUrl,
        album: station.country.isNotEmpty ? station.country : 'Egypt Live Radio',
        title: station.name,
        artist: station.tags.isNotEmpty ? station.tags : 'Glitch TV Live Radio',
        artUri: artUri,
      ),
      headers: const {
        'Accept': '*/*',
        'Icy-MetaData': '1',
      },
    );
  }

  /// Ensures any widget opening `RadioPlayerPage` syncs its playlist cleanly and
  /// avoids restarting if the selected station is already playing.
  Future<void> openStation({
    required RadioStationEntity station,
    required List<RadioStationEntity> stationsList,
  }) async {
    final newList = stationsList.isNotEmpty
        ? stationsList
        : (_playlist.isNotEmpty ? _playlist : [station]);
    final foundIndex = newList.indexWhere((e) => e.id == station.id);
    final targetIndex = foundIndex != -1 ? foundIndex : 0;

    final current = currentStation;
    final alreadySameStation = current != null &&
        current.id == station.id &&
        _radioPlayer != null &&
        (_isPlaying || _shouldBePlaying);

    _playlist = newList;
    _currentIndex = targetIndex;

    if (alreadySameStation) {
      notifyListeners();
      return;
    }

    _retryCount = 0;
    _shouldBePlaying = true;
    await _loadAndPlayCurrent();
  }

  void updatePlaylistIfExpanded(List<RadioStationEntity> fullPlaylist, String stationId) {
    if (fullPlaylist.length <= _playlist.length) return;
    final idx = fullPlaylist.indexWhere((e) => e.id == stationId);
    _playlist = fullPlaylist;
    _currentIndex = idx != -1 ? idx : 0;
    notifyListeners();
  }

  void selectStationIndex(int newIndex) {
    if (newIndex < 0 || newIndex >= _playlist.length || _playlist.isEmpty) return;

    _switchDebounceTimer?.cancel();
    _reconnectTimer?.cancel();
    _bufferingWatchdogTimer?.cancel();
    _stabilityResetTimer?.cancel();

    _currentIndex = newIndex;
    _shouldBePlaying = true;
    _retryCount = 0;
    _isSwitching = true;
    _isLoading = true;
    _isReconnecting = false;
    _nowPlayingMetadata = '';
    notifyListeners();

    _switchDebounceTimer = Timer(const Duration(milliseconds: 150), () {
      _isSwitching = false;
      _loadAndPlayCurrent();
    });
  }

  Future<void> _loadAndPlayCurrent({bool isReconnect = false}) async {
    final station = currentStation;
    if (station == null) return;

    final int currentGen = ++_loadGeneration;
    if (!isReconnect) {
      _reconnectTimer?.cancel();
    }
    _bufferingWatchdogTimer?.cancel();
    _stabilityResetTimer?.cancel();

    _isLoading = true;
    if (!isReconnect) {
      _nowPlayingMetadata = '';
    }
    notifyListeners();

    try {
      // JustAudioBackground allows only one active AudioPlayer across the app.
      await _disposeExternalPlayer();
      if (currentGen != _loadGeneration || !_shouldBePlaying) return;

      final player = _ensureRadioPlayer();
      final source = _createAudioSource(station);

      _ensureBufferingWatchdog();

      await player.setLoopMode(LoopMode.off);
      await player.setAudioSource(
        source,
        initialPosition: Duration.zero,
        preload: true,
      );

      if (currentGen != _loadGeneration || !_shouldBePlaying) return;

      unawaited(
        player.play().catchError((Object e) {
          debugPrint('Radio play error: $e');
          if (currentGen == _loadGeneration) {
            _handlePlaybackFailure();
          }
        }),
      );
    } catch (e) {
      if (currentGen != _loadGeneration) return;
      debugPrint('Radio load error: $e');
      if (_shouldBePlaying) {
        _scheduleReconnect();
      } else {
        _isLoading = false;
        _isReconnecting = false;
        _errorVersion++;
        _lastErrorMessage = 'Failed to play radio stream.';
        notifyListeners();
      }
    }
  }

  Future<void> playOrPause() async {
    try {
      final player = _radioPlayer;
      if (_isPlaying || (player?.playing ?? false)) {
        _shouldBePlaying = false;
        _reconnectTimer?.cancel();
        _bufferingWatchdogTimer?.cancel();
        _stabilityResetTimer?.cancel();
        _isReconnecting = false;
        _isLoading = false;
        notifyListeners();
        await player?.pause();
      } else {
        _shouldBePlaying = true;
        _retryCount = 0;
        if (player == null ||
            player.processingState == ProcessingState.idle ||
            player.processingState == ProcessingState.completed) {
          await _loadAndPlayCurrent();
        } else {
          _isLoading = true;
          _ensureBufferingWatchdog();
          notifyListeners();
          unawaited(
            player.play().catchError((Object e) {
              debugPrint('Radio resume error: $e');
              _handlePlaybackFailure();
            }),
          );
        }
      }
    } catch (e) {
      debugPrint('Radio playOrPause error: $e');
    }
  }

  Future<void> setVolume(double val) async {
    final clamped = val.clamp(0.0, 1.0);
    _volume = clamped;
    _isMuted = clamped == 0.0;
    notifyListeners();
    try {
      await _radioPlayer?.setVolume(clamped);
    } catch (_) {}
  }

  /// Registers an external `AudioPlayer` (e.g. from `PodcastPlayerPage`) so
  /// only one `just_audio_background` native player exists at a time.
  void registerExternalPlayer(AudioPlayer player) {
    _externalPlayer = player;
  }

  /// Releases any active radio or previous podcast player before a new external
  /// `AudioPlayer` calls `setAudioSource`.
  Future<void> stopForExternalPlayback({AudioPlayer? keepPlayer}) async {
    _cancelTimers();
    _loadGeneration++;
    _shouldBePlaying = false;
    _isPlaying = false;
    _isLoading = false;
    _isReconnecting = false;
    _nowPlayingMetadata = '';

    await _disposeRadioPlayer();

    final ext = _externalPlayer;
    if (ext != null && !identical(ext, keepPlayer)) {
      _externalPlayer = null;
      await _safeStopAndDispose(ext);
    }
    notifyListeners();
  }

  /// Stops radio (and external audio if requested) cleanly when entering video
  /// playback or stopping radio explicitly.
  Future<void> stopRadio({bool includeExternal = false}) async {
    _cancelTimers();
    _loadGeneration++;
    _shouldBePlaying = false;
    _isPlaying = false;
    _isLoading = false;
    _isReconnecting = false;
    _nowPlayingMetadata = '';
    _playlist = const [];
    _currentIndex = 0;

    await _disposeRadioPlayer();
    if (includeExternal) {
      await _disposeExternalPlayer();
    }
    notifyListeners();
  }

  Future<void> _disposeRadioPlayer() async {
    _cancelPlayerSubscriptions();
    final player = _radioPlayer;
    _radioPlayer = null;
    if (player != null) {
      await _safeStopAndDispose(player);
    }
  }

  Future<void> _disposeExternalPlayer() async {
    final ext = _externalPlayer;
    _externalPlayer = null;
    if (ext != null) {
      await _safeStopAndDispose(ext);
    }
  }

  Future<void> _safeStopAndDispose(AudioPlayer player) async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }

  void _cancelTimers() {
    _switchDebounceTimer?.cancel();
    _switchDebounceTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _bufferingWatchdogTimer?.cancel();
    _bufferingWatchdogTimer = null;
    _stabilityResetTimer?.cancel();
    _stabilityResetTimer = null;
  }

  void _cancelPlayerSubscriptions() {
    _playerStateSub?.cancel();
    _playerStateSub = null;
    _icyMetadataSub?.cancel();
    _icyMetadataSub = null;
    _playbackEventSub?.cancel();
    _playbackEventSub = null;
    _errorSub?.cancel();
    _errorSub = null;
  }
}
