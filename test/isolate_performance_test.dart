import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/features/channel_details/data/api/channel_details_api.dart';
import 'package:glitch_tv/features/channel_details/data/models/channel_stream_dto.dart';
import 'package:glitch_tv/features/channel_details/data/models/epg_programme_dto.dart';
import 'package:glitch_tv/features/channel_details/data/repo/data_source/channel_details_data_source_impl.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_programme_entity.dart';
import 'package:glitch_tv/features/channel_details/domain/repo/repo/channel_details_repo.dart';
import 'package:glitch_tv/features/channel_details/domain/use_case/fetch_epg_guide_use_case.dart';
import 'package:glitch_tv/features/channel_details/presentation/view_model/channel_details_cubit.dart';
import 'package:glitch_tv/features/favorites/data/models/favorite_channel_dto.dart';
import 'package:glitch_tv/features/favorites/data/repo/data_source/favorites_local_data_source_impl.dart';
import 'package:glitch_tv/features/home/data/api/home_api.dart';
import 'package:glitch_tv/features/home/data/models/channels_response_dto.dart';
import 'package:glitch_tv/features/home/data/models/logos_response_dto.dart';
import 'package:glitch_tv/features/home/data/models/podcast_dto.dart';
import 'package:glitch_tv/features/home/data/models/radio_station_dto.dart';
import 'package:glitch_tv/features/home/data/repo/data_source/home_data_source_impl.dart';
import 'package:glitch_tv/features/home/data/repo/repo/home_repo_impl.dart';
import 'package:glitch_tv/features/home/domain/entities/channel_item_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/channels_response_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/podcast_entity.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_channels_use_case.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_logos_use_case.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_podcasts_use_case.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_radio_stations_use_case.dart';
import 'package:glitch_tv/features/home/presentation/view/widgets/podcast_tab_view.dart';
import 'package:glitch_tv/features/home/presentation/view/widgets/radio_tab_view.dart';
import 'package:glitch_tv/features/home/presentation/view_model/home_cubit.dart';
import 'package:glitch_tv/features/podcast_details/data/api/podcast_details_api.dart';
import 'package:glitch_tv/features/podcast_details/data/models/podcast_episode_dto.dart';
import 'package:glitch_tv/features/podcast_details/data/repo/data_source/podcast_details_data_source_impl.dart';
import 'package:glitch_tv/features/podcast_details/data/repo/repo/podcast_details_repo_impl.dart';
import 'package:glitch_tv/features/podcast_details/domain/use_case/fetch_podcast_episodes_use_case.dart';
import 'package:glitch_tv/features/podcast_details/presentation/view_model/podcast_details_cubit.dart';
import 'package:glitch_tv/features/podcast_details/presentation/view_model/podcast_details_state.dart';
import 'package:glitch_tv/l10n/app_localizations.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('isolate_perf_test_');
    Hive.init(tempDir.path);
  });

  tearDownAll(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Isolate offloading verification', () {
    test('ChannelDetailsDataSourceImpl and ChannelDetailsCubit handle 100+ EPG items in Isolate', () async {
      final api = _FakeChannelDetailsApi(epgCount: 120, streamCount: 80);
      final dataSource = ChannelDetailsDataSourceImpl(api);

      final epgRes = await dataSource.fetchEpgGuide();
      expect(epgRes, isA<ApiSuccess<List<EpgProgrammeEntity>>>());
      final allProgrammes = (epgRes as ApiSuccess<List<EpgProgrammeEntity>>).data!;
      expect(allProgrammes.length, 120);

      final streamsRes = await dataSource.fetchStreamsForChannel('MBCMasr.eg');
      expect(streamsRes, isA<ApiSuccess>());

      final channelItem = ChannelItemEntity(
        channel: ChannelsResponseEntity(id: 'MBCMasr.eg', name: 'MBC Masr'),
        logoUrl: '',
      );
      final cubit = ChannelDetailsCubit(
        fetchEpgGuideUseCase: FetchEpgGuideUseCase(_DirectChannelDetailsRepo(dataSource)),
        channelItem: channelItem,
      );

      await cubit.loadEpg();
      expect(cubit.state, isA<ChannelDetailsSuccess>());
      final success = cubit.state as ChannelDetailsSuccess;
      expect(success.todayProgrammes.length, 120);
      await cubit.close();
    });

    test('HomeDataSourceImpl and HomeCubit process 60+ items in Isolate', () async {
      final homeApi = _FakeHomeApi(count: 80);
      final dataSource = HomeDataSourceImpl(homeApi);
      final repo = HomeRepoImpl(dataSource);
      final cubit = HomeCubit(
        fetchLogosUseCase: FetchLogosUseCase(repo),
        fetchChannelsUseCase: FetchChannelsUseCase(repo),
        fetchRadioStationsUseCase: FetchRadioStationsUseCase(repo),
        fetchPodcastsUseCase: FetchPodcastsUseCase(repo),
      );

      await cubit.loadData();
      expect(cubit.state, isA<HomeSuccess>());
      final state = cubit.state as HomeSuccess;
      expect(state.radioStations.length, 80);
      expect(state.podcasts.length, 80);
      expect(state.allItems.length, greaterThanOrEqualTo(1));
      await cubit.close();
    });

    test('PodcastDetailsDataSourceImpl and PodcastDetailsCubit filter 120 episodes in Isolate', () async {
      final api = _FakePodcastDetailsApi(count: 120);
      final dataSource = PodcastDetailsDataSourceImpl(api);
      final repo = PodcastDetailsRepoImpl(dataSource);
      const podcast = PodcastEntity(
        id: 'pod-1',
        name: 'Test Pod',
        host: 'Host',
        artworkUrl: '',
        feedUrl: 'https://example.com/feed.xml',
        episodesCount: 120,
        category: 'Technology',
      );

      final cubit = PodcastDetailsCubit(
        fetchPodcastEpisodesUseCase: FetchPodcastEpisodesUseCase(repo),
        podcast: podcast,
      );

      await cubit.loadEpisodes();
      expect(cubit.state, isA<PodcastDetailsSuccess>());
      var state = cubit.state as PodcastDetailsSuccess;
      expect(state.filteredEpisodes.length, 120);

      cubit.searchEpisodes('Episode 119');
      await Future<void>.delayed(const Duration(milliseconds: 260));
      state = cubit.state as PodcastDetailsSuccess;
      expect(state.filteredEpisodes.length, 1);
      expect(state.filteredEpisodes.first.title, 'Episode 119');

      await cubit.close();
    });

    test('FavoritesLocalDataSourceImpl decodes 15+ favorites in Isolate', () async {
      final ds = FavoritesLocalDataSourceImpl();
      if (Hive.isBoxOpen(FavoritesLocalDataSourceImpl.boxName)) {
        await Hive.box<dynamic>(FavoritesLocalDataSourceImpl.boxName).clear();
      }
      for (int i = 0; i < 15; i++) {
        await ds.saveFavoriteChannel(
          FavoriteChannelDto(
            id: 'ch_$i.eg',
            name: 'Channel $i',
            altNames: const [],
            network: '',
            owners: const [],
            country: 'EG',
            categories: const ['General'],
            isNsfw: false,
            launched: '',
            closed: '',
            replacedBy: '',
            website: '',
            logoUrl: '',
          ),
        );
      }

      final loaded = await ds.getFavoriteChannels();
      expect(loaded.length, 15);
    });

    testWidgets('RadioTabView and PodcastTabView filter 60+ items in Isolate', (tester) async {
      final homeApi = _FakeHomeApi(count: 60);
      final dataSource = HomeDataSourceImpl(homeApi);
      final repo = HomeRepoImpl(dataSource);
      final cubit = HomeCubit(
        fetchLogosUseCase: FetchLogosUseCase(repo),
        fetchChannelsUseCase: FetchChannelsUseCase(repo),
        fetchRadioStationsUseCase: FetchRadioStationsUseCase(repo),
        fetchPodcastsUseCase: FetchPodcastsUseCase(repo),
      );

      await tester.runAsync(() => cubit.loadData());

      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(411, 869),
          builder: (_, __) => MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(child: RadioTabView(homeCubit: cubit)),
                  Expanded(child: PodcastTabView(homeCubit: cubit)),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      await tester.pump();

      expect(find.text('Radio Station 0'), findsOneWidget);
      expect(find.text('Podcast 0'), findsOneWidget);

      await cubit.close();
    });
  });
}

