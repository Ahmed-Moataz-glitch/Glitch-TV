import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/features/channel_details/data/api/channel_details_api.dart';
import 'package:glitch_tv/features/channel_details/data/models/channel_stream_dto.dart';
import 'package:glitch_tv/features/channel_details/data/models/epg_programme_dto.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/channel_stream_entity.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_channel_aliases.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_programme_entity.dart';
import 'package:glitch_tv/features/channel_details/domain/repo/repo/channel_details_repo.dart';
import 'package:glitch_tv/features/channel_details/domain/use_case/fetch_channel_streams_use_case.dart';
import 'package:glitch_tv/features/channel_details/domain/use_case/fetch_epg_guide_use_case.dart';
import 'package:glitch_tv/features/channel_details/presentation/view/pages/channel_stream_page.dart';
import 'package:glitch_tv/features/channel_details/presentation/view_model/channel_details_cubit.dart';
import 'package:glitch_tv/features/channel_details/presentation/view_model/channel_stream_cubit.dart';
import 'package:glitch_tv/features/channel_details/presentation/view_model/channel_stream_state.dart';
import 'package:glitch_tv/features/home/domain/entities/channel_item_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/channels_response_entity.dart';

ChannelsResponseEntity _makeChannel(String id, String name) {
  return ChannelsResponseEntity(
    id: id,
    name: name,
    altNames: [],
    network: '',
    owners: [],
    country: 'SA',
    categories: ['General'],
    isNsfw: false,
    launched: '',
    closed: '',
    replacedBy: '',
    website: '',
  );
}

