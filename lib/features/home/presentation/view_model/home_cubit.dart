import 'dart:async';
import 'dart:isolate';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/features/home/data/models/channels_model.dart';
import 'package:glitch_tv/features/home/domain/entities/channel_item_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/channels_response_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/logos_response_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/podcast_entity.dart';
import 'package:glitch_tv/features/home/domain/entities/radio_station_entity.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_channels_use_case.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_logos_use_case.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_podcasts_use_case.dart';
import 'package:glitch_tv/features/channel_details/data/api/channel_details_api.dart';
import 'package:glitch_tv/features/home/domain/use_case/fetch_radio_stations_use_case.dart';

part 'home_state.dart';

class HomeCubit extends Cubit<HomeState> {
  final FetchLogosUseCase fetchLogosUseCase;
  final FetchChannelsUseCase fetchChannelsUseCase;
  final FetchRadioStationsUseCase fetchRadioStationsUseCase;
  final FetchPodcastsUseCase fetchPodcastsUseCase;

  List<ChannelItemEntity> _allItemEntities = [];
  List<ChannelItemEntity> _featuredItemEntities = [];
  List<RadioStationEntity> _radioStations = [];
  List<PodcastEntity> _podcasts = [];
  List<String> _categories = ['All'];
  String _selectedCategory = 'All';
  String _searchQuery = '';
  Timer? _searchDebounce;
  Timer? _prewarmTimer;
  int _filterGeneration = 0;

  static final RegExp _nonAlnumSpaceRegex = RegExp(r'[^a-zA-Z0-9]');

  HomeCubit({
    required this.fetchLogosUseCase,
    required this.fetchChannelsUseCase,
    required this.fetchRadioStationsUseCase,
    required this.fetchPodcastsUseCase,
  }) : super(HomeInitial());

  @override
  Future<void> close() {
    _searchDebounce?.cancel();
    _prewarmTimer?.cancel();
    return super.close();
  }

  static ({
    List<ChannelItemEntity> items,
    List<String> categories,
  }) _buildChannelCatalog({
    required List<LogosResponseEntity> logosList,
    required List<ChannelsResponseEntity> channelsList,
    required List<String> targetChannelIds,
  }) {
    final Map<String, ChannelsResponseEntity> channelMap = {
      for (final ch in channelsList) ch.id.toLowerCase(): ch,
    };

    final Map<String, LogosResponseEntity> logoMap = {};
    for (final logo in logosList) {
      if (logo.inUse && logo.url.isNotEmpty) {
        logoMap.putIfAbsent(logo.channel.toLowerCase(), () => logo);
      }
    }

    final Set<String> categoriesSet = {'All'};
    final List<ChannelItemEntity> itemEntities = [];
    final Set<String> processedChannels = {};

    for (final targetId in targetChannelIds) {
      final lowerTargetId = targetId.toLowerCase();
      if (processedChannels.contains(lowerTargetId)) continue;

      final logo = logoMap[lowerTargetId];
      if (logo == null) continue;

      processedChannels.add(lowerTargetId);

      final channelObj = channelMap[lowerTargetId];
      if (channelObj != null &&
          (channelObj.isNsfw || channelObj.closed.isNotEmpty)) {
        continue;
      }

      final channel = channelObj ??
          ChannelsResponseEntity(
            id: targetId,
            name: _formatChannelName(targetId),
            altNames: const [],
            network: '',
            owners: const [],
            country: '',
            categories: const ['General'],
            isNsfw: false,
            launched: '',
            closed: '',
            replacedBy: '',
            website: '',
          );

      for (final cat in channel.categories) {
        if (cat.isNotEmpty) {
          final formattedCat = cat[0].toUpperCase() + cat.substring(1);
          categoriesSet.add(formattedCat);
        }
      }

      itemEntities.add(ChannelItemEntity(
        channel: channel,
        logoUrl: logo.url,
      ));
    }

    final categories = categoriesSet.toList()
      ..sort((a, b) {
        if (a == 'All') return -1;
        if (b == 'All') return 1;
        return a.compareTo(b);
      });

    return (items: itemEntities, categories: categories);
  }

  static List<ChannelItemEntity> _filterChannelItems({
    required List<ChannelItemEntity> allItems,
    required String selectedCategory,
    required String searchQuery,
  }) {
    Iterable<ChannelItemEntity> filtered = allItems;

    if (selectedCategory != 'All') {
      final targetLower = selectedCategory.toLowerCase();
      filtered = filtered.where((item) {
        return item.channel.categories.any(
          (c) => c.isNotEmpty && c.toLowerCase() == targetLower,
        );
      });
    }

    if (searchQuery.isNotEmpty) {
      filtered = filtered.where((item) {
        final name = item.channel.name.toLowerCase();
        final id = item.channel.id.toLowerCase();
        return name.contains(searchQuery) || id.contains(searchQuery);
      });
    }

    return filtered.toList();
  }

