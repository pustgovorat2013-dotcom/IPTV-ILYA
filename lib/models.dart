import 'dart:convert';

class Channel {
  final String name;
  final String url;
  final String logo;
  final String group;
  final String catchupDays;
  bool isFavorite;

  Channel({
    required this.name,
    required this.url,
    this.logo = '',
    this.group = 'Общие',
    this.catchupDays = '0',
    this.isFavorite = false,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'logo': logo,
        'group': group,
        'catchupDays': catchupDays,
        'isFavorite': isFavorite,
      };

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
        name: json['name'] ?? '',
        url: json['url'] ?? '',
        logo: json['logo'] ?? '',
        group: json['group'] ?? 'Общие',
        catchupDays: json['catchupDays'] ?? '0',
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

class M3uParser {
  static List<Channel> parse(String content) {
    final List<Channel> channels = [];
    final lines = const LineSplitter().convert(content);

    String currentName = '';
    String currentLogo = '';
    String currentGroup = 'Общие';
    String catchupDays = '0';

    for (var rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF:')) {
        final logoMatch = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line);
        currentLogo = logoMatch?.group(1) ?? '';

        final groupMatch = RegExp(r'group-title="([^"]*)"').firstMatch(line);
        currentGroup = (groupMatch?.group(1)?.isNotEmpty ?? false)
            ? groupMatch!.group(1)!
            : 'Общие';

        final catchupMatch = RegExp(r'catchup-days="([^"]*)"').firstMatch(line);
        catchupDays = catchupMatch?.group(1) ?? '0';

        final commaIndex = line.lastIndexOf(',');
        if (commaIndex != -1 && commaIndex < line.length - 1) {
          currentName = line.substring(commaIndex + 1).trim();
        } else {
          currentName = 'Без названия';
        }
      } else if (!line.startsWith('#')) {
        if (currentName.isNotEmpty) {
          channels.add(Channel(
            name: currentName,
            url: line,
            logo: currentLogo,
            group: currentGroup,
            catchupDays: catchupDays,
          ));
          currentName = '';
          currentLogo = '';
          currentGroup = 'Общие';
          catchupDays = '0';
        }
      }
    }
    return channels;
  }
}
