import 'dart:convert';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'epg_screen.dart';
import 'models.dart';
import 'player_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const TeleAtlasApp());
}

class TeleAtlasApp extends StatefulWidget {
  const TeleAtlasApp({super.key});

  @override
  State<TeleAtlasApp> createState() => _TeleAtlasAppState();
}

class _TeleAtlasAppState extends State<TeleAtlasApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final isDark = prefs.getBool('isDark') ?? true;
    setState(() => _themeMode = isDark ? ThemeMode.dark : ThemeMode.light);
  }

  Future<void> _toggleTheme(bool isDark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDark', isDark);
    setState(() => _themeMode = isDark ? ThemeMode.dark : ThemeMode.light);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Телеатлас IPTV',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1B5E4B),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1B5E4B),
        brightness: Brightness.dark,
      ),
      home: HomePagerScreen(
        isDark: _themeMode == ThemeMode.dark,
        onThemeChanged: _toggleTheme,
      ),
    );
  }
}

class DownloadTask {
  String title;
  final String channelName;
  final String intervalText;
  String status;
  bool isDownloading;
  String? savedFilePath;

  DownloadTask({
    required this.title,
    required this.channelName,
    required this.intervalText,
    this.status = 'Ожидание...',
    this.isDownloading = true,
    this.savedFilePath,
  });
}

class HomePagerScreen extends StatefulWidget {
  final bool isDark;
  final ValueChanged<bool> onThemeChanged;

  const HomePagerScreen({
    super.key,
    required this.isDark,
    required this.onThemeChanged,
  });

  @override
  State<HomePagerScreen> createState() => _HomePagerScreenState();
}

class _HomePagerScreenState extends State<HomePagerScreen> {
  int _currentIndex = 0;
  final PageController _pageController = PageController();