  static Future<({
    List<ChannelItemEntity> items,
    List<String> categories,
  })> _buildCatalogInIsolate({
    required List<LogosResponseEntity> logosList,
    required List<ChannelsResponseEntity> channelsList,
    required List<String> targetChannelIds,
  }) {
    return Isolate.run(
      () => _buildChannelCatalog(
        logosList: logosList,
        channelsList: channelsList,
        targetChannelIds: targetChannelIds,
      ),
    );
  }

  static Future<List<ChannelItemEntity>> _filterChannelsInIsolate({
    required List<ChannelItemEntity> allItems,
    required String selectedCategory,
    required String searchQuery,
  }) {
    return Isolate.run(
      () => _filterChannelItems(
        allItems: allItems,
        selectedCategory: selectedCategory,
        searchQuery: searchQuery,
      ),
    );
  }

  Future<void> loadData({bool forceRefresh = false}) async {
    emit(HomeLoading());
    try {
      final results = await Future.wait([
        fetchLogosUseCase.call(forceRefresh: forceRefresh),
        fetchChannelsUseCase.call(forceRefresh: forceRefresh),
        fetchRadioStationsUseCase.call(forceRefresh: forceRefresh),
        fetchPodcastsUseCase.call(forceRefresh: forceRefresh),
      ]);
      if (isClosed) return;

      final logosResult = results[0] as ApiResult<List<LogosResponseEntity>>;
      final channelsResult = results[1] as ApiResult<List<ChannelsResponseEntity>>;
      final radioResult = results[2] as ApiResult<List<RadioStationEntity>>;
      final podcastsResult = results[3] as ApiResult<List<PodcastEntity>>;

      List<LogosResponseEntity> logosList = [];
      List<ChannelsResponseEntity> channelsList = [];

      if (logosResult is ApiSuccess<List<LogosResponseEntity>>) {
        logosList = logosResult.data ?? [];
      } else if (logosResult is ApiError<List<LogosResponseEntity>>) {
        emit(HomeError(logosResult.message));
        return;
      }

      if (channelsResult is ApiSuccess<List<ChannelsResponseEntity>>) {
        channelsList = channelsResult.data ?? [];
      }

      if (radioResult is ApiSuccess<List<RadioStationEntity>>) {
        _radioStations = radioResult.data ?? [];
      }

      if (podcastsResult is ApiSuccess<List<PodcastEntity>>) {
        _podcasts = podcastsResult.data ?? [];
      }

      final targetChannelIds = List<String>.from(channels);
      final catalog = (logosList.length + channelsList.length) >= 50
          ? await _buildCatalogInIsolate(
              logosList: logosList,
              channelsList: channelsList,
              targetChannelIds: targetChannelIds,
            )
          : _buildChannelCatalog(
              logosList: logosList,
              channelsList: channelsList,
              targetChannelIds: targetChannelIds,
            );
      if (isClosed) return;

      _allItemEntities = catalog.items;
      _categories = catalog.categories;
      _featuredItemEntities = List.from(_allItemEntities);

      await _applyFilters();

      // Pre-warm channel streams cache in background after UI settles
      _prewarmTimer?.cancel();
      _prewarmTimer = Timer(const Duration(milliseconds: 350), () {
        if (!isClosed) {
          ChannelDetailsApi().fetchStreams(forceRefresh: forceRefresh);
        }
      });
    } catch (e) {
      if (!isClosed) {
        emit(HomeError('Failed to load channels: ${e.toString()}'));
      }
    }
  }

  void filterByCategory(String category) {
    _selectedCategory = category;
    _applyFilters();
  }

  void searchChannels(String query) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      _searchQuery = query.trim().toLowerCase();
      _applyFilters();
    });
  }

  Future<void> _applyFilters() async {
    final generation = ++_filterGeneration;
    final allItems = _allItemEntities;
    final selectedCategory = _selectedCategory;
    final searchQuery = _searchQuery;

    final filtered = allItems.length >= 100
        ? await _filterChannelsInIsolate(
            allItems: allItems,
            selectedCategory: selectedCategory,
            searchQuery: searchQuery,
          )
        : _filterChannelItems(
            allItems: allItems,
            selectedCategory: selectedCategory,
            searchQuery: searchQuery,
          );

    if (isClosed || generation != _filterGeneration) return;

    emit(HomeSuccess(
      allItems: _allItemEntities,
      filteredItems: filtered,
      featuredItems: _featuredItemEntities,
      categories: _categories,
      selectedCategory: selectedCategory,
      radioStations: _radioStations,
      podcasts: _podcasts,
    ));
  }

  static String _formatChannelName(String channelId) {
    final parts = channelId.split('.');
    if (parts.isNotEmpty) {
      return parts.first.replaceAll(_nonAlnumSpaceRegex, ' ').trim();
    }
    return channelId;
  }
}
