import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DataUsageSnapshot {
  final int totalBytes;
  final int sessionBytes;
  final bool usesSystemStats;

  const DataUsageSnapshot({
    required this.totalBytes,
    required this.sessionBytes,
    required this.usesSystemStats,
  });

  double get totalMegabytes => totalBytes / (1024 * 1024);
  double get sessionMegabytes => sessionBytes / (1024 * 1024);
}

class DataUsageService extends ChangeNotifier with WidgetsBindingObserver {
  DataUsageService._() {
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // Safe when accessed before binding initialization in unit tests.
    }
  }

  static final DataUsageService instance = DataUsageService._();

  static const MethodChannel _channel = MethodChannel(
    'com.example.glitch_tv/data_usage',
  );
  static const String _totalBytesKey = 'data_usage_total_bytes';
  static const String _lastUidBytesKey = 'data_usage_last_uid_bytes';

  int? _sessionStartCounterBytes;
  int _fallbackTrackedBytes = 0;
  bool _initialized = false;
  Future<DataUsageSnapshot>? _inFlightRefresh;

  DataUsageSnapshot _snapshot = const DataUsageSnapshot(
    totalBytes: 0,
    sessionBytes: 0,
    usesSystemStats: false,
  );

  DataUsageSnapshot get snapshot => _snapshot;

  static String formatMegabytesValue(int bytes) {
    final safeBytes = bytes < 0 ? 0 : bytes;
    final mb = safeBytes / (1024 * 1024);
    if (mb >= 100) {
      return mb.toStringAsFixed(1);
    }
    return mb.toStringAsFixed(2);
  }

  /// Pure accumulation helper that persists usage across app restarts and
  /// handles Android UID counter resets after device reboots.
  static ({
    int totalBytes,
    int sessionBytes,
    int lastCounterBytes,
    int sessionStartBytes,
  }) computeUpdatedUsage({
    required int currentCounterBytes,
    required int? previousLastCounterBytes,
    required int previousStoredTotalBytes,
    required int? sessionStartCounterBytes,
  }) {
    final safeCurrent = currentCounterBytes < 0 ? 0 : currentCounterBytes;
    final safeStored = previousStoredTotalBytes < 0 ? 0 : previousStoredTotalBytes;

    final int newTotal;
    if (previousLastCounterBytes == null) {
      newTotal = safeStored;
    } else if (safeCurrent >= previousLastCounterBytes) {
      newTotal = safeStored + (safeCurrent - previousLastCounterBytes);
    } else {
      // Device rebooted and OS UID counter reset to 0.
      newTotal = safeStored + safeCurrent;
    }

    final int effectiveSessionStart;
    final int sessionBytes;
    if (sessionStartCounterBytes == null) {
      effectiveSessionStart = safeCurrent;
      sessionBytes = 0;
    } else if (safeCurrent >= sessionStartCounterBytes) {
      effectiveSessionStart = sessionStartCounterBytes;
      sessionBytes = safeCurrent - sessionStartCounterBytes;
    } else {
      effectiveSessionStart = safeCurrent;
      sessionBytes = safeCurrent;
    }

    return (
      totalBytes: newTotal,
      sessionBytes: sessionBytes,
      lastCounterBytes: safeCurrent,
      sessionStartBytes: effectiveSessionStart,
    );
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(refresh());
    }
  }

  /// Records bytes transferred through Dart HTTP fallback when OS UID stats
  /// are unavailable on the current platform.
  void recordFallbackBytes(int bytes) {
    if (bytes <= 0) return;
    _fallbackTrackedBytes += bytes;
  }

  Future<({int bytes, bool isSystem})> _readCurrentCounter() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final raw = await _channel.invokeMethod<num>('getUidBytes');
        if (raw != null && raw >= 0) {
          return (bytes: raw.toInt(), isSystem: true);
        }
      } catch (_) {
        // Fallback to Dart HTTP byte counter.
      }
    }
    return (bytes: _fallbackTrackedBytes, isSystem: false);
  }

  Future<DataUsageSnapshot> refresh() {
    final active = _inFlightRefresh;
    if (active != null) return active;

    final future = _performRefresh();
    _inFlightRefresh = future;
    future.whenComplete(() {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    });
    return future;
  }

  Future<DataUsageSnapshot> _performRefresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final reading = await _readCurrentCounter();
      final previousTotal = prefs.getInt(_totalBytesKey) ?? 0;
      final previousLast = prefs.getInt(_lastUidBytesKey);

      final updated = computeUpdatedUsage(
        currentCounterBytes: reading.bytes,
        previousLastCounterBytes: previousLast,
        previousStoredTotalBytes: previousTotal,
        sessionStartCounterBytes: _sessionStartCounterBytes,
      );

      _sessionStartCounterBytes = updated.sessionStartBytes;
      await prefs.setInt(_totalBytesKey, updated.totalBytes);
      await prefs.setInt(_lastUidBytesKey, updated.lastCounterBytes);

      final nextSnapshot = DataUsageSnapshot(
        totalBytes: updated.totalBytes,
        sessionBytes: updated.sessionBytes,
        usesSystemStats: reading.isSystem,
      );
      final changed = _snapshot.totalBytes != nextSnapshot.totalBytes ||
          _snapshot.sessionBytes != nextSnapshot.sessionBytes ||
          _snapshot.usesSystemStats != nextSnapshot.usesSystemStats;
      _snapshot = nextSnapshot;
      if (changed) {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('DataUsageService.refresh error: $e');
    }
    return _snapshot;
  }

  Future<void> reset() async {
    if (_inFlightRefresh != null) {
      try {
        await _inFlightRefresh;
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final reading = await _readCurrentCounter();
      if (!reading.isSystem) {
        _fallbackTrackedBytes = 0;
      }
      final anchor = reading.isSystem ? reading.bytes : 0;
      _sessionStartCounterBytes = anchor;
      await prefs.setInt(_totalBytesKey, 0);
      await prefs.setInt(_lastUidBytesKey, anchor);

      _snapshot = DataUsageSnapshot(
        totalBytes: 0,
        sessionBytes: 0,
        usesSystemStats: reading.isSystem,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('DataUsageService.reset error: $e');
    }
  }
}