class _DirectChannelDetailsRepo extends ChannelDetailsRepo {
  final ChannelDetailsDataSourceImpl dataSource;
  _DirectChannelDetailsRepo(this.dataSource);

  @override
  Future<ApiResult<List<EpgProgrammeEntity>>> fetchEpgGuide({bool forceRefresh = false}) =>
      dataSource.fetchEpgGuide(forceRefresh: forceRefresh);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeChannelDetailsApi extends ChannelDetailsApi {
  final int epgCount;
  final int streamCount;

  _FakeChannelDetailsApi({required this.epgCount, required this.streamCount});

  static String _formatEpg(DateTime dt) {
    final utc = dt.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${utc.year}${two(utc.month)}${two(utc.day)}${two(utc.hour)}${two(utc.minute)}${two(utc.second)} +0000';
  }

  @override
  Future<ApiResult<List<EpgProgrammeDto>>> fetchEpgGuide({bool forceRefresh = false}) async {
    final now = DateTime.now();
    final baseStart = DateTime(now.year, now.month, now.day, 10, 0);
    final list = List.generate(epgCount, (i) {
      final start = baseStart.add(Duration(minutes: i));
      final stop = start.add(const Duration(minutes: 1));
      return EpgProgrammeDto(
        channel: 'MBCMasr.eg',
        start: _formatEpg(start),
        stop: _formatEpg(stop),
        title: 'Show $i',
        subTitle: '',
        desc: 'Desc $i',
      );
    });
    return ApiSuccess(list);
  }

  @override
  Future<ApiResult<List<ChannelStreamDto>>> fetchStreams({bool forceRefresh = false}) async {
    final list = List.generate(streamCount, (i) {
      return ChannelStreamDto(
        channel: i == 0 ? 'MBCMasr.eg' : 'Other$i.eg',
        title: 'Stream $i',
        url: 'https://example.com/s$i.m3u8',
      );
    });
    return ApiSuccess(list);
  }
}

class _FakeHomeApi extends HomeApi {
  final int count;
  _FakeHomeApi({required this.count});

