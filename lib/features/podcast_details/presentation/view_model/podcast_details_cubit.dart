import 'dart:async';
import 'dart:isolate';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/features/home/domain/entities/podcast_entity.dart';
import 'package:glitch_tv/features/podcast_details/domain/entities/podcast_episode_entity.dart';
import 'package:glitch_tv/features/podcast_details/domain/use_case/fetch_podcast_episodes_use_case.dart';
import 'package:glitch_tv/features/podcast_details/presentation/view_model/podcast_details_state.dart';

class PodcastDetailsCubit extends Cubit<PodcastDetailsState> {
  final FetchPodcastEpisodesUseCase fetchPodcastEpisodesUseCase;
  final PodcastEntity podcast;

  List<PodcastEpisodeEntity> _allEpisodes = [];
  String _searchQuery = '';
  bool _isNewestFirst = true;
  Timer? _searchDebounce;
  int _filterGeneration = 0;

  PodcastDetailsCubit({
    required this.fetchPodcastEpisodesUseCase,
    required this.podcast,
  }) : super(PodcastDetailsInitial());

  @override
  Future<void> close() {
    _searchDebounce?.cancel();
    return super.close();
  }

  static List<PodcastEpisodeEntity> _filterEpisodes({
    required List<PodcastEpisodeEntity> episodes,
    required String query,
    required bool isNewestFirst,
  }) {
    List<PodcastEpisodeEntity> filtered = episodes;

    if (query.isNotEmpty) {
      filtered = filtered.where((ep) {
        final title = ep.title.toLowerCase();
        final desc = ep.description.toLowerCase();
        return title.contains(query) || desc.contains(query);
      }).toList();
    } else {
      filtered = List.from(episodes);
    }

    if (!isNewestFirst) {
      filtered = filtered.reversed.toList();
    }

    return filtered;
  }

  Future<void> loadEpisodes({bool forceRefresh = false}) async {
    emit(PodcastDetailsLoading());

    final result = await fetchPodcastEpisodesUseCase.call(
      feedUrl: podcast.feedUrl,
      fallbackArtwork: podcast.artworkUrl,
      forceRefresh: forceRefresh,
    );
    if (isClosed) return;

    switch (result) {
      case ApiSuccess<List<PodcastEpisodeEntity>>():
        _allEpisodes = result.data ?? [];
        await _applyFiltersAndEmit();
        break;
      case ApiError<List<PodcastEpisodeEntity>>():
        emit(PodcastDetailsError(result.message));
        break;
    }
  }

  void searchEpisodes(String query) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      _searchQuery = query.trim().toLowerCase();
      _applyFiltersAndEmit();
    });
  }

  void toggleSortOrder() {
    _isNewestFirst = !_isNewestFirst;
    _applyFiltersAndEmit();
  }

  static Future<List<PodcastEpisodeEntity>> _filterEpisodesInIsolate({
    required List<PodcastEpisodeEntity> episodes,
    required String query,
    required bool isNewestFirst,
  }) {
    return Isolate.run(
      () => _filterEpisodes(
        episodes: episodes,
        query: query,
        isNewestFirst: isNewestFirst,
      ),
    );
  }

  Future<void> _applyFiltersAndEmit() async {
    final generation = ++_filterGeneration;
    final episodes = _allEpisodes;
    final query = _searchQuery;
    final isNewestFirst = _isNewestFirst;

    final filtered = episodes.length >= 80
        ? await _filterEpisodesInIsolate(
            episodes: episodes,
            query: query,
            isNewestFirst: isNewestFirst,
          )
        : _filterEpisodes(
            episodes: episodes,
            query: query,
            isNewestFirst: isNewestFirst,
          );

    if (isClosed || generation != _filterGeneration) return;

    emit(PodcastDetailsSuccess(
      podcast: podcast,
      allEpisodes: _allEpisodes,
      filteredEpisodes: filtered,
      searchQuery: query,
      isNewestFirst: isNewestFirst,
    ));
  }
}