  List<PlaylistSource> _playlists = [];
  String? _activePlaylistId;
  List<Channel> _channels = [];
  String _searchQuery = '';
  String _xmltvUrl = '';
  String _saveFolder = '/storage/emulated/0/Download';
  final List<DownloadTask> _downloads = [];

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _xmltvUrl = prefs.getString('xmltvUrl') ?? '';
      _saveFolder = prefs.getString('saveFolder') ?? '/storage/emulated/0/Download';
    });
    final rawPlaylists = prefs.getString('playlists');
    if (rawPlaylists != null) {
      final list = (jsonDecode(rawPlaylists) as List)
          .map((e) => PlaylistSource.fromJson(e))
          .toList();
      setState(() => _playlists = list);
    }
    final activeId = prefs.getString('activePlaylistId');
    if (activeId != null && _playlists.any((p) => p.id == activeId)) {
      final target = _playlists.firstWhere((p) => p.id == activeId);
      _activatePlaylist(target);
    }
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'playlists',
      jsonEncode(_playlists.map((e) => e.toJson()).toList()),
    );
    if (_activePlaylistId != null) {
      await prefs.setString('activePlaylistId', _activePlaylistId!);
    }
  }

  Future<void> _activatePlaylist(PlaylistSource source) async {
    try {
      String content = '';
      if (source.isUrl) {
        final res = await http.get(Uri.parse(source.sourcePath));
        content = utf8.decode(res.bodyBytes);
      } else {
        content = await File(source.sourcePath).readAsString();
      }
      final parsed = M3uParser.parseWithMeta(content);
      setState(() {
        _activePlaylistId = source.id;
        _channels = parsed.channels;
        if (parsed.xmltvUrl != null && parsed.xmltvUrl!.isNotEmpty) {
          _xmltvUrl = parsed.xmltvUrl!;
        }
      });
      final prefs = await SharedPreferences.getInstance();
      if (_xmltvUrl.isNotEmpty) {
        await prefs.setString('xmltvUrl', _xmltvUrl);
      }
      await _savePlaylists();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка загрузки плейлиста: $e')),
        );
      }
    }
  }
        Future<List<String>> _buildCandidateArchiveUrls(Channel ch, DateTime start, DateTime end) async {
    final prefs = await SharedPreferences.getInstance();
    final key = ch.name;
    final mode = prefs.getString('arch_mode_$key') ?? 'Из плейлиста';
    final customTpl = prefs.getString('arch_tpl_$key') ?? '';

    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final utcEnd = end.toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = end.difference(start).inSeconds;
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final offset = (nowUtc - utcStart).clamp(60, 7 * 86400);

    String applyVars(String tpl) {
      return tpl
          .replaceAll('\${offset}', '$offset')
          .replaceAll('{offset}', '$offset')
          .replaceAll('\${timestamp}', '$utcStart')
          .replaceAll('{timestamp}', '$utcStart')
          .replaceAll('{utc}', '$utcStart')
          .replaceAll('\${start}', '$utcStart')
          .replaceAll('{utcend}', '$utcEnd')
          .replaceAll('\${end}', '$utcEnd')
          .replaceAll('{duration}', '$duration')
          .replaceAll('\${duration}', '$duration')
          .replaceAll('{lutc}', '$nowUtc');
    }

    final candidates = <String>[];

    if (customTpl.isNotEmpty) {
      final applied = applyVars(customTpl);
      if (applied.startsWith('http')) {
        candidates.add(applied);
      } else if (applied.startsWith('?') || applied.startsWith('&')) {
        final clean = applied.substring(1);
        final sep = ch.url.contains('?') ? '&' : '?';
        candidates.add('${ch.url}$sep$clean');
      } else {
        final base = ch.url.substring(0, ch.url.lastIndexOf('/') + 1);
        candidates.add('$base$applied');
      }
    }

    if (ch.catchupSource.isNotEmpty) {
      final applied = applyVars(ch.catchupSource);
      if (applied.startsWith('http')) {
        candidates.add(applied);
      } else if (applied.startsWith('?') || applied.startsWith('&')) {
        final clean = applied.substring(1);
        final sep = ch.url.contains('?') ? '&' : '?';
        candidates.add('${ch.url}$sep$clean');
      } else {
        final base = ch.url.substring(0, ch.url.lastIndexOf('/') + 1);
        candidates.add('$base$applied');
      }
    }

    final sep = ch.url.contains('?') ? '&' : '?';
    if (mode == 'Flussonic' && ch.url.contains('index.m3u8')) {
      candidates.insert(0, ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'));
    } else if (mode == 'Timeshift (shift)') {
      candidates.insert(0, '${ch.url}${sep}timeshift=$utcStart');
    }

    candidates.add('${ch.url}${sep}offset=-$offset&utcstart=$utcStart');
    if (ch.url.contains('index.m3u8')) {
      candidates.add(ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'));
    }
    candidates.add('${ch.url}${sep}utc=$utcStart&lutc=$nowUtc&duration=$duration');

    return candidates.toSet().toList();
  }

  Future<void> _playArchiveStream(Channel ch, DateTime start, DateTime end, String progTitle) async {
    final urls = await _buildCandidateArchiveUrls(ch, start, end);
    if (!mounted) return;
    final archiveCh = Channel(
      name: '$progTitle • ${ch.name}',
      url: urls.first,
      logo: ch.logo,
      group: ch.group,
      userAgent: ch.userAgent,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (c) => PlayerScreen(
          channel: archiveCh,
          allChannels: _channels,
          onStartArchiveDownload: _startRealArchiveDownload,
          onFavoriteToggled: () => setState(() {}),
        ),
      ),
    );
  }
        Future<List<Uri>> _resolveSegments(String m3u8Url, String ua) async {
    final headers = {
      'User-Agent': ua.isNotEmpty
          ? ua
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/112.0.0.0 Safari/537.36',
    };
    final res = await http.get(Uri.parse(m3u8Url), headers: headers);
    if (res.statusCode != 200) return [];
    final body = utf8.decode(res.bodyBytes, allowMalformed: true);
    final baseUri = Uri.parse(m3u8Url);
    final lines = const LineSplitter().convert(body);

    final segments = <Uri>[];
    String? nestedPlaylist;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final resolved = baseUri.resolve(line);
      if (line.contains('.m3u8')) {
        nestedPlaylist = resolved.toString();
      } else {
        segments.add(resolved);
      }
    }
    if (segments.isEmpty && nestedPlaylist != null) {
      return _resolveSegments(nestedPlaylist, ua);
    }
    return segments;
  }

  Future<void> _startRealArchiveDownload(
    Channel ch,
    DateTime start,
    DateTime end,
    String title,
  ) async {
    final task = DownloadTask(
      title: title,
      channelName: ch.name,
      intervalText:
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')} ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
      status: 'Подготовка загрузки архива...',
    );

    setState(() => _downloads.insert(0, task));

    try {
      final totalSeconds = end.difference(start).inSeconds.clamp(60, 14400);
      final dir = Directory(_saveFolder);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
      final baseName =
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')}_${start.hour.toString().padLeft(2, '0')}-${start.minute.toString().padLeft(2, '0')}_$safeName';
      final tempTsFile = File('${dir.path}/$baseName.temp.ts');
      final finalMp4File = File('${dir.path}/$baseName.mp4');

      final sink = tempTsFile.openWrite();
      final downloadedSegmentNames = <String>{};
      int totalBytes = 0;
      int collectedSeconds = 0;

      DateTime cursor = start;
      while (cursor.isBefore(end) && task.isDownloading) {
        final stepEnd = cursor.add(const Duration(seconds: 60)).isBefore(end)
            ? cursor.add(const Duration(seconds: 60))
            : end;

        final candidates = await _buildCandidateArchiveUrls(ch, cursor, stepEnd);
        List<Uri> stepSegments = [];

        for (final url in candidates) {
          final segs = await _resolveSegments(url, ch.userAgent);
          if (segs.isNotEmpty) {
            stepSegments = segs;
            break;
          }
        }

        if (stepSegments.isEmpty) {
          cursor = cursor.add(const Duration(seconds: 60));
          continue;
        }

        for (final segUri in stepSegments) {
          if (!task.isDownloading) break;
          final segKey = segUri.pathSegments.isNotEmpty ? segUri.pathSegments.last : segUri.toString();
          if (downloadedSegmentNames.contains(segKey)) continue;
          downloadedSegmentNames.add(segKey);

          final segRes = await http.get(segUri);
          if (segRes.statusCode == 200) {
            sink.add(segRes.bodyBytes);
            totalBytes += segRes.bodyBytes.length;
            collectedSeconds += 5;

            if (mounted) {
              setState(() {
                final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
                final pct = ((collectedSeconds / totalSeconds) * 100).clamp(0, 99).toInt();
                task.status = 'Скачано: $mb МБ (~$pct%)';
              });
            }
          }
        }

        cursor = cursor.add(const Duration(seconds: 50));
      }
          

await sink.flush();
      await sink.close();

      if (totalBytes < 10000) {
        if (await tempTsFile.exists()) await tempTsFile.delete();
        if (mounted) {
          setState(() {
            task.isDownloading = false;
            task.status = 'Не удалось скачать архив за выбранное время';
          });
        }
        return;
      }

      if (mounted) {
        setState(() => task.status = 'Упаковка в MP4 для Галереи...');
      }

      final session = await FFmpegKit.execute(
        '-y -i "${tempTsFile.path}" -c copy -bsf:a aac_adtstoasc "${finalMp4File.path}"',
      );
      final rc = await session.getReturnCode();

      if (ReturnCode.isSuccess(rc) && await finalMp4File.exists()) {
        if (await tempTsFile.exists()) await tempTsFile.delete();
      } else {
        if (await tempTsFile.exists()) {
          await tempTsFile.rename(finalMp4File.path);
        }
      }

      try {
        await Process.run('am', [
          'broadcast',
          '-a',
          'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
          '-d',
          'file://${finalMp4File.path}'
        ]);
      } catch (_) {}

      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.savedFilePath = finalMp4File.path;
          final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          task.status = '$mb МБ • Готово ($_saveFolder)';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.status = 'Ошибка: $e';
        });
      }
    }
}
class HomePagerScreen extends StatefulWidget {
  final bool isDark;
  final ValueChanged<bool> onThemeChanged;

