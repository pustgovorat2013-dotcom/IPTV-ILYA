import 'dart:convert';

class Channel {
  final String name;
  final String url;
  final String logo;
  final String group;
  final String catchupType;
  final String catchupDays;
  final String catchupSource;
  final String userAgent;
  final String tvgId;
  final String epgRegion;
  final String epgUrl;
  bool isFavorite;

  Channel({
    required this.name,
    required this.url,
    this.logo = '',
    this.group = 'Общие',
    this.catchupType = '',
    this.catchupDays = '3',
    this.catchupSource = '',
    this.userAgent = '',
    this.tvgId = '',
    this.epgRegion = '',
    this.epgUrl = '',
    this.isFavorite = false,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'logo': logo,
        'group': group,
        'catchupType': catchupType,
        'catchupDays': catchupDays,
        'catchupSource': catchupSource,
        'userAgent': userAgent,
        'tvgId': tvgId,
        'epgRegion': epgRegion,
        'epgUrl': epgUrl,
        'isFavorite': isFavorite,
      };

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
        name: json['name'] ?? '',
        url: json['url'] ?? '',
        logo: json['logo'] ?? '',
        group: json['group'] ?? 'Общие',
        catchupType: json['catchupType'] ?? '',
        catchupDays: json['catchupDays'] ?? '3',
        catchupSource: json['catchupSource'] ?? '',
        userAgent: json['userAgent'] ?? '',
        tvgId: json['tvgId'] ?? '',
        epgRegion: json['epgRegion'] ?? '',
        epgUrl: json['epgUrl'] ?? '',
        isFavorite: json['isFavorite'] ?? false,
      );
}

class PlaylistSource {
  final String id;
  final String title;
  final String sourcePath;
  final bool isUrl;

  PlaylistSource({
    required this.id,
    required this.title,
    required this.sourcePath,
    required this.isUrl,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'sourcePath': sourcePath,
        'isUrl': isUrl,
      };

  factory PlaylistSource.fromJson(Map<String, dynamic> json) => PlaylistSource(
        id: json['id'],
        title: json['title'],
        sourcePath: json['sourcePath'],
        isUrl: json['isUrl'],
      );
}

class ParsedPlaylistResult {
  final List<Channel> channels;
  final String? xmltvUrl;

  ParsedPlaylistResult({required this.channels, this.xmltvUrl});
}

class M3uParser {
  static ParsedPlaylistResult parseWithMeta(String content) {
    final List<Channel> channels = [];
    final lines = const LineSplitter().convert(content);

    String? xmltvUrl;
    String currentName = '';
    String currentLogo = '';
    String currentGroup = 'Общие';
    String catchupType = '';
    String catchupDays = '3';
    String catchupSource = '';
    String userAgent = '';
    String tvgId = '';
    String epgRegion = '';
    String epgUrl = '';

    for (var rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTM3U')) {
        final epgMatch =
            RegExp(r'(?:url-tvg|x-tvg-url)="([^"]*)"').firstMatch(line);
        if (epgMatch != null && (epgMatch.group(1)?.isNotEmpty ?? false)) {
          xmltvUrl = epgMatch.group(1);
        }
      } else if (line.startsWith('#EXTINF:')) {
        currentLogo =
            RegExp(r'tvg-logo="([^"]*)"').firstMatch(line)?.group(1) ?? '';
        tvgId = RegExp(r'tvg-id="([^"]*)"').firstMatch(line)?.group(1) ?? '';
        final grp =
            RegExp(r'group-title="([^"]*)"').firstMatch(line)?.group(1) ?? '';
        currentGroup = grp.isNotEmpty ? grp : 'Общие';
        catchupType =
            RegExp(r'catchup="([^"]*)"').firstMatch(line)?.group(1) ?? '';
        catchupDays = RegExp(r'(?:catchup-days|tvg-rec)="([^"]*)"')
                .firstMatch(line)
                ?.group(1) ??
            '3';
        catchupSource =
            RegExp(r'catchup-source="([^"]*)"').firstMatch(line)?.group(1) ??
                '';
        epgRegion = RegExp(r'(?:tvg-region|epg-region)="([^"]*)"')
                .firstMatch(line)
                ?.group(1) ??
            '';
        epgUrl = RegExp(r'(?:tvg-url-epg|epg-url)="([^"]*)"')
                .firstMatch(line)
                ?.group(1) ??
            '';

        final commaIndex = line.lastIndexOf(',');
        currentName = (commaIndex != -1 && commaIndex < line.length - 1)
            ? line.substring(commaIndex + 1).trim()
            : 'Без названия';
      } else if (line.startsWith('#EXTVLCOPT:http-user-agent=')) {
        userAgent =
            line.substring('#EXTVLCOPT:http-user-agent='.length).trim();
      } else if (!line.startsWith('#')) {
        if (currentName.isNotEmpty) {
          channels.add(
            Channel(
              name: currentName,
              url: line,
              logo: currentLogo,
              group: currentGroup,
              catchupType: catchupType,
              catchupDays: catchupDays,
              catchupSource: catchupSource,
              userAgent: userAgent,
              tvgId: tvgId,
              epgRegion: epgRegion,
              epgUrl: epgUrl,
            ),
          );
          currentName = '';
          currentLogo = '';
          currentGroup = 'Общие';
          catchupType = '';
          catchupDays = '3';
          catchupSource = '';
          userAgent = '';
          tvgId = '';
          epgRegion = '';
          epgUrl = '';
        }
      }
    }
    return ParsedPlaylistResult(channels: channels, xmltvUrl: xmltvUrl);
  }
}