void main() {
  group('Channel Details Feature Tests', () {
    test('EpgProgrammeDto parses date correctly', () {
      const rawDate = '20260818143000 +0000';
      final dt = EpgProgrammeDto.parseEpgDate(rawDate);
      expect(dt, isNotNull);
      expect(dt!.year, 2026);
      expect(dt.month, 8);
      expect(dt.day, 18);
    });

    test('parseXmlContent handles preambles and unescaped &', () {
      const rawXml = '''
Some header text before xml preamble
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <programme start="20260818143000 +0000" stop="20260818153000 +0000" channel="OnE.eg">
    <title>Tom & Jerry Show</title>
    <desc>Fun & Entertainment</desc>
  </programme>
</tv>
''';

      final dtos = ChannelDetailsApi.parseXmlContent(rawXml);
      expect(dtos, isNotEmpty);
      expect(dtos.first.channel, 'OnE.eg');
      expect(dtos.first.title, contains('Tom & Jerry'));
    });

    test('parseXmlContent handles malformed XML via RegExp fallback', () {
      const malformedXml = '''
<tv>
  <programme start="20260818143000 +0000" stop="20260818153000 +0000" channel="OnE.eg">
    <title>Broken <Tag Title</title>
    <desc>Unclosed description
  </programme>
</tv>
''';

      final dtos = ChannelDetailsApi.parseXmlContent(malformedXml);
      expect(dtos, isNotEmpty);
      expect(dtos.first.channel, 'OnE.eg');
    });

    test('EpgProgrammeEntity isToday check', () {
      final now = DateTime.now();
      final programme = EpgProgrammeEntity(
        channelId: 'OnE.eg',
        title: 'Test Show',
        subTitle: 'Episode 1',
        description: 'Test description',
        startRaw: '20260818143000 +0000',
        stopRaw: '20260818153000 +0000',
        startTime: now.subtract(const Duration(minutes: 30)),
        stopTime: now.add(const Duration(minutes: 30)),
      );

      expect(programme.isToday, isTrue);
      expect(programme.isLive, isTrue);
    });

    test('ChannelDetailsCubit initializes and filters correctly', () async {
      final mockUseCase = MockFetchEpgGuideUseCase();
      final dummyChannelItem = ChannelItemEntity(
        channel: ChannelsResponseEntity(
          id: 'OnE.eg',
          name: 'ON E',
          altNames: [],
          network: '',
          owners: [],
          country: 'EG',
          categories: ['General'],
          isNsfw: false,
          launched: '',
          closed: '',
          replacedBy: '',
          website: '',
        ),
        logoUrl: 'https://example.com/logo.png',
      );

      final cubit = ChannelDetailsCubit(
        fetchEpgGuideUseCase: mockUseCase,
        channelItem: dummyChannelItem,
      );

      expect(cubit.state, isA<ChannelDetailsInitial>());

      await cubit.loadEpg();

      expect(cubit.state, isA<ChannelDetailsSuccess>());
      final success = cubit.state as ChannelDetailsSuccess;
      expect(success.todayProgrammes.length, 1);
      expect(success.todayProgrammes.first.title, 'Live Show');
    });

    test('ChannelStreamDto parses json correctly', () {
      final json = {
        'channel': 'OnE.eg',
        'feed': 'main',
        'title': 'ON E Live',
        'url': 'https://example.com/stream.m3u8',
        'quality': '1080p',
        'label': 'HD',
        'user_agent': 'CustomUA',
        'referrer': 'https://example.com',
      };

      final dto = ChannelStreamDto.fromJson(json);
      expect(dto.channel, 'OnE.eg');
      expect(dto.url, 'https://example.com/stream.m3u8');
      expect(dto.quality, '1080p');

      final entity = dto.toEntity();
      expect(entity.channelId, 'OnE.eg');
      expect(entity.url, 'https://example.com/stream.m3u8');
    });

    test('ChannelStreamCubit loads stream successfully', () async {
      final mockStreamUseCase = MockFetchChannelStreamsUseCase();
      final dummyChannelItem = ChannelItemEntity(
        channel: ChannelsResponseEntity(
          id: 'OnE.eg',
          name: 'ON E',
          altNames: [],
          network: '',
          owners: [],
          country: 'EG',
          categories: ['General'],
          isNsfw: false,
          launched: '',
          closed: '',
          replacedBy: '',
          website: '',
        ),
        logoUrl: 'https://example.com/logo.png',
      );

      final cubit = ChannelStreamCubit(
        fetchChannelStreamsUseCase: mockStreamUseCase,
        channelItem: dummyChannelItem,
      );

      expect(cubit.state, isA<ChannelStreamInitial>());

      await cubit.loadStreams();

      expect(cubit.state, isA<ChannelStreamSuccess>());
      final success = cubit.state as ChannelStreamSuccess;
      expect(success.streams.length, 1);
      expect(success.selectedStream.url, 'https://example.com/stream.m3u8');
    });

    test('decodeFeedBytes handles gzip and large scanner parses attr order', () {
      const sampleXml = '''<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <programme channel="Rotana Cinema Masr.sa" start="20261203120000 +0000" stop="20261203140000 +0000">
    <title lang="ar">فص ملح وداخ</title>
    <desc>Tom&#39;s &amp; Jerry&#x27;s Movie</desc>
  </programme>
  <programme channel='OtherChannel.eg' start='20261203120000 +0000' stop='20261203130000 +0000'>
    <title>Ignored Show</title>
  </programme>
</tv>''';

      final gzipped = gzip.encode(utf8.encode(sampleXml));
      final decoded = ChannelDetailsApi.decodeFeedBytes(gzipped);
      final dtos = ChannelDetailsApi.parseXmlContent(
        decoded,
        allowedChannels: {'rotana cinema masr.sa'},
      );

      expect(dtos.length, 1);
      expect(dtos.first.channel, 'Rotana Cinema Masr.sa');
      expect(dtos.first.title, 'فص ملح وداخ');
      expect(dtos.first.desc, contains("Tom's & Jerry's"));

      // Large XML (>256KB) triggers zero-DOM O(N) scanner path
      final largeXml = StringBuffer('<tv>');
      for (int i = 0; i < 3500; i++) {
        largeXml.write(
          '<programme start="20261203010000 +0000" stop="20261203020000 +0000" channel="Noise$i.tv">'
          '<title>Noise Programme $i with extra padding text</title></programme>',
        );
      }
      largeXml.write(
        '<programme channel="Rally.TV.de" start="20261203030000 +0000" stop="20261203040000 +0000">'
        '<title>WRC &#39;Rally&#x27; Highlights</title></programme></tv>',
      );

      final largeDtos = ChannelDetailsApi.parseXmlContent(
        largeXml.toString(),
        allowedChannels: {'rally.tv.de'},
      );
      expect(largeDtos.length, 1);
      expect(largeDtos.first.title, "WRC 'Rally' Highlights");
    });

    test('ChannelDetailsCubit resolves all mapped aliases without cross-contamination', () async {
      final now = DateTime.now();
      final feedProgrammes = <EpgProgrammeEntity>[
        for (final entry in EpgChannelAliases.feedChannelToAppChannel.entries)
          EpgProgrammeEntity(
            channelId: entry.key.toUpperCase(), // verify case-insensitive lookup
            title: 'Show for ${entry.value}',
            subTitle: '',
            description: '',
            startRaw: '20261203100000 +0000',
            stopRaw: '20261203110000 +0000',
            startTime: now.subtract(const Duration(minutes: 15)),
            stopTime: now.add(const Duration(minutes: 45)),
          ),
        // Duplicate entry on MBC Masr should be deduplicated
        EpgProgrammeEntity(
          channelId: 'MBC MASR.sa',
          title: 'Show for MBCMasr.eg',
          subTitle: '',
          description: '',
          startRaw: '20261203100000 +0000',
          stopRaw: '20261203110000 +0000',
          startTime: now.subtract(const Duration(minutes: 15)),
          stopTime: now.add(const Duration(minutes: 45)),
        ),
      ];

      final repoUseCase = _StaticEpgUseCase(feedProgrammes);

      // Every mapped app channel should receive exactly 1 matching live programme
      for (final appId in EpgChannelAliases.feedChannelToAppChannel.values.toSet()) {
        final cubit = ChannelDetailsCubit(
          fetchEpgGuideUseCase: repoUseCase,
          channelItem: ChannelItemEntity(
            channel: _makeChannel(appId, appId),
            logoUrl: '',
          ),
        );
        await cubit.loadEpg();
        expect(cubit.state, isA<ChannelDetailsSuccess>(), reason: 'Failed for $appId');
        final state = cubit.state as ChannelDetailsSuccess;
        expect(state.todayProgrammes.length, 1, reason: 'Expected 1 show for $appId');
        expect(state.todayProgrammes.first.title, 'Show for $appId');
        expect(state.currentLiveProgramme, isNotNull, reason: 'Expected live show for $appId');
        await cubit.close();
      }

      // Verify short display name does NOT cross-match suffix-similar channels
      final masrCubit = ChannelDetailsCubit(
        fetchEpgGuideUseCase: repoUseCase,
        channelItem: ChannelItemEntity(
          channel: _makeChannel('MBCMasr.eg', 'MBC Masr'),
          logoUrl: '',
        ),
      );
      await masrCubit.loadEpg();
      final masrState = masrCubit.state as ChannelDetailsSuccess;
      expect(masrState.todayProgrammes.length, 1);
      expect(masrState.todayProgrammes.first.title, 'Show for MBCMasr.eg');
      await masrCubit.close();
    });

    test('EpgProgrammeEntity handles 23:59:59 midnight boundary', () {
      final date = DateTime(2026, 12, 3);
      final lateProgramme = EpgProgrammeEntity(
        channelId: 'LBC.sa',
        title: 'Midnight News',
        subTitle: '',
        description: '',
        startRaw: '',
        stopRaw: '',
        startTime: DateTime(2026, 12, 3, 23, 59, 59),
        stopTime: DateTime(2026, 12, 4, 0, 30, 0),
      );

      expect(lateProgramme.isOnDate(date), isTrue);
      expect(lateProgramme.isOnDate(DateTime(2026, 12, 4)), isTrue);
    });

    test('ChannelStreamRecoveryPolicy ignores inactive lifecycle and retries in-place first', () {
      expect(
        ChannelStreamRecoveryPolicy.shouldPauseForLifecycle(
          AppLifecycleState.inactive,
        ),
        isFalse,
      );
      expect(
        ChannelStreamRecoveryPolicy.shouldPauseForLifecycle(
          AppLifecycleState.paused,
        ),
        isTrue,
      );
      expect(
        ChannelStreamRecoveryPolicy.shouldPauseForLifecycle(
          AppLifecycleState.detached,
        ),
        isTrue,
      );

      expect(
        ChannelStreamRecoveryPolicy.decideFailureAction(
          retryCount: 0,
          hasMultipleFeeds: true,
        ),
        StreamFailureAction.retryInPlace,
      );
      expect(
        ChannelStreamRecoveryPolicy.decideFailureAction(
          retryCount: 1,
          hasMultipleFeeds: false,
        ),
        StreamFailureAction.retryInPlace,
      );
      expect(
        ChannelStreamRecoveryPolicy.decideFailureAction(
          retryCount: ChannelStreamRecoveryPolicy.maxInPlaceRetries,
          hasMultipleFeeds: true,
        ),
        StreamFailureAction.switchFeed,
      );
      expect(
        ChannelStreamRecoveryPolicy.decideFailureAction(
          retryCount: ChannelStreamRecoveryPolicy.maxInPlaceRetries,
          hasMultipleFeeds: false,
        ),
        StreamFailureAction.showError,
      );
    });
  });
}

