import 'dart:convert';
import 'dart:io';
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
  final String archiveUrl;
  String status;
  bool isDownloading;
  String? savedFilePath;

  DownloadTask({
    required this.title,
    required this.channelName,
    required this.intervalText,
    required this.archiveUrl,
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
  final List<DownloadTask> _downloads = [];

  @override
  void initState() {
    super.initState();
    _loadSavedData();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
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
      final parsed = M3uParser.parse(content);
      setState(() {
        _activePlaylistId = source.id;
        _channels = parsed;
      });
      await _savePlaylists();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка загрузки плейлиста: $e')),
        );
      }
    }
  }

  String _buildArchiveUrl(Channel ch, DateTime start, DateTime end) {
    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = end.difference(start).inSeconds;
    final sep = ch.url.contains('?') ? '&' : '?';
    return '${ch.url}${sep}utc=$utcStart&lutc=$utcStart&duration=$duration';
  }

  void _playArchiveStream(Channel ch, DateTime start, DateTime end) {
    final archiveCh = Channel(
      name: '${ch.name} (Архив)',
      url: _buildArchiveUrl(ch, start, end),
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
        ),
      ),
    );
  }

  Future<void> _startRealArchiveDownload(
    Channel ch,
    DateTime start,
    DateTime end,
    String title,
  ) async {
    final archiveLink = _buildArchiveUrl(ch, start, end);
    final task = DownloadTask(
      title: title,
      channelName: ch.name,
      intervalText:
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')} ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
      archiveUrl: archiveLink,
      status: 'Получение списка сегментов...',
    );

    setState(() => _downloads.insert(0, task));

    try {
      final dir = Directory('/storage/emulated/0/Download/TeleAtlas');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
      final fileName = '${start.year}-${start.month}-${start.day}_${start.hour}-${start.minute}_$safeName.ts';
      final outFile = File('${dir.path}/$fileName');

      final m3u8Res = await http.get(
        Uri.parse(archiveLink),
        headers: {'User-Agent': 'Mozilla/5.0'},
      );

      if (m3u8Res.statusCode != 200) {
        setState(() {
          task.isDownloading = false;
          task.status = 'Ошибка сервера: код ${m3u8Res.statusCode}';
        });
        return;
      }

      final body = utf8.decode(m3u8Res.bodyBytes, allowMalformed: true);
      final baseUri = Uri.parse(archiveLink);
      final lines = const LineSplitter().convert(body);

      final segmentUrls = <Uri>[];
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
          segmentUrls.add(baseUri.resolve(trimmed));
        }
      }

      if (segmentUrls.isEmpty) {
        setState(() {
          task.isDownloading = false;
          task.status = 'Архив не найден на сервере провайдера';
        });
        return;
      }

      final sink = outFile.openWrite();
      int totalBytes = 0;

      for (int i = 0; i < segmentUrls.length; i++) {
        if (!task.isDownloading) break;
        final segRes = await http.get(segmentUrls[i]);
        if (segRes.statusCode == 200) {
          sink.add(segRes.bodyBytes);
          totalBytes += segRes.bodyBytes.length;
          if (mounted) {
            setState(() {
              final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
              task.status = 'Скачано: $mb МБ (${i + 1}/${segmentUrls.length})';
            });
          }
        }
      }

      await sink.flush();
      await sink.close();

      if (mounted) {
        setState(() {
          task.isDownloading = false;
          task.savedFilePath = outFile.path;
          final mb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
          task.status = 'Готово ($mb МБ) • Папка Download/TeleAtlas';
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
      appBar: AppBar(title: const Text('Архив и Загрузки')),
      body: _downloads.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Нажмите на стрелку > рядом с каналом или иконку загрузки в плеере, чтобы скачать передачу в папку Download/TeleAtlas.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: _downloads.length,
              itemBuilder: (ctx, i) {
                final item = _downloads[i];
                return ListTile(
                  leading: Icon(
                    item.isDownloading ? Icons.downloading : Icons.video_file_outlined,
                    color: item.isDownloading ? Colors.lightBlueAccent : Colors.green,
),
title: Text(item.title),
subtitle: Text('${item.channelName} • ${item.intervalText}\n${item.status}'),
isThreeLine: true,
trailing: item.isDownloading
? IconButton(
icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent),
onPressed: () => setState(() => item.isDownloading = false),
)
: null,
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
const ListTile(
title: Text('Папка сохранения архивов'),
subtitle: Text('/storage/emulated/0/Download/TeleAtlas'),
leading: Icon(Icons.folder_outlined),
),
],
),
);
}
}
