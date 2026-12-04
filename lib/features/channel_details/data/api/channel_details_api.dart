import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:glitch_tv/core/services/api_cache_service.dart';
import 'package:glitch_tv/core/services/app_http_client.dart';
import 'package:glitch_tv/core/utils/api_result.dart';
import 'package:glitch_tv/core/utils/app_api.dart';
import 'package:glitch_tv/features/channel_details/data/models/channel_stream_dto.dart';
import 'package:glitch_tv/features/channel_details/data/models/epg_programme_dto.dart';
import 'package:glitch_tv/features/channel_details/domain/entities/epg_channel_aliases.dart';
import 'package:glitch_tv/features/home/data/models/channels_model.dart';
import 'package:xml/xml.dart';

class ChannelDetailsApi {
  static List<EpgProgrammeDto>? _cachedEpg;
  static List<ChannelStreamDto>? _cachedStreams;

  static const String _epgCacheKey = 'channel_epg_cache_v2';
  static const String _streamsCacheKey = 'channel_streams_cache';

  static const Duration _epgTtl = Duration(hours: 24);
  static const Duration _streamsTtl = Duration(hours: 48);
  static const int _domParseThresholdBytes = 256 * 1024;

  static final RegExp _channelAttrRegex = RegExp(
    r'''\bchannel\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  static final RegExp _startAttrRegex = RegExp(
    r'''\bstart\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  static final RegExp _stopAttrRegex = RegExp(
    r'''\bstop\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  static final RegExp _titleRegex = RegExp(
    r'<title(?:\s[^>]*)?>(.*?)</title>',
    dotAll: true,
  );
  static final RegExp _subTitleRegex = RegExp(
    r'<sub-title(?:\s[^>]*)?>(.*?)</sub-title>',
    dotAll: true,
  );
  static final RegExp _descRegex = RegExp(
    r'<desc(?:\s[^>]*)?>(.*?)</desc>',
    dotAll: true,
  );
  static final RegExp _decimalEntityRegex = RegExp(r'&#(\d+);');
  static final RegExp _hexEntityRegex = RegExp(r'&#x([0-9a-fA-F]+);');

  static void clearCache() {
    _cachedEpg = null;
    _cachedStreams = null;
  }

  static Set<String> _buildEpgAllowedSet() {
    return {
      ...channels.map((e) => e.toLowerCase()),
      ...EpgChannelAliases.feedChannelToAppChannel.keys,
    };
  }

  static List<({Uri url, Set<String> allowedChannels})> _buildFeedSpecs() {
    final saudiPrimaryChannels = EpgChannelAliases.feedChannelToAppChannel.keys
        .where((k) => k.endsWith('.sa') && k != 'en:.aflam.sa')
        .toSet();
    // Allow direct canonical .sa IDs on saudiarabia1 too, excluding Aflam.sa which comes from SA2.
    for (final ch in channels) {
      final lower = ch.toLowerCase();
      if (lower.endsWith('.sa') && lower != 'aflam.sa') {
        saudiPrimaryChannels.add(lower);
      }
    }

    return [
      (
        url: Uri.https(AppApi.epgBaseUrl, AppApi.epgGuideEndpoint),
        allowedChannels: saudiPrimaryChannels,
      ),
      (
        url: Uri.parse(AppApi.epgAflamFeedUrl),
        allowedChannels: {'en:.aflam.sa', 'aflam.sa'},
      ),
      (
        url: Uri.parse(AppApi.epgRedBullFeedUrl),
        allowedChannels: {'red bull tv.at', 'redbulltv.at'},
      ),
      (
        url: Uri.parse(AppApi.epgRallyTvFeedUrl),
        allowedChannels: {'rally.tv.de', 'rallytv.us'},
      ),
      (
        url: Uri.parse(AppApi.epgPlexFeedUrl),
        allowedChannels: {'plex.tv.monster.jam.plex', 'monsterjam.us'},
      ),
    ];
  }

  Future<ApiResult<List<EpgProgrammeDto>>> fetchEpgGuide({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedEpg != null && _cachedEpg!.isNotEmpty) {
      return ApiSuccess(_cachedEpg!);
    }

    final allowedSet = _buildEpgAllowedSet();

    if (!forceRefresh) {
      final cached = await ApiCacheService.instance.get(_epgCacheKey, maxAge: _epgTtl);
      if (cached != null && cached.isNotEmpty) {
        try {
          final dtos = await Isolate.run(() {
            if (cached.trim().startsWith('[')) {
              final jsonList = jsonDecode(cached) as List<dynamic>;
              return jsonList
                  .whereType<Map<String, dynamic>>()
                  .map((e) => EpgProgrammeDto.fromJson(e))
                  .toList();
            } else {
              return parseXmlContent(cached, allowedChannels: allowedSet);
            }
          });
          if (dtos.isNotEmpty) {
            _cachedEpg = dtos;
            return ApiSuccess(dtos);
          }
        } catch (_) {}
      }
    }

    final feedSpecs = _buildFeedSpecs();
    try {
      final fetched = await Future.wait(
        feedSpecs.map((spec) => _fetchFeedBytes(spec.url)),
      );

      final hasAnyPayload = fetched.any((bytes) => bytes != null && bytes.isNotEmpty);
      if (!hasAnyPayload) {
        return await _fallbackEpg(allowedSet, 'Failed to fetch EPG guides');
      }

      final payloads = <({Uint8List bytes, Set<String> allowedChannels})>[];
      for (int i = 0; i < feedSpecs.length; i++) {
        final bytes = fetched[i];
        if (bytes != null && bytes.isNotEmpty) {
          payloads.add((
            bytes: bytes,
            allowedChannels: feedSpecs[i].allowedChannels,
          ));
        }
      }

      final result = await Isolate.run(() => _parsePayloadsInIsolate(payloads));

      if (result.rateLimited && result.dtos.isEmpty) {
        return await _fallbackEpg(allowedSet, 'EPG rate limit reached');
      }

      if (result.dtos.isNotEmpty) {
        _cachedEpg = result.dtos;
        await ApiCacheService.instance.put(_epgCacheKey, result.compactCache);
      }

      return ApiSuccess(result.dtos);
    } catch (e) {
      return await _fallbackEpg(allowedSet, 'EPG network error: ${e.toString()}');
    }
  }

  static Future<Uint8List?> _fetchFeedBytes(Uri url) async {
    try {
      final response = await AppHttpClient.client
          .get(url, headers: AppHttpClient.defaultHeaders)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  static ({List<EpgProgrammeDto> dtos, String compactCache, bool rateLimited})
      _parsePayloadsInIsolate(
    List<({Uint8List bytes, Set<String> allowedChannels})> payloads,
  ) {
    final List<EpgProgrammeDto> combined = [];
    bool anyRateLimited = false;

    for (final payload in payloads) {
      try {
        final xmlText = decodeFeedBytes(payload.bytes);
        if (xmlText.contains('reached the download limit') ||
            xmlText.contains('download limit for this file')) {
          anyRateLimited = true;
          continue;
        }
        final dtos = parseXmlContent(
          xmlText,
          allowedChannels: payload.allowedChannels,
        );
        combined.addAll(dtos);
      } catch (_) {}
    }

    final pruned = _pruneToRecentWindow(combined);
    final compactCache = jsonEncode(pruned.map((e) => e.toJson()).toList());
    return (
      dtos: pruned,
      compactCache: compactCache,
      rateLimited: anyRateLimited && combined.isEmpty,
    );
  }

  /// Decodes raw XML or `.xml.gz` bytes to a UTF-8 string.
  static String decodeFeedBytes(List<int> bytes) {
    final bool isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    final List<int> decoded = isGzip ? gzip.decode(bytes) : bytes;
    return utf8.decode(decoded, allowMalformed: true);
  }

  static List<EpgProgrammeDto> _pruneToRecentWindow(List<EpgProgrammeDto> dtos) {
    if (dtos.isEmpty) return dtos;
    final now = DateTime.now();
    final minKeep = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 1));
    final maxKeep = DateTime(now.year, now.month, now.day)
        .add(const Duration(days: 4));

    return dtos.where((dto) {
      final startDt = EpgProgrammeDto.parseEpgDate(dto.start);
      final stopDt = EpgProgrammeDto.parseEpgDate(dto.stop);
      final endRef = stopDt ?? startDt;
      final startRef = startDt ?? stopDt;
      if (endRef == null || startRef == null) return false;
      return endRef.isAfter(minKeep) && startRef.isBefore(maxKeep);
    }).toList();
  }

  Future<ApiResult<List<EpgProgrammeDto>>> _fallbackEpg(Set<String> allowedSet, String errorMsg) async {
    if (_cachedEpg != null && _cachedEpg!.isNotEmpty) {
      return ApiSuccess(_cachedEpg!);
    }
    final fallback = await ApiCacheService.instance.getFallback(_epgCacheKey);
    if (fallback != null && fallback.isNotEmpty) {
      try {
        final dtos = await Isolate.run(() {
          if (fallback.trim().startsWith('[')) {
            final jsonList = jsonDecode(fallback) as List<dynamic>;
            return jsonList
                .whereType<Map<String, dynamic>>()
                .map((e) => EpgProgrammeDto.fromJson(e))
                .toList();
          } else {
            return parseXmlContent(fallback, allowedChannels: allowedSet);
          }
        });
        if (dtos.isNotEmpty) {
          _cachedEpg = dtos;
          return ApiSuccess(dtos);
        }
      } catch (_) {}
    }
    return ApiError(errorMsg);
  }

  Future<ApiResult<List<ChannelStreamDto>>> fetchStreams({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedStreams != null && _cachedStreams!.isNotEmpty) {
      return ApiSuccess(_cachedStreams!);
    }

    final allowedSet = channels.toSet();

    if (!forceRefresh) {
      final cachedJson = await ApiCacheService.instance.get(_streamsCacheKey, maxAge: _streamsTtl);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        try {
          final dtos = await Isolate.run(() {
            final jsonList = jsonDecode(cachedJson) as List<dynamic>;
            return ChannelStreamDto.fromJsonList(jsonList, allowedChannelIds: allowedSet);
          });
          if (dtos.isNotEmpty) {
            _cachedStreams = dtos;
            return ApiSuccess(dtos);
          }
        } catch (_) {}
      }
    }

    final url = Uri.https(AppApi.iptvBaseUrl, AppApi.streamsEndpoint);
    try {
      final response = await AppHttpClient.client
          .get(url, headers: AppHttpClient.defaultHeaders)
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        return await _fallbackStreams(allowedSet, 'Failed to fetch streams (${response.statusCode})');
      }

      final bytes = response.bodyBytes;
      final result = await Isolate.run(() {
        final text = utf8.decode(bytes, allowMalformed: true);
        final jsonList = jsonDecode(text) as List<dynamic>;
        final Set<String> normalizedAllowed = allowedSet
            .map((id) => id.toLowerCase().trim())
            .toSet();
        final Set<String> allowedPrefixes = normalizedAllowed
            .map((id) => id.split('.').first)
            .toSet();

        final List<dynamic> filteredRaw = [];
        final List<ChannelStreamDto> dtos = [];

        for (final item in jsonList) {
          if (item is! Map<String, dynamic>) continue;
          final url = item['url'] as String?;
          if (url == null || url.trim().isEmpty) continue;

          final channelId = (item['channel'] as String?)?.toLowerCase().trim();
          if (channelId == null) continue;

          final prefix = channelId.split('.').first;
          final isAllowed = normalizedAllowed.contains(channelId) ||
              allowedPrefixes.contains(prefix);

          if (isAllowed) {
            filteredRaw.add(item);
            dtos.add(ChannelStreamDto.fromJson(item));
          }
        }

        final compactCache = jsonEncode(filteredRaw);
        return (dtos: dtos, compactCache: compactCache);
      });

      if (result.dtos.isNotEmpty) {
        _cachedStreams = result.dtos;
        await ApiCacheService.instance.put(_streamsCacheKey, result.compactCache);
      }

      return ApiSuccess(result.dtos);
    } catch (e) {
      return await _fallbackStreams(allowedSet, 'Streams network error: ${e.toString()}');
    }
  }

  Future<ApiResult<List<ChannelStreamDto>>> _fallbackStreams(Set<String> allowedSet, String errorMsg) async {
    if (_cachedStreams != null && _cachedStreams!.isNotEmpty) {
      return ApiSuccess(_cachedStreams!);
    }
    final fallback = await ApiCacheService.instance.getFallback(_streamsCacheKey);
    if (fallback != null && fallback.isNotEmpty) {
      try {
        final dtos = await Isolate.run(() {
          final jsonList = jsonDecode(fallback) as List<dynamic>;
          return ChannelStreamDto.fromJsonList(jsonList, allowedChannelIds: allowedSet);
        });
        if (dtos.isNotEmpty) {
          _cachedStreams = dtos;
          return ApiSuccess(dtos);
        }
      } catch (_) {}
    }
    return ApiError(errorMsg);
  }

  static List<EpgProgrammeDto> parseXmlContent(
    String rawXml, {
    Set<String>? allowedChannels,
  }) {
    if (rawXml.length > _domParseThresholdBytes) {
      return _scanXmlProgrammes(rawXml, allowedChannels: allowedChannels);
    }
    final cleanXml = _sanitizeXml(rawXml);
    try {
      final document = XmlDocument.parse(cleanXml);
      final programmeElements = document.findAllElements('programme');
      final List<EpgProgrammeDto> list = [];
      for (final element in programmeElements) {
        final channel = element.getAttribute('channel')?.trim() ?? '';
        if (allowedChannels != null && !allowedChannels.contains(channel.toLowerCase())) {
          continue;
        }
        list.add(EpgProgrammeDto.fromXmlElement(element));
      }
      return list;
    } catch (_) {
      return _scanXmlProgrammes(rawXml, allowedChannels: allowedChannels);
    }
  }

  static String _sanitizeXml(String input) {
    var xml = input;
    if (xml.startsWith('\uFEFF')) {
      xml = xml.substring(1);
    }
    xml = xml.trim();

    final xmlIdx = xml.indexOf('<?xml');
    final tvIdx = xml.indexOf('<tv');
    if (xmlIdx != -1) {
      xml = xml.substring(xmlIdx);
    } else if (tvIdx != -1) {
      xml = xml.substring(tvIdx);
    }

    xml = xml.replaceAll(
      RegExp(r'&(?!(amp|lt|gt|quot|apos|#\d+|#x[0-9a-fA-F]+);)'),
      '&amp;',
    );

    return xml;
  }

  /// Single-pass O(N) `<programme>` scanner that avoids DOM overhead on large feeds
  /// and acts as a resilient fallback for malformed XML.
  static List<EpgProgrammeDto> _scanXmlProgrammes(
    String xml, {
    Set<String>? allowedChannels,
  }) {
    final List<EpgProgrammeDto> list = [];
    const openTag = '<programme';
    const closeTag = '</programme>';
    int pos = 0;

    while (pos < xml.length) {
      final idx = xml.indexOf(openTag, pos);
      if (idx == -1) break;

      final afterOpen = idx + openTag.length;
      if (afterOpen >= xml.length) break;

      final nextCode = xml.codeUnitAt(afterOpen);
      if (nextCode != 0x20 &&
          nextCode != 0x09 &&
          nextCode != 0x0A &&
          nextCode != 0x0D) {
        pos = afterOpen;
        continue;
      }

      final gtIdx = xml.indexOf('>', afterOpen);
      if (gtIdx == -1) break;

      if (gtIdx > afterOpen && xml.codeUnitAt(gtIdx - 1) == 0x2F) {
        pos = gtIdx + 1;
        continue;
      }

      final endIdx = xml.indexOf(closeTag, gtIdx + 1);
      if (endIdx == -1) break;

      pos = endIdx + closeTag.length;

      final attrText = xml.substring(afterOpen, gtIdx);
      final channelMatch = _channelAttrRegex.firstMatch(attrText);
      final channel = _cleanText(
        channelMatch?.group(1) ?? channelMatch?.group(2) ?? '',
      );
      if (channel.isEmpty) continue;

      if (allowedChannels != null &&
          !allowedChannels.contains(channel.toLowerCase())) {
        continue;
      }

      final body = xml.substring(gtIdx + 1, endIdx);
      final startMatch = _startAttrRegex.firstMatch(attrText);
      final stopMatch = _stopAttrRegex.firstMatch(attrText);
      final titleMatch = _titleRegex.firstMatch(body);
      final subTitleMatch = _subTitleRegex.firstMatch(body);
      final descMatch = _descRegex.firstMatch(body);

      final start = startMatch?.group(1) ?? startMatch?.group(2) ?? '';
      final stop = stopMatch?.group(1) ?? stopMatch?.group(2) ?? '';
      final title = _cleanText(titleMatch?.group(1) ?? '');
      final subTitle = _cleanText(subTitleMatch?.group(1) ?? '');
      final desc = _cleanText(descMatch?.group(1) ?? '');

      list.add(EpgProgrammeDto(
        channel: channel,
        start: start,
        stop: stop,
        title: title,
        subTitle: subTitle,
        desc: desc,
      ));
    }

    return list;
  }

  static String _cleanText(String s) {
    var out = s;
    if (out.contains('<![CDATA[')) {
      out = out.replaceAll('<![CDATA[', '').replaceAll(']]>', '');
    }
    if (out.contains('&')) {
      out = out
          .replaceAllMapped(_decimalEntityRegex, (m) {
            final code = int.tryParse(m.group(1) ?? '');
            return (code != null && code > 0 && code <= 0x10FFFF)
                ? String.fromCharCode(code)
                : m.group(0)!;
          })
          .replaceAllMapped(_hexEntityRegex, (m) {
            final code = int.tryParse(m.group(1) ?? '', radix: 16);
            return (code != null && code > 0 && code <= 0x10FFFF)
                ? String.fromCharCode(code)
                : m.group(0)!;
          })
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&quot;', '"')
          .replaceAll('&apos;', "'")
          .replaceAll('&amp;', '&');
    }
    return out.trim();
  }
}