  @override
  Future<ApiResult<List<LogosResponseDto>>> fetchLogos({bool forceRefresh = false}) async {
    return ApiSuccess(
      List.generate(count, (i) {
        return LogosResponseDto(
          channel: i == 0 ? 'MBCMasr.eg' : 'Channel$i.eg',
          inUse: true,
          url: 'https://example.com/logo_$i.png',
        );
      }),
    );
  }

  @override
  Future<ApiResult<List<ChannelsResponseDto>>> fetchChannels({bool forceRefresh = false}) async {
    return ApiSuccess(
      List.generate(count, (i) {
        return ChannelsResponseDto(
          id: i == 0 ? 'MBCMasr.eg' : 'Channel$i.eg',
          name: i == 0 ? 'MBC Masr' : 'Channel $i',
          categories: const ['General'],
          isNsfw: false,
          closed: '',
        );
      }),
    );
  }

  @override
  Future<ApiResult<List<RadioStationDto>>> fetchRadioStations({bool forceRefresh = false}) async {
    return ApiSuccess(
      List.generate(count, (i) {
        return RadioStationDto(
          stationUuid: 'rad-$i',
          name: 'Radio Station $i',
          url: 'https://example.com/r$i.mp3',
          urlResolved: '',
          favicon: '',
          tags: 'news',
          country: 'EG',
          state: '',
          language: 'ar',
          votes: i,
        );
      }),
    );
  }

  @override
  Future<ApiResult<List<PodcastDto>>> fetchPodcasts({bool forceRefresh = false}) async {
    return ApiSuccess(
      List.generate(count, (i) {
        return PodcastDto(
          collectionId: i,
          collectionName: 'Podcast $i',
          artistName: 'Host $i',
          artworkUrl600: '',
          feedUrl: 'https://example.com/p$i.xml',
          trackCount: 10,
          primaryGenreName: 'Technology',
        );
      }),
    );
  }
}

class _FakePodcastDetailsApi extends PodcastDetailsApi {
  final int count;
  _FakePodcastDetailsApi({required this.count});

  @override
  Future<ApiResult<List<PodcastEpisodeDto>>> fetchEpisodes({
    required String feedUrl,
    String fallbackArtwork = '',
    bool forceRefresh = false,
  }) async {
    return ApiSuccess(
      List.generate(count, (i) {
        return PodcastEpisodeDto(
          id: 'ep-$i',
          title: 'Episode $i',
          description: 'Episode description $i',
          audioUrl: 'https://example.com/ep$i.mp3',
          duration: '10m',
          pubDate: '01 Dec 2026',
          artworkUrl: '',
          episodeNumber: '$i',
        );
      }),
    );
  }
}
