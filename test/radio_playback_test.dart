import 'package:flutter_test/flutter_test.dart';
import 'package:glitch_tv/core/services/radio_audio_controller.dart';
import 'package:glitch_tv/features/home/data/models/radio_station_dto.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  group('Radio Stream URL Normalization Tests', () {
    test('normalizes Zeno edge-node URLs with expired zt/zs tokens', () {
      const staleZeno =
          'https://stream-159.zeno.fm/qb1zvsykm98uv?zt=eyJhbGciOiJIUzI1NiJ9.expired';
      const staleZs =
          'https://stream-40.zeno.fm/xa4yhh4k838uv?zs=gojgaFRaRrK1wgGIwdv6xA';
      const aacZeno = 'https://stream.zeno.fm/egynebf171zuv.acc';

      expect(
        RadioStationDto.normalizeStreamUrl(staleZeno),
        'https://stream.zeno.fm/qb1zvsykm98uv',
      );
      expect(
        RadioStationDto.normalizeStreamUrl(staleZs),
        'https://stream.zeno.fm/xa4yhh4k838uv',
      );
      expect(
        RadioStationDto.normalizeStreamUrl(aacZeno),
        'https://stream.zeno.fm/egynebf171zuv.acc',
      );
    });

    test('normalizes RadioJar edge-node URLs and strips HTML entity junk', () {
      const messyRadioJar =
          'http://n0c.radiojar.com/8s5u5tpdtwzuv?rj-ttl=5&amp;rj-tok=AAABdI5&amp;autoplay=1%22%20type=%22audio/mpeg';
      const tlsRadioJar =
          'https://n0a.radiojar.com/0tpy1h0kxtzuv?rj-ttl=5&rj-tok=AAABhdg';

      expect(
        RadioStationDto.normalizeStreamUrl(messyRadioJar),
        'https://stream.radiojar.com/8s5u5tpdtwzuv',
      );
      expect(
        RadioStationDto.normalizeStreamUrl(tlsRadioJar),
        'https://stream.radiojar.com/0tpy1h0kxtzuv',
      );
    });

    test('preserves normal Shoutcast and FastCast stream URLs', () {
      const shoutcast = 'http://198.244.189.86:8000/listen/corleone';
      const fastcast = 'https://eu1.fastcast4u.com/proxy/prontofm?mp=/1';

      expect(RadioStationDto.normalizeStreamUrl(shoutcast), shoutcast);
      expect(RadioStationDto.normalizeStreamUrl(fastcast), fastcast);
    });

    test('RadioStationDto.toEntity uses normalized stream URL', () {
      final dto = RadioStationDto(
        stationUuid: 'st-1',
        name: 'Nogoum FM',
        url: 'https://stream-159.zeno.fm/qb1zvsykm98uv?zt=expired',
        urlResolved: 'https://stream-159.zeno.fm/qb1zvsykm98uv?zt=expired',
        favicon: '',
        tags: 'pop',
        country: 'Egypt',
        state: '',
        language: 'ar',
        votes: 100,
      );

      final entity = dto.toEntity();
      expect(entity.streamUrl, 'https://stream.zeno.fm/qb1zvsykm98uv');
    });
  });

  group('Radio Reconnect Decision & Backoff Tests', () {
    test('shouldAutoReconnect handles completed/idle/error vs paused', () {
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: true,
          processingState: ProcessingState.completed,
          hasError: false,
          retryCount: 0,
        ),
        isTrue,
      );
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: true,
          processingState: ProcessingState.idle,
          hasError: false,
          retryCount: 1,
        ),
        isTrue,
      );
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: true,
          processingState: ProcessingState.ready,
          hasError: true,
          retryCount: 2,
        ),
        isTrue,
      );
      // Intentional ready+paused (not error) should not reconnect loops
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: true,
          processingState: ProcessingState.ready,
          hasError: false,
          retryCount: 0,
        ),
        isFalse,
      );
      // Stopped/paused by user must never auto-reconnect
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: false,
          processingState: ProcessingState.completed,
          hasError: true,
          retryCount: 0,
        ),
        isFalse,
      );
      // Caps at maxReconnectAttempts
      expect(
        RadioAudioController.shouldAutoReconnect(
          shouldBePlaying: true,
          processingState: ProcessingState.completed,
          hasError: true,
          retryCount: RadioAudioController.maxReconnectAttempts,
        ),
        isFalse,
      );
    });

    test('nextRetryDelay uses progressive backoff capped safely', () {
      expect(
        RadioAudioController.nextRetryDelay(0, immediateFirst: true),
        const Duration(milliseconds: 300),
      );
      expect(
        RadioAudioController.nextRetryDelay(0),
        const Duration(milliseconds: 500),
      );
      expect(
        RadioAudioController.nextRetryDelay(3),
        const Duration(seconds: 6),
      );
      expect(
        RadioAudioController.nextRetryDelay(99),
        const Duration(seconds: 30),
      );
    });

    test('shouldReconnectOnStall skips reconnect while buffer advances', () {
      // Buffering is still making progress on a slow connection -> do not kill connection
      expect(
        RadioAudioController.shouldReconnectOnStall(
          isPlaying: false,
          processingState: ProcessingState.buffering,
          currentBuffered: const Duration(seconds: 6),
          previousBuffered: const Duration(seconds: 3),
        ),
        isFalse,
      );

      // Buffering completely stalled without progress -> trigger reconnect
      expect(
        RadioAudioController.shouldReconnectOnStall(
          isPlaying: false,
          processingState: ProcessingState.buffering,
          currentBuffered: const Duration(seconds: 3),
          previousBuffered: const Duration(seconds: 3),
        ),
        isTrue,
      );

      // Actively playing with advancing buffer -> never reconnect
      expect(
        RadioAudioController.shouldReconnectOnStall(
          isPlaying: true,
          processingState: ProcessingState.ready,
          currentBuffered: const Duration(seconds: 10),
          previousBuffered: const Duration(seconds: 10),
        ),
        isFalse,
      );
    });
  });
}
