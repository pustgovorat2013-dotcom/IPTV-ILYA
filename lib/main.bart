import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  final String title;
  final String channelName;
  final String intervalText;
  final String archiveUrl;
  String status;

  DownloadTask({
    required this.title,
    required this.channelName,
    required this.intervalText,
    required this.archiveUrl,
    this.status = 'Подготовлено к скачиванию',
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
  String _selectedTabFilter = 'ВСЕ КАНАЛЫ';
  final List<DownloadTask> _downloads = [];
  final String _fileTemplate = '{date} {time} — {channel} — {title}';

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
                final result = await FilePicker.platform.pickFiles();
                if (result != null && result.files.single.path != null) {
                  final path = result.files.single.path!;
                  final item = PlaylistSource(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    title: nameCtrl.text.isEmpty ? result.files.single.name : nameCtrl.text,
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

  void _addArchiveDownload(Channel ch, DateTime start, DateTime end, String title) {
    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = end.difference(start).inSeconds;
    final sep = ch.url.contains('?') ? '&' : '?';
    final archiveLink = '${ch.url}${sep}utc=$utcStart&lutc=$utcStart&duration=$duration';

    setState(() {
      _downloads.insert(
        0,
        DownloadTask(
          title: title,
          channelName: ch.name,
          intervalText:
              '${start.day}.${start.month} ${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')} - ${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}',
          archiveUrl: archiveLink,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PageView(
        controller: _pageController,
        onPageChanged: (idx) => setState(() => _currentIndex = idx),
        children: [
          _buildChannelsTab(),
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
          NavigationDestination(icon: Icon(Icons.playlist_play), label: 'Плейлисты'),
          NavigationDestination(icon: Icon(Icons.download_outlined), selectedIcon: Icon(Icons.download), label: 'Загрузки'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Настройки'),
        ],
      ),
    );
  }

  Widget _buildChannelsTab() {
    final filtered = _channels.where((c) {
      final matchesSearch = c.name.toLowerCase().contains(_searchQuery.toLowerCase());
      if (_selectedTabFilter == 'ИЗБРАННОЕ') return matchesSearch && c.isFavorite;
      return matchesSearch;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Телеатлас • Каналы'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(96),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    hintText: 'Поиск канала...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v),
                ),
                const SizedBox(height: 8),
                Row(
                  children: ['ИЗБРАННОЕ', 'ВСЕ КАНАЛЫ'].map((tab) {
                    final selected = _selectedTabFilter == tab;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tab),
                        selected: selected,
                        onSelected: (_) => setState(() => _selectedTabFilter = tab),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ),
      ),
      body: filtered.isEmpty
          ? Center(
              child: Text(
                _channels.isEmpty ? 'Добавьте плейлист во вкладке «Плейлисты»' : 'Каналы не найдены',
              ),
            )
          : ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (ctx, i) {
                final ch = filtered[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage: ch.logo.isNotEmpty ? NetworkImage(ch.logo) : null,
                    child: ch.logo.isEmpty ? const Icon(Icons.live_tv) : null,
                  ),
                  title: Text(ch.name),
                  subtitle: Text(ch.group),
                  trailing: IconButton(
                    icon: Icon(ch.isFavorite ? Icons.star : Icons.star_border,
                        color: ch.isFavorite ? Colors.amber : null),
                    onPressed: () => setState(() => ch.isFavorite = !ch.isFavorite),
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PlayerScreen(
                          channel: ch,
                          allChannels: _channels,
                          onStartArchiveDownload: _addArchiveDownload,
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
                  'Откройте любой канал и нажмите иконку загрузки, чтобы задать интервал времени для скачивания.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              itemCount: _downloads.length,
              itemBuilder: (ctx, i) {
                final item = _downloads[i];
                return ListTile(
                  leading: const Icon(Icons.movie_creation_outlined),
                  title: Text(item.title),
                  subtitle: Text('${item.channelName} • ${item.intervalText}\n${item.status}'),
                  isThreeLine: true,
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
title: const Text('Имя файла при скачивании'),
subtitle: Text(_fileTemplate),
leading: const Icon(Icons.text_fields),
),
],
),
);
}
}