  const HomePagerScreen({
    super.key,
    required this.isDark,
    required this.onThemeChanged,
  });

  @override
  State<HomePagerScreen> createState() => _HomePagerScreenState();
}

class _HomePagerScreenState extends State<HomePagerScreen> {
  int _currentIndex = 0;
  final PageController _pageController = PageController();

  List<PlaylistSource> _playlists = [];
  String? _activePlaylistId;
  List<Channel> _channels = [];
  String _searchQuery = '';
  String _xmltvUrl = '';
  String _saveFolder = '/storage/emulated/0/Download';
  final List<DownloadTask> _downloads = [];

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _xmltvUrl = prefs.getString('xmltvUrl') ?? '';
      _saveFolder = prefs.getString('saveFolder') ?? '/storage/emulated/0/Download';
    });
    final rawPlaylists = prefs.getString('playlists');
    if (rawPlaylists != null) {
      final list = (jsonDecode(rawPlaylists) as List)
          .map((e) => PlaylistSource.fromJson(e))
          .toList();
      setState(() => _playlists = list);
    }
    final activeId = prefs.getString('activePlaylistId');
    if (activeId != null && _playlists.any((p) => p.id == activeId)) {
      final target = _playlists.firstWhere((p) => p.id == activeId);
      _activatePlaylist(target);
    }
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'playlists',
      jsonEncode(_playlists.map((e) => e.toJson()).toList()),
    );
    if (_activePlaylistId != null) {
      await prefs.setString('activePlaylistId', _activePlaylistId!);
    }
  }

  Future<void> _activatePlaylist(PlaylistSource source) async {
    try {
      String content = '';
      if (source.isUrl) {
        final res = await http.get(Uri.parse(source.sourcePath));
        content = utf8.decode(res.bodyBytes);
      } else {
        content = await File(source.sourcePath).readAsString();
      }
      final parsed = M3uParser.parseWithMeta(content);
      setState(() {
        _activePlaylistId = source.id;
        _channels = parsed.channels;
        if (parsed.xmltvUrl != null && parsed.xmltvUrl!.isNotEmpty) {
          _xmltvUrl = parsed.xmltvUrl!;
        }
      });
      final prefs = await SharedPreferences.getInstance();
      if (_xmltvUrl.isNotEmpty) {
        await prefs.setString('xmltvUrl', _xmltvUrl);
      }
      await _savePlaylists();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка загрузки плейлиста: $e')),
        );
      }
    }
  }
    Future<List<String>> _buildCandidateArchiveUrls(Channel ch, DateTime start, DateTime end) async {
    final prefs = await SharedPreferences.getInstance();
    final key = ch.name;
    final mode = prefs.getString('arch_mode_$key') ?? 'Из плейлиста';
    final customTpl = prefs.getString('arch_tpl_$key') ?? '';

    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final utcEnd = end.toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = end.difference(start).inSeconds;
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final offset = (nowUtc - utcStart).clamp(60, 7 * 86400);

    String applyVars(String tpl) {
      return tpl
          .replaceAll('\${offset}', '$offset')
          .replaceAll('{offset}', '$offset')
          .replaceAll('\${timestamp}', '$utcStart')
          .replaceAll('{timestamp}', '$utcStart')
          .replaceAll('{utc}', '$utcStart')
          .replaceAll('\${start}', '$utcStart')
          .replaceAll('{utcend}', '$utcEnd')
          .replaceAll('\${end}', '$utcEnd')
          .replaceAll('{duration}', '$duration')
          .replaceAll('\${duration}', '$duration')
          .replaceAll('{lutc}', '$nowUtc');
    }

    final candidates = <String>[];

    if (customTpl.isNotEmpty) {
      final applied = applyVars(customTpl);
      if (applied.startsWith('http')) {
        candidates.add(applied);
      } else if (applied.startsWith('?') || applied.startsWith('&')) {
        final clean = applied.substring(1);
        final sep = ch.url.contains('?') ? '&' : '?';
        candidates.add('${ch.url}$sep$clean');
      } else {
        final base = ch.url.substring(0, ch.url.lastIndexOf('/') + 1);
        candidates.add('$base$applied');
      }
    }

    if (ch.catchupSource.isNotEmpty) {
      final applied = applyVars(ch.catchupSource);
      if (applied.startsWith('http')) {
        candidates.add(applied);
      } else if (applied.startsWith('?') || applied.startsWith('&')) {
        final clean = applied.substring(1);
        final sep = ch.url.contains('?') ? '&' : '?';
        candidates.add('${ch.url}$sep$clean');
      } else {
        final base = ch.url.substring(0, ch.url.lastIndexOf('/') + 1);
        candidates.add('$base$applied');
      }
    }

    final sep = ch.url.contains('?') ? '&' : '?';
    if (mode == 'Flussonic' && ch.url.contains('index.m3u8')) {
      candidates.insert(0, ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'));
    } else if (mode == 'Timeshift (shift)') {
      candidates.insert(0, '${ch.url}${sep}timeshift=$utcStart');
    }

    candidates.add('${ch.url}${sep}offset=-$offset&utcstart=$utcStart');
    if (ch.url.contains('index.m3u8')) {
      candidates.add(ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'));
    }
    candidates.add('${ch.url}${sep}utc=$utcStart&lutc=$nowUtc&duration=$duration');

    return candidates.toSet().toList();
  }

  Future<void> _playArchiveStream(Channel ch, DateTime start, DateTime end, String progTitle) async {
    final urls = await _buildCandidateArchiveUrls(ch, start, end);
    if (!mounted) return;
    final archiveCh = Channel(
      name: '$progTitle • ${ch.name}',
      url: urls.first,
      logo: ch.logo,
      group: ch.group,
      userAgent: ch.userAgent,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          channel: archiveCh,
          allChannels: _channels,
          onStartArchiveDownload: _startRealArchiveDownload,
          onFavoriteToggled: () => setState(() {}),
        ),
      ),
    );
  }
    Future<List<Uri>> _resolveSegments(String m3u8Url, String ua) async {
    final headers = {
      'User-Agent': ua.isNotEmpty
          ? ua
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/112.0.0.0 Safari/537.36',
    };
    final res = await http.get(Uri.parse(m3u8Url), headers: headers);
    if (res.statusCode != 200) return [];
    final body = utf8.decode(res.bodyBytes, allowMalformed: true);
    final baseUri = Uri.parse(m3u8Url);
    final lines = const LineSplitter().convert(body);

    final segments = <Uri>[];
    String? nestedPlaylist;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final resolved = baseUri.resolve(line);
      if (line.contains('.m3u8')) {
        nestedPlaylist = resolved.toString();
      } else {
        segments.add(resolved);
      }
    }
    if (segments.isEmpty && nestedPlaylist != null) {
      return _resolveSegments(nestedPlaylist, ua);
    }
    return segments;
  }

  Future<void> _startRealArchiveDownload(
    Channel ch,
    DateTime start,
    DateTime end,
    String title,
  ) async {
    final task = DownloadTask(
      title: title,
      channelName: ch.name,
      intervalText:
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')} ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
      status: 'Подготовка загрузки архива...',
    );

    setState(() => _downloads.insert(0, task));

    try {
      final totalSeconds = end.difference(start).inSeconds.clamp(60, 14400);
      final dir = Directory(_saveFolder);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
      final baseName =
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')}_${start.hour.toString().padLeft(2, '0')}-${start.minute.toString().padLeft(2, '0')}_$safeName';
      final tempTsFile = File('${dir.path}/$baseName.temp.ts');
      final finalMp4File = File('${dir.path}/$baseName.mp4');

      final sink = tempTsFile.openWrite();
      final downloadedSegmentNames = <String>{};
      int totalBytes = 0;
      int collectedSeconds = 0;

      DateTime cursor = start;
      while (cursor.isBefore(end) && task.isDownloading) {
        final stepEnd = cursor.add(const Duration(seconds: 60)).isBefore(end)
            ? cursor.add(const Duration(seconds: 60))
            : end;

        final candidates = await _buildCandidateArchiveUrls(ch, cursor, stepEnd);
        List<Uri> stepSegments = [];

        for (final url in candidates) {
          final segs = await _resolveSegments(url, ch.userAgent);
          if (segs.isNotEmpty) {
            stepSegments = segs;
            break;
          }
        }

        if (stepSegments.isEmpty) {
          cursor = cursor.add(const Duration(seconds: 60));
          continue;
        }

        for (final segUri in stepSegments) {
          if (!task.isDownloading) break;
          final segKey = segUri.pathSegments.isNotEmpty ? segUri.pathSegments.last : segUri.toString();
          if (downloadedSegmentNames.contains(segKey)) continue;
          downloadedSegmentNames.add(segKey);

          final segRes = await http.get(segUri);
          if (segRes.statusCode == 200) {
            sink.add(segRes.bodyBytes);
            totalBytes += segRes.bodyBytes.length;
            collectedSeconds += 5;

            if (mounted) {
              setState(() {
                final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
                final pct = ((collectedSeconds / totalSeconds) * 100).clamp(0, 99).toInt();
                task.status = 'Скачано: $mb МБ (~$pct%)';
              });
            }
          }
        }

        cursor = cursor.add(const Duration(seconds: 50));
      }
            await sink.flush();
      await sink.close();

      if (totalBytes < 10000) {
        if (await tempTsFile.exists()) await tempTsFile.delete();
        if (mounted) {
          setState(() {
            task.isDownloading = false;
            task.status = 'Не удалось скачать архив за выбранное время';
          });
        }
        return;
      }

      if (mounted) {
        setState(() => task.status = 'Упаковка в MP4 для Галереи...');
      }

      final session = await FFmpegKit.execute(
        '-y -i "${tempTsFile.path}" -c copy -bsf:a aac_adtstoasc "${finalMp4File.path}"',
      );
      final rc = await session.getReturnCode();

      if (ReturnCode.isSuccess(rc) && await finalMp4File.exists()) {
        if (await tempTsFile.exists()) await tempTsFile.delete();
      } else {
        if (await tempTsFile.exists()) {
          await tempTsFile.rename(finalMp4File.path);
        }
      }

      try {
        await Process.run('am', [
          'broadcast',
          '-a',
          'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
          '-d',
          'file://${finalMp4File.path}'
        ]);
      } catch (_) {}

      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.savedFilePath = finalMp4File.path;
          final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          task.status = '$mb МБ • Готово ($_saveFolder)';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.status = 'Ошибка: $e';
        });
      }
    }
  }
    void _showAddPlaylistDialog() {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить плейлист'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Название (например, Мой ТВ)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(labelText: 'Ссылка на .m3u / .m3u8'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final result = await FilePicker.pickFiles();
                if (result != null && result.isNotEmpty && result.single.path != null) {
                  final path = result.single.path!;
                  final item = PlaylistSource(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    title: nameCtrl.text.isEmpty ? result.single.name : nameCtrl.text,
                    sourcePath: path,
                    isUrl: false,
                  );
                  setState(() => _playlists.add(item));
                  await _activatePlaylist(item);
                  if (ctx.mounted) Navigator.pop(ctx);
                }
              },
              icon: const Icon(Icons.folder_open),
              label: const Text('Выбрать файл с телефона'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () async {
              if (urlCtrl.text.trim().isEmpty) return;
              final item = PlaylistSource(
                id: DateTime.now().millisecondsSinceEpoch.toString(),
                title: nameCtrl.text.isEmpty ? 'Плейлист URL' : nameCtrl.text,
                sourcePath: urlCtrl.text.trim(),
                isUrl: true,
              );
              setState(() => _playlists.add(item));
              await _activatePlaylist(item);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    );
  }

  void _showXmltvDialog() {
    final ctrl = TextEditingController(text: _xmltvUrl);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Адрес телепрограммы (XMLTV)'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'http://.../epg.xml.gz',
            labelText: 'Ссылка на XMLTV',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('xmltvUrl', ctrl.text.trim());
              setState(() => _xmltvUrl = ctrl.text.trim());
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }

  void _showFolderDialog() {
    final presets = [
      '/storage/emulated/0/Download',
      '/storage/emulated/0/DCIM/Camera',
      '/storage/emulated/0/Movies',
      '/storage/emulated/0/Download/TeleAtlas',
    ];
    final ctrl = TextEditingController(text: _saveFolder);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Папка сохранения (Галерея)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(labelText: 'Путь к папке'),
            ),
            const SizedBox(height: 10),
            ...presets.map((p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder, size: 20),
                  title: Text(p, style: const TextStyle(fontSize: 12)),
                  onTap: () => ctrl.text = p,
                )),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена')),
          FilledButton(
            onPressed: () async {
              final val = ctrl.text.trim();
              if (val.isNotEmpty) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('saveFolder', val);
                setState(() => _saveFolder = val);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }
    void _showDownloadActions(DownloadTask item) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow),
              title: const Text('Открыть в плеере'),
              onTap: () {
                Navigator.pop(ctx);
                if (item.savedFilePath != null) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (c) => PlayerScreen(
                        channel: Channel(name: item.title, url: item.savedFilePath!),
                        allChannels: const [],
                        onStartArchiveDownload: _startRealArchiveDownload,
                      ),
                    ),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Переименовать'),
              onTap: () {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: item.title);
                showDialog(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Новое название'),
                    content: TextField(controller: ctrl),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Отмена')),
                      FilledButton(
                        onPressed: () async {
                          final newTitle = ctrl.text.trim();
                          if (newTitle.isNotEmpty) {
                            if (item.savedFilePath != null) {
                              final f = File(item.savedFilePath!);
                              if (await f.exists()) {
                                final safe = newTitle.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
                                final newPath = '${f.parent.path}/$safe.mp4';
                                await f.rename(newPath);
                                item.savedFilePath = newPath;
                              }
                            }
                            setState(() => item.title = newTitle);
                          }
                          if (dCtx.mounted) Navigator.pop(dCtx);
                        },
                        child: const Text('Сохранить'),
                      ),
                    ],
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Отправить / Поделиться'),
              onTap: () async {
                Navigator.pop(ctx);
                if (item.savedFilePath != null) {
                  try {
                    await Process.run('am', [
                      'start',
                      '-a',
                      'android.intent.action.SEND',
                      '-t',
                      'video/mp4',
                      '--eu',
                      'android.intent.extra.STREAM',
                      'file://${item.savedFilePath}'
                    ]);
                  } catch (_) {
                    await Clipboard.setData(ClipboardData(text: item.savedFilePath!));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Путь к файлу скопирован в буфер обмена')),
                      );
                    }
                  }
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Удалить запись и файл', style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.pop(ctx);
                if (item.savedFilePath != null) {
                  final f = File(item.savedFilePath!);
                  if (await f.exists()) await f.delete();
                }
                setState(() => _downloads.remove(item));
              },
            ),
          ],
        ),
      ),
    );
    }
    void _showPlaylistActions(PlaylistSource pl) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('Обновить каналы'),
              onTap: () {
                Navigator.pop(ctx);
                _activatePlaylist(pl);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Переименовать'),
              onTap: () {
                Navigator.pop(ctx);
                final ctrl = TextEditingController(text: pl.title);
                showDialog(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    title: const Text('Название плейлиста'),
                    content: TextField(controller: ctrl),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(dCtx), child: const Text('Отмена')),
                      FilledButton(
                        onPressed: () async {
                          final idx = _playlists.indexWhere((e) => e.id == pl.id);
                          if (idx != -1 && ctrl.text.trim().isNotEmpty) {
                            setState(() {
                              _playlists[idx] = PlaylistSource(
                                id: pl.id,
                                title: ctrl.text.trim(),
                                sourcePath: pl.sourcePath,
                                isUrl: pl.isUrl,
                              );
                            });
                            await _savePlaylists();
                          }
                          if (dCtx.mounted) Navigator.pop(dCtx);
                        },
                        child: const Text('Сохранить'),
                      ),
                    ],
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Удалить плейлист', style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.pop(ctx);
                setState(() {
                  _playlists.removeWhere((e) => e.id == pl.id);
                  if (_activePlaylistId == pl.id) {
                    _activePlaylistId = null;
                    _channels = [];
                  }
                });
                await _savePlaylists();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: (idx) => setState(() => _currentIndex = idx),
        children: [
          _buildChannelsListTab(onlyFavorites: false),
          _buildChannelsListTab(onlyFavorites: true),
          _buildPlaylistsTab(),
          _buildDownloadsTab(),
          _buildSettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (idx) {
          setState(() => _currentIndex = idx);
          _pageController.animateToPage(
            idx,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
          );
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.tv_outlined), selectedIcon: Icon(Icons.tv), label: 'Каналы'),
          NavigationDestination(icon: Icon(Icons.star_outline), selectedIcon: Icon(Icons.star), label: 'Избранное'),
          NavigationDestination(icon: Icon(Icons.playlist_play), label: 'Плейлисты'),
          NavigationDestination(icon: Icon(Icons.download_outlined), selectedIcon: Icon(Icons.download), label: 'Загрузки'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Настройки'),
        ],
      ),
    );
  }
    Widget _buildChannelsListTab({required bool onlyFavorites}) {
    final filtered = _channels.where((c) {
      final matchesSearch = c.name.toLowerCase().contains(_searchQuery.toLowerCase());
      if (onlyFavorites) return matchesSearch && c.isFavorite;
      return matchesSearch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(onlyFavorites ? 'Избранное' : 'Телеатлас • Каналы'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Поиск канала...',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
        ),
      ),
      body: filtered.isEmpty
          ? Center(
              child: Text(
                onlyFavorites
                    ? 'Нажмите на звёздочку в плеере, чтобы добавить канал в избранное'
                    : (_channels.isEmpty ? 'Добавьте плейлист во вкладке «Плейлисты»' : 'Каналы не найдены'),
                textAlign: TextAlign.center,
              ),
            )
          : ListView.separated(
              itemCount: filtered.length,
              separatorBuilder: (context, index) => const Divider(height: 1),
              itemBuilder: (ctx, i) {
                final ch = filtered[i];
                return ListTile(
                  leading: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ch.logo.isNotEmpty
                        ? Image.network(ch.logo, fit: BoxFit.contain, errorBuilder: (c, e, s) => const Icon(Icons.live_tv, color: Colors.black))
                        : const Icon(Icons.live_tv, color: Colors.black),
                  ),
                  title: Text(ch.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                  subtitle: Text(ch.group),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          ch.isFavorite ? Icons.star : Icons.star_border,
                          color: ch.isFavorite ? Colors.amber : null,
                        ),
                        onPressed: () => setState(() => ch.isFavorite = !ch.isFavorite),
                      ),
                      IconButton(
                        icon: const Icon(Icons.chevron_right, size: 28),
                        tooltip: 'Программа и архив',
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => ChannelScheduleScreen(
                                channel: ch,
                                xmltvUrl: _xmltvUrl,
                                onPlayLive: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => PlayerScreen(
                                        channel: ch,
                                        allChannels: _channels,
                                        onStartArchiveDownload: _startRealArchiveDownload,
                                        onFavoriteToggled: () => setState(() {}),
                                      ),
                                    ),
                                  );
                                },
                                onPlayArchive: _playArchiveStream,
                                onDownloadArchive: _startRealArchiveDownload,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => PlayerScreen(
                          channel: ch,
                          allChannels: _channels,
                          onStartArchiveDownload: _startRealArchiveDownload,
                          onFavoriteToggled: () => setState(() {}),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }

  Widget _buildPlaylistsTab() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Плейлисты'),
        actions: [
          IconButton(icon: const Icon(Icons.add), onPressed: _showAddPlaylistDialog),
        ],
      ),
      body: _playlists.isEmpty
          ? const Center(child: Text('Нажмите + чтобы добавить .m3u или ссылку'))
          : ListView.builder(
              itemCount: _playlists.length,
              itemBuilder: (ctx, i) {
                final pl = _playlists[i];
                final isActive = pl.id == _activePlaylistId;
                return ListTile(
                  leading: Icon(pl.isUrl ? Icons.link : Icons.description),
                  title: Text(pl.title),
                  subtitle: Text(pl.sourcePath, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isActive) const Icon(Icons.check_circle, color: Colors.green),
                      IconButton(
                        icon: const Icon(Icons.more_vert),
                        onPressed: () => _showPlaylistActions(pl),
                      ),
                    ],
                  ),
                  onTap: () => _activatePlaylist(pl),
                );
              },
            ),
    );
  }

  Widget _buildDownloadsTab() {
    return Scaffold(
      appBar: AppBar(title: const Text('Библиотека • Загрузки')),
      body: _downloads.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Скачанные передачи появятся здесь и сразу в Галерее телефона.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.separated(
              itemCount: _downloads.length,
              separatorBuilder: (context, index) => const Divider(height: 1),
              itemBuilder: (ctx, i) {
                final item = _downloads[i];
                return ListTile(
                  leading: Icon(
                    item.isDownloading ? Icons.downloading : Icons.play_arrow_rounded,
                    color: item.isDownloading ? Colors.lightBlueAccent : Colors.green,
                    size: 32,
                  ),
                  title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.w500)),
                  subtitle: Text('${item.channelName} • ${item.intervalText}\n${item.status}'),
                  isThreeLine: true,
                  trailing: item.isDownloading
                      ? IconButton(
                          icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
                          onPressed: () => setState(() => item.isDownloading = false),
                        )
                      : IconButton(
                          icon: const Icon(Icons.more_vert),
                          onPressed: () => _showDownloadActions(item),
                        ),
                  onTap: () {
                    if (item.savedFilePath != null && !item.isDownloading) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => PlayerScreen(
                            channel: Channel(name: item.title, url: item.savedFilePath!),
                            allChannels: const [],
                            onStartArchiveDownload: _startRealArchiveDownload,
                          ),
                        ),
                      );
                    }
                  },
                );
              },
            ),
    );
  }

  Widget _buildSettingsTab() {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        children: [
          SwitchListTile(
            title: const Text('Тёмная тема'),
            subtitle: const Text('Переключение светлого и тёмного режима'),
            value: widget.isDark,
            onChanged: widget.onThemeChanged,
          ),
          ListTile(
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text('Адрес телепрограммы (XMLTV)'),
            subtitle: Text(_xmltvUrl.isEmpty ? 'Автопоиск или задать вручную' : _xmltvUrl),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showXmltvDialog,
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('Папка сохранения (Галерея)'),
            subtitle: Text('$_saveFolder (.mp4)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _showFolderDialog,
          ),
        ],
      ),
    );
  }
}
