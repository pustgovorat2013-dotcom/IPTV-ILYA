import 'dart:convert';
import 'dart:io';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
        colorSchemeSeed: const Color(0xFF1565C0),
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF1565C0),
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
  final String title;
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
    List<String> _buildCandidateArchiveUrls(Channel ch, DateTime start, DateTime end) {
    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final utcEnd = end.toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = end.difference(start).inSeconds;
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final candidates = <String>[];

    if (ch.catchupSource.isNotEmpty) {
      String src = ch.catchupSource;
      if (!src.startsWith('http')) {
        final base = ch.url.substring(0, ch.url.lastIndexOf('/') + 1);
        src = '$base$src';
      }
      candidates.add(src
          .replaceAll('{utc}', '$utcStart')
          .replaceAll('\${start}', '$utcStart')
          .replaceAll('{utcend}', '$utcEnd')
          .replaceAll('\${end}', '$utcEnd')
          .replaceAll('{duration}', '$duration')
          .replaceAll('\${duration}', '$duration')
          .replaceAll('{lutc}', '$nowUtc'));
    }

    if (ch.url.contains('index.m3u8')) {
      candidates.add(ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'));
      candidates.add(ch.url.replaceAll('index.m3u8', 'timeshift_abs-$utcStart.m3u8'));
      candidates.add(ch.url.replaceAll('index.m3u8', 'video-$utcStart-$duration.m3u8'));
    }

    final sep = ch.url.contains('?') ? '&' : '?';
    candidates.add('${ch.url}${sep}utc=$utcStart&lutc=$nowUtc&duration=$duration');
    candidates.add('${ch.url}${sep}timeshift=$utcStart');
    return candidates;
  }

  void _playArchiveStream(Channel ch, DateTime start, DateTime end) {
    final urls = _buildCandidateArchiveUrls(ch, start, end);
    final archiveCh = Channel(
      name: '${ch.name} (Архив)',
      url: urls.first,
      logo: ch.logo,
      group: ch.group,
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

  Future<List<Uri>> _resolveSegments(String m3u8Url) async {
    final res = await http.get(
      Uri.parse(m3u8Url),
      headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
    );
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
      return _resolveSegments(nestedPlaylist);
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
      status: 'Поиск потока архива...',
    );

    setState(() => _downloads.insert(0, task));

    try {
      final candidates = _buildCandidateArchiveUrls(ch, start, end);
      List<Uri> bestSegments = [];

      for (final url in candidates) {
        final segs = await _resolveSegments(url);
        if (segs.length > bestSegments.length) {
          bestSegments = segs;
        }
        if (bestSegments.length > 10) break;
      }

      if (bestSegments.length <= 5) {
        setState(() {
          task.isDownloading = false;
          task.status = 'Архив не найден (сервер отдал только эфир)';
        });
        return;
      }

      final dir = Directory(_saveFolder);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
      final baseName = '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')}_${start.hour.toString().padLeft(2, '0')}-${start.minute.toString().padLeft(2, '0')}_$safeName';
      final tempTsFile = File('${dir.path}/$baseName.temp.ts');
      final finalMp4File = File('${dir.path}/$baseName.mp4');

      final sink = tempTsFile.openWrite();
      int totalBytes = 0;

      for (int i = 0; i < bestSegments.length; i++) {
        if (!task.isDownloading) break;
        final segRes = await http.get(bestSegments[i]);
        if (segRes.statusCode == 200) {
          sink.add(segRes.bodyBytes);
          totalBytes += segRes.bodyBytes.length;
          if (mounted && i % 3 == 0) {
            setState(() {
              final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
              task.status = 'Загрузка: $mb МБ (${i + 1}/${bestSegments.length})';
            });
          }
        }
      }

      await sink.flush();
      await sink.close();

      if (mounted) {
        setState(() => task.status = 'Сборка настоящего MP4 для Галереи...');
      }

      final session = await FFmpegKit.execute(
        '-y -i "${tempTsFile.path}" -c copy -bsf:a aac_adtstoasc "${finalMp4File.path}"',
      );
      final rc = await session.getReturnCode();

      File outputToRegister = finalMp4File;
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
          'file://${outputToRegister.path}'
        ]);
      } catch (_) {}

      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.savedFilePath = outputToRegister.path;
          final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          task.status = '$mb МБ • В Галерее ($_saveFolder)';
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
              separatorBuilder: (_, __) => const Divider(height: 1),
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
                        ? Image.network(ch.logo, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.live_tv, color: Colors.black))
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
                              builder: (_) => ChannelScheduleScreen(
                                channel: ch,
                                xmltvUrl: _xmltvUrl,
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
                        builder: (_) => PlayerScreen(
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
                  trailing: isActive ? const Icon(Icons.check_circle, color: Colors.green) : null,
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
              separatorBuilder: (_, __) => const Divider(height: 1),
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
                      : const Icon(Icons.chevron_right),
                  onTap: () {
                    if (item.savedFilePath != null && !item.isDownloading) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PlayerScreen(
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
  