class _StaticEpgUseCase implements FetchEpgGuideUseCase {
  final List<EpgProgrammeEntity> programmes;
  _StaticEpgUseCase(this.programmes);

  @override
  Future<ApiResult<List<EpgProgrammeEntity>>> call({bool forceRefresh = false}) async {
    return ApiSuccess(programmes);
  }
}

class MockFetchChannelStreamsUseCase implements FetchChannelStreamsUseCase {
  @override
  ChannelDetailsRepo get repo => throw UnimplementedError();

  @override
  Future<ApiResult<List<ChannelStreamEntity>>> call(
    String channelId, {
    bool forceRefresh = false,
  }) async {
    return ApiSuccess([
      const ChannelStreamEntity(
        channelId: 'OnE.eg',
        title: 'ON E Live Stream',
        url: 'https://example.com/stream.m3u8',
        quality: '1080p',
      ),
    ]);
  }
}

class MockFetchEpgGuideUseCase implements FetchEpgGuideUseCase {
  @override
  Future<ApiResult<List<EpgProgrammeEntity>>> call({bool forceRefresh = false}) async {
    final now = DateTime.now();
    return ApiSuccess([
      EpgProgrammeEntity(
        channelId: 'OnE.eg',
        title: 'Live Show',
        subTitle: 'Season 1',
        description: 'Live description',
        startRaw: '20260818143000 +0000',
        stopRaw: '20260818153000 +0000',
        startTime: now.subtract(const Duration(minutes: 10)),
        stopTime: now.add(const Duration(minutes: 50)),
      ),
    ]);
  }
}
