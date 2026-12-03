import 'package:glitch_tv/features/podcast_details/domain/entities/podcast_episode_entity.dart';
import 'package:xml/xml.dart';

class PodcastEpisodeDto {
  final String id;
  final String title;
  final String description;
  final String audioUrl;
  final String duration;
  final String pubDate;
  final String artworkUrl;
  final String episodeNumber;

  PodcastEpisodeDto({
    required this.id,
    required this.title,
    required this.description,
    required this.audioUrl,
    required this.duration,
    required this.pubDate,
    required this.artworkUrl,
    required this.episodeNumber,
  });

  factory PodcastEpisodeDto.fromXmlElement(
    XmlElement itemElement, {
    String fallbackArtwork = '',
  }) {
    // 1. Title
    final titleEl = itemElement.findElements('title');
    final title = titleEl.isNotEmpty
        ? _cleanText(titleEl.first.innerText)
        : 'Untitled Episode';

    // 2. Audio URL from Enclosure
    final enclosureElements = itemElement.findElements('enclosure');
    String audioUrl = '';
    if (enclosureElements.isNotEmpty) {
      audioUrl = enclosureElements.first.getAttribute('url') ?? '';
    }

    // Fallback: search for media:content if enclosure is not present
    if (audioUrl.isEmpty) {
      final mediaContents = itemElement.findElements('media:content');
      if (mediaContents.isNotEmpty) {
        audioUrl = mediaContents.first.getAttribute('url') ?? '';
      }
    }

    // 3. ID / Guid
    final guidEl = itemElement.findElements('guid');
    final id = guidEl.isNotEmpty
        ? _cleanText(guidEl.first.innerText)
        : (audioUrl.isNotEmpty ? audioUrl : title);

    // 4. Description / Summary
    final descEl = itemElement.findElements('description');
    final itunesSummaryEl = itemElement.findElements('itunes:summary');
    final contentEl = itemElement.findElements('content:encoded');

    String rawDesc = '';
    if (itunesSummaryEl.isNotEmpty && itunesSummaryEl.first.innerText.trim().isNotEmpty) {
      rawDesc = itunesSummaryEl.first.innerText;
    } else if (descEl.isNotEmpty && descEl.first.innerText.trim().isNotEmpty) {
      rawDesc = descEl.first.innerText;
    } else if (contentEl.isNotEmpty && contentEl.first.innerText.trim().isNotEmpty) {
      rawDesc = contentEl.first.innerText;
    }
    final description = _cleanHtmlAndText(rawDesc);

    // 5. Duration
    final durationEl = itemElement.findElements('itunes:duration');
    String rawDuration = '';
    if (durationEl.isNotEmpty) {
      rawDuration = _cleanText(durationEl.first.innerText);
    }
    final duration = _formatDuration(rawDuration);

    // 6. PubDate
    final pubDateEl = itemElement.findElements('pubDate');
    String rawPubDate = '';
    if (pubDateEl.isNotEmpty) {
      rawPubDate = _cleanText(pubDateEl.first.innerText);
    }
    final pubDate = _formatPubDate(rawPubDate);

    // 7. Artwork Image
    final itunesImageEl = itemElement.findElements('itunes:image');
    String artworkUrl = fallbackArtwork;
    if (itunesImageEl.isNotEmpty) {
      final href = itunesImageEl.first.getAttribute('href');
      if (href != null && href.isNotEmpty) {
        artworkUrl = href;
      }
    }

    // 8. Episode number
    final epNumEl = itemElement.findElements('itunes:episode');
    String episodeNumber = '';
    if (epNumEl.isNotEmpty) {
      episodeNumber = _cleanText(epNumEl.first.innerText);
    }

    return PodcastEpisodeDto(
      id: id,
      title: title,
      description: description,
      audioUrl: audioUrl,
      duration: duration,
      pubDate: pubDate,
      artworkUrl: artworkUrl,
      episodeNumber: episodeNumber,
    );
  }

  factory PodcastEpisodeDto.fromJson(Map<String, dynamic> json) {
    return PodcastEpisodeDto(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      audioUrl: (json['audioUrl'] as String?) ?? '',
      duration: (json['duration'] as String?) ?? '',
      pubDate: (json['pubDate'] as String?) ?? '',
      artworkUrl: (json['artworkUrl'] as String?) ?? '',
      episodeNumber: (json['episodeNumber'] as String?) ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'audioUrl': audioUrl,
    'duration': duration,
    'pubDate': pubDate,
    'artworkUrl': artworkUrl,
    'episodeNumber': episodeNumber,
  };

  static List<PodcastEpisodeDto> fromXmlDocument(
    XmlDocument document, {
    String fallbackArtwork = '',
  }) {
    final items = document.findAllElements('item');
    final List<PodcastEpisodeDto> list = [];

    for (final item in items) {
      final dto = PodcastEpisodeDto.fromXmlElement(
        item,
        fallbackArtwork: fallbackArtwork,
      );
      if (dto.audioUrl.isNotEmpty) {
        list.add(dto);
      }
    }
    return list;
  }

  PodcastEpisodeEntity toEntity() {
    return PodcastEpisodeEntity(
      id: id,
      title: title,
      description: description,
      audioUrl: audioUrl,
      duration: duration,
      pubDate: pubDate,
      artworkUrl: artworkUrl,
      episodeNumber: episodeNumber,
    );
  }

  static String _cleanText(String s) {
    return s
        .replaceAll('<![CDATA[', '')
        .replaceAll(']]>', '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .trim();
  }

  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');
  static final RegExp _multiSpaceRegex = RegExp(r'\s+');

  static String _cleanHtmlAndText(String htmlString) {
    if (htmlString.isEmpty) return '';
    var text = _cleanText(htmlString);
    // Strip HTML tags like <p>, <br>, <a>, etc.
    text = text.replaceAll(_htmlTagRegex, ' ');
    // Remove extra whitespaces and newlines
    text = text.replaceAll(_multiSpaceRegex, ' ').trim();
    return text;
  }

  static String _formatDuration(String rawDuration) {
    if (rawDuration.isEmpty) return '';
    // If it's already in format HH:MM:SS or MM:SS
    if (rawDuration.contains(':')) {
      final parts = rawDuration.split(':');
      if (parts.length == 2) {
        return '${parts[0]}m ${parts[1]}s';
      } else if (parts.length == 3) {
        final hours = int.tryParse(parts[0]) ?? 0;
        final minutes = int.tryParse(parts[1]) ?? 0;
        if (hours > 0) {
          return '${hours}h ${minutes}m';
        }
        return '${minutes}m';
      }
      return rawDuration;
    }

    // If it's in seconds
    final totalSeconds = int.tryParse(rawDuration);
    if (totalSeconds != null && totalSeconds > 0) {
      final hours = totalSeconds ~/ 3600;
      final minutes = (totalSeconds % 3600) ~/ 60;
      if (hours > 0) {
        return '${hours}h ${minutes}m';
      }
      return '${minutes}m';
    }

    return rawDuration;
  }

  static String _formatPubDate(String rawDate) {
    if (rawDate.isEmpty) return '';
    try {
      // Common RSS date format: "Tue, 15 Oct 2024 14:30:00 +0000" or similar
      final parts = rawDate.split(' ');
      if (parts.length >= 4) {
        // e.g. "15 Oct 2024"
        return '${parts[1]} ${parts[2]} ${parts[3]}';
      }
    } catch (_) {}
    return rawDate;
  }
}
