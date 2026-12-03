import 'dart:isolate';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_channel_aliases.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_programme_entity.dart';
import 'package:glitch_tv/features/channel_details/domain/use_case/fetch_epg_guide_use_case.dart';
import 'package:glitch_tv/features/home/domain/entities/channel_item_entity.dart';

part 'channel_details_state.dart';

class ChannelDetailsCubit extends Cubit<ChannelDetailsState> {
  final FetchEpgGuideUseCase fetchEpgGuideUseCase;
  final ChannelItemEntity channelItem;

  ChannelDetailsCubit({
    required this.fetchEpgGuideUseCase,
    required this.channelItem,
  }) : super(ChannelDetailsInitial());

  static final RegExp _nonAlnumRegex = RegExp(r'[^a-zA-Z0-9]');

  static ({
    List<EpgProgrammeEntity> todayProgrammes,
    List<EpgProgrammeEntity> tomorrowProgrammes,
    EpgProgrammeEntity? currentLive,
  }) _filterAndSortEpg({
    required List<EpgProgrammeEntity> allProgrammes,
    required String channelIdLower,
    required String channelNameLower,
    required DateTime now,
  }) {
    final cleanId = channelIdLower.replaceAll(_nonAlnumRegex, '');
    final cleanName = channelNameLower.replaceAll(_nonAlnumRegex, '');

    final seenKeys = <String>{};
    final matchedProgrammes = <EpgProgrammeEntity>[];

    for (final p in allProgrammes) {
      final epgChLower = p.channelId.toLowerCase().trim();
      final mappedId =
          EpgChannelAliases.feedChannelToAppChannel[epgChLower]?.toLowerCase();

      bool isMatch = epgChLower == channelIdLower || mappedId == channelIdLower;

      if (!isMatch && (cleanId.isNotEmpty || cleanName.isNotEmpty)) {
        final cleanEpg = epgChLower.replaceAll(_nonAlnumRegex, '');
        if ((cleanId.isNotEmpty && cleanEpg == cleanId) ||
            (cleanName.isNotEmpty && cleanEpg == cleanName)) {
          isMatch = true;
        }
      }

      if (!isMatch) continue;

      final dedupeKey = '${p.startRaw}|${p.stopRaw}|${p.title}';
      if (seenKeys.add(dedupeKey)) {
        matchedProgrammes.add(p);
      }
    }

    final tomorrow = now.add(const Duration(days: 1));

    final todayProgrammes =
        matchedProgrammes.where((p) => p.isOnDate(now)).toList();
    final tomorrowProgrammes =
        matchedProgrammes.where((p) => p.isOnDate(tomorrow)).toList();

    int compareStart(EpgProgrammeEntity a, EpgProgrammeEntity b) {
      if (a.startTime == null) return -1;
      if (b.startTime == null) return 1;
      return a.startTime!.compareTo(b.startTime!);
    }

    todayProgrammes.sort(compareStart);
    tomorrowProgrammes.sort(compareStart);

    EpgProgrammeEntity? currentLive;
    for (final p in todayProgrammes) {
      if (p.startTime != null &&
          p.stopTime != null &&
          !now.isBefore(p.startTime!) &&
          now.isBefore(p.stopTime!)) {
        currentLive = p;
        break;
      }
    }

    return (
      todayProgrammes: todayProgrammes,
      tomorrowProgrammes: tomorrowProgrammes,
      currentLive: currentLive,
    );
  }

  static Future<({
    List<EpgProgrammeEntity> todayProgrammes,
    List<EpgProgrammeEntity> tomorrowProgrammes,
    EpgProgrammeEntity? currentLive,
  })> _filterAndSortEpgInIsolate({
    required List<EpgProgrammeEntity> allProgrammes,
    required String channelIdLower,
    required String channelNameLower,
    required DateTime now,
  }) {
    return Isolate.run(
      () => _filterAndSortEpg(
        allProgrammes: allProgrammes,
        channelIdLower: channelIdLower,
        channelNameLower: channelNameLower,
        now: now,
      ),
    );
  }

  Future<void> loadEpg({bool forceRefresh = false}) async {
    emit(ChannelDetailsLoading());
    try {
      final result = await fetchEpgGuideUseCase.call(forceRefresh: forceRefresh);
      if (isClosed) return;
      switch (result) {
        case ApiSuccess<List<EpgProgrammeEntity>>():
          final allProgrammes = result.data ?? const [];
          final channelIdLower = channelItem.channel.id.toLowerCase();
          final channelNameLower = channelItem.channel.name.toLowerCase();
          final now = DateTime.now();

          final processed = allProgrammes.length >= 50
              ? await _filterAndSortEpgInIsolate(
                  allProgrammes: allProgrammes,
                  channelIdLower: channelIdLower,
                  channelNameLower: channelNameLower,
                  now: now,
                )
              : _filterAndSortEpg(
                  allProgrammes: allProgrammes,
                  channelIdLower: channelIdLower,
                  channelNameLower: channelNameLower,
                  now: now,
                );

          if (isClosed) return;

          final currentSelectedDay = state is ChannelDetailsSuccess
              ? (state as ChannelDetailsSuccess).selectedDayIndex
              : 0;

          emit(ChannelDetailsSuccess(
            todayProgrammes: processed.todayProgrammes,
            tomorrowProgrammes: processed.tomorrowProgrammes,
            currentLiveProgramme: processed.currentLive,
            channelItem: channelItem,
            selectedDayIndex: currentSelectedDay,
          ));
        case ApiError<List<EpgProgrammeEntity>>():
          emit(ChannelDetailsError(result.message));
      }
    } catch (e) {
      if (!isClosed) {
        emit(ChannelDetailsError('Failed to load EPG: ${e.toString()}'));
      }
    }
  }

  void selectDay(int index) {
    if (state is ChannelDetailsSuccess) {
      final currentState = state as ChannelDetailsSuccess;
      emit(currentState.copyWith(selectedDayIndex: index));
    }
  }
}
