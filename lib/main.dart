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
    if (!mounted) return;
    setState(() => _themeMode = isDark ? ThemeMode.dark : ThemeMode.light);
  }

  Future<void> _toggleTheme(bool isDark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDark', isDark);
    if (!mounted) return;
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

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _xmltvUrl = prefs.getString('xmltvUrl') ?? '';
      _saveFolder =
          prefs.getString('saveFolder') ?? '/storage/emulated/0/Download';
    });

    final rawPlaylists = prefs.getString('playlists');
    if (rawPlaylists != null) {
      final list = (jsonDecode(rawPlaylists) as List)
          .map((e) => PlaylistSource.fromJson(e as Map<String, dynamic>))
          .toList();
      if (!mounted) return;
      setState(() => _playlists = list);
    }

    final activeId = prefs.getString('activePlaylistId');
    if (activeId != null && _playlists.any((p) => p.id == activeId)) {
      final target = _playlists.firstWhere((p) => p.id == activeId);
      await _activatePlaylist(target);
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
        content = utf8.decode(res.bodyBytes, allowMalformed: true);
      } else {
        content = await File(source.sourcePath).readAsString();
      }
      final parsed = M3uParser.parseWithMeta(content);
      if (!mounted) return;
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

  Future<List<String>> _buildCandidateArchiveUrls(
    Channel ch,
    DateTime start,
    DateTime end, {
    bool continuousStream = false,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final key = ch.name;
    final mode = prefs.getString('arch_mode_$key') ?? 'Из плейлиста';
    final customTpl = prefs.getString('arch_tpl_$key') ?? '';

    final utcStart = start.toUtc().millisecondsSinceEpoch ~/ 1000;
    final utcEnd = end.toUtc().millisecondsSinceEpoch ~/ 1000;
    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final duration = continuousStream
        ? (nowUtc - utcStart).clamp(60, 7 * 86400)
        : end.difference(start).inSeconds.clamp(1, 7 * 86400);
    final offset = (nowUtc - utcStart).clamp(60, 7 * 86400);

    String applyVars(String tpl) {
      return tpl
          .replaceAll('\${offset}', '$offset')
          .replaceAll('{offset}', '$offset')
          .replaceAll('\${timestamp}', '$utcStart')
          .replaceAll('{timestamp}', '$utcStart')
          .replaceAll('{utc}', '$utcStart')
          .replaceAll('\${start}', '$utcStart')
          .replaceAll('{utcend}', continuousStream ? '$nowUtc' : '$utcEnd')
          .replaceAll('{end}', continuousStream ? '$nowUtc' : '$utcEnd')
          .replaceAll('{duration}', '$duration')
          .replaceAll('{lutc}', '$nowUtc');
    }

    String resolveTemplate(String tpl) {
      final applied = applyVars(tpl);
      if (applied.startsWith('http')) {
        return applied;
      } else if (applied.startsWith('?') || applied.startsWith('&')) {
        final clean = applied.substring(1);
        final sep = ch.url.contains('?') ? '&' : '?';
        return '${ch.url}$sep$clean';
      } else {
        final lastSlash = ch.url.lastIndexOf('/');
        final base = lastSlash != -1 ? ch.url.substring(0, lastSlash + 1) : '';
        return '$base$applied';
      }
    }

    final candidates = <String>[];

    if (customTpl.isNotEmpty) {
      candidates.add(resolveTemplate(customTpl));
    }

    if (ch.catchupSource.isNotEmpty) {
      candidates.add(resolveTemplate(ch.catchupSource));
    }

    final sep = ch.url.contains('?') ? '&' : '?';
    final flussonicTarget = continuousStream
        ? 'archive-$utcStart-now.m3u8'
        : 'archive-$utcStart-$duration.m3u8';

    if (mode == 'Flussonic' && ch.url.contains('index.m3u8')) {
      candidates.insert(0, ch.url.replaceAll('index.m3u8', flussonicTarget));
    } else if (mode == 'Timeshift (shift)') {
      candidates.insert(0, '${ch.url}${sep}timeshift=$utcStart');
    }

    if (ch.url.contains('index.m3u8')) {
      candidates.add(ch.url.replaceAll('index.m3u8', flussonicTarget));
      if (continuousStream) {
        candidates.add(
          ch.url.replaceAll('index.m3u8', 'archive-$utcStart-$duration.m3u8'),
        );
      }
    }
    candidates.add('${ch.url}${sep}utc=$utcStart&lutc=$nowUtc');
    candidates.add('${ch.url}${sep}utc=$utcStart&lutc=$nowUtc&duration=$duration');
    candidates.add('${ch.url}${sep}timeshift=$utcStart');
    candidates.add('${ch.url}${sep}offset=-$offset&utcstart=$utcStart');

    return candidates.toSet().toList();
  }

  Future<String?> _pickWorkingStreamUrl(
    List<String> candidates,
    String ua,
  ) async {
    final headers = {
      'User-Agent': ua.isNotEmpty
          ? ua
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/112.0.0.0 Safari/537.36',
    };
    for (final url in candidates) {
      try {
        final res = await http
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final body = utf8.decode(res.bodyBytes, allowMalformed: true);
          if (body.contains('#EXTM3U') || res.bodyBytes.isNotEmpty) {
            return url;
          }
        }
      } catch (_) {}
    }
    return candidates.isNotEmpty ? candidates.first : null;
  }

  Future<void> _playArchiveStream(
    Channel ch,
    DateTime start,
    DateTime end,
    String progTitle,
  ) async {
    final urls = await _buildCandidateArchiveUrls(
      ch,
      start,
      end,
      continuousStream: false,
    );
    final workingUrl = await _pickWorkingStreamUrl(urls, ch.userAgent);
    if (!mounted || workingUrl == null) return;

    final archiveCh = Channel(
      name: '$progTitle • ${ch.name}',
      url: workingUrl,
      logo: ch.logo,
      group: ch.group,
      userAgent: ch.userAgent,
      catchupSource: ch.catchupSource,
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
      final totalDurationSec = end.difference(start).inSeconds.clamp(60, 14400);
      final dir = Directory(_saveFolder);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      final safeName = title.replaceAll(RegExp(r'[^\w\sа-яА-ЯёЁ-]'), '_');
      final baseName =
          '${start.day.toString().padLeft(2, '0')}.${start.month.toString().padLeft(2, '0')}_${start.hour.toString().padLeft(2, '0')}-${start.minute.toString().padLeft(2, '0')}_$safeName';
      final finalMp4File = File('${dir.path}/$baseName.mp4');

      final ua = ch.userAgent.isNotEmpty
          ? ch.userAgent
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/112.0.0.0 Safari/537.36';

      final fullCandidates = await _buildCandidateArchiveUrls(
        ch,
        start,
        end,
        continuousStream: false,
      );
      final primaryUrl = await _pickWorkingStreamUrl(fullCandidates, ch.userAgent);

      if (primaryUrl == null || !task.isDownloading) {
        if (mounted) {
          setState(() {
            task.isDownloading = false;
            task.status = 'Не удалось скачать архив за выбранное время';
          });
        }
        return;
      }

      if (mounted) {
        setState(() => task.status = 'Загрузка и упаковка в MP4...');
      }

      final directCmd =
          '-y -user_agent "$ua" -i "$primaryUrl" -t $totalDurationSec -c copy -bsf:a aac_adtstoasc "${finalMp4File.path}"';
      final directSession = await FFmpegKit.execute(directCmd);
      final directRc = await directSession.getReturnCode();

      final minExpectedBytes =
          (totalDurationSec * 12000).clamp(500000, 50000000);
      final directSize =
          await finalMp4File.exists() ? await finalMp4File.length() : 0;

      if (!ReturnCode.isSuccess(directRc) || directSize < minExpectedBytes) {
        if (await finalMp4File.exists()) {
          await finalMp4File.delete();
        }

        final tempDir = await Directory.systemTemp.createTemp('arch_chunks_');
        final chunkFiles = <File>[];
        const stepSec = 60;
        var cursor = start;
        var idx = 0;

        while (cursor.isBefore(end) && task.isDownloading) {
          final remainingSec = end.difference(cursor).inSeconds;
          if (remainingSec <= 1) break;
          final chunkDur = remainingSec < stepSec ? remainingSec : stepSec;
          final chunkEnd = cursor.add(Duration(seconds: chunkDur));

          if (mounted) {
            final pct =
                ((cursor.difference(start).inSeconds / totalDurationSec) * 100)
                    .clamp(0, 99)
                    .toInt();
            setState(
              () => task.status = 'Добор фрагментов интервала ($pct%)...',
            );
          }

          final chunkUrls = await _buildCandidateArchiveUrls(
            ch,
            cursor,
            chunkEnd,
            continuousStream: false,
          );
          final chunkUrl = await _pickWorkingStreamUrl(chunkUrls, ch.userAgent);
          if (chunkUrl != null) {
            final chunkFile = File('${tempDir.path}/part_${idx++}.mp4');
            final chunkCmd =
                '-y -user_agent "$ua" -i "$chunkUrl" -t $chunkDur -c copy -bsf:a aac_adtstoasc "${chunkFile.path}"';
            final chSession = await FFmpegKit.execute(chunkCmd);
            final chRc = await chSession.getReturnCode();
            if (ReturnCode.isSuccess(chRc) &&
                await chunkFile.exists() &&
                await chunkFile.length() > 8000) {
              chunkFiles.add(chunkFile);
            }
          }

          cursor = chunkEnd;
        }

        if (chunkFiles.isNotEmpty && task.isDownloading) {
          final listFile = File('${tempDir.path}/list.txt');
          final listLines = chunkFiles
              .map((f) => "file '${f.path.replaceAll("'", "'\\''")}'")
              .join('\n');
          await listFile.writeAsString(listLines);

          final concatCmd =
              '-y -f concat -safe 0 -i "${listFile.path}" -c copy "${finalMp4File.path}"';
          final concatSession = await FFmpegKit.execute(concatCmd);
          final concatRc = await concatSession.getReturnCode();

          if (!ReturnCode.isSuccess(concatRc) && directSize > 10000) {
            await FFmpegKit.execute(directCmd);
          }
        } else if (directSize > 10000) {
          await FFmpegKit.execute(directCmd);
        }

        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }

      if (!await finalMp4File.exists() || await finalMp4File.length() < 10000) {
        if (await finalMp4File.exists()) {
          await finalMp4File.delete();
        }
        if (mounted) {
          setState(() {
            task.isDownloading = false;
            task.status = 'Не удалось скачать архив за выбранное время';
          });
        }
        return;
      }

      try {
        await Process.run('am', [
          'broadcast',
          '-a',
          'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
          '-d',
          'file://${finalMp4File.path}',
        ]);
      } catch (_) {}

      final totalBytes = await finalMp4File.length();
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
              decoration: const InputDecoration(
                labelText: 'Название (например, Мой ТВ)',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: urlCtrl,
              decoration:
                  const InputDecoration(labelText: 'Ссылка на .m3u / .m3u8'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final result = await FilePicker.pickFiles();
                if (result != null &&
                    result.isNotEmpty &&
                    result.single.path != null) {
                  final path = result.single.path!;
                  final item = PlaylistSource(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    title: nameCtrl.text.isEmpty
                        ? result.single.name
                        : nameCtrl.text,
                    sourcePath: path,
                    isUrl: false,
                  );
                  if (!mounted) return;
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
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              if (urlCtrl.text.trim().isEmpty) return;
              final item = PlaylistSource(
                id: DateTime.now().millisecondsSinceEpoch.toString(),
                title: nameCtrl.text.isEmpty ? 'Плейлист URL' : nameCtrl.text,
                sourcePath: urlCtrl.text.trim(),
                isUrl: true,
              );
              if (!mounted) return;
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
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('xmltvUrl', ctrl.text.trim());
              if (!mounted) return;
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
            ...presets.map(
              (p) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder, size: 20),
                title: Text(p, style: const TextStyle(fontSize: 12)),
                onTap: () => ctrl.text = p,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () async {
              final val = ctrl.text.trim();
              if (val.isNotEmpty) {
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('saveFolder', val);
                if (!mounted) return;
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
                        channel:
                            Channel(name: item.title, url: item.savedFilePath!),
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
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Отмена'),
                      ),
                      FilledButton(
                        onPressed: () async {
                          final newTitle = ctrl.text.trim();
                          if (newTitle.isNotEmpty) {
                            if (item.savedFilePath != null) {
                              final f = File(item.savedFilePath!);
                              if (await f.exists()) {
                                final safe = newTitle.replaceAll(
                                  RegExp(r'[^\w\sа-яА-ЯёЁ-]'),
                                  '_',
                                );
                                final newPath = '${f.parent.path}/$safe.mp4';
                                await f.rename(newPath);
                                item.savedFilePath = newPath;
                              }
                            }
                            if (mounted) {
                              setState(() => item.title = newTitle);
                            }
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
                      'file://${item.savedFilePath}',
                    ]);
                  } catch (_) {
                    await Clipboard.setData(
                      ClipboardData(text: item.savedFilePath!),
                    );
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content:
                              Text('Путь к файлу скопирован в буфер обмена'),
                        ),
                      );
                    }
                  }
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text(
                'Удалить запись и файл',
                style: TextStyle(color: Colors.redAccent),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                if (item.savedFilePath != null) {
                  final f = File(item.savedFilePath!);
                  if (await f.exists()) await f.delete();
                }
                if (mounted) {
                  setState(() => _downloads.remove(item));
                }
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
                      TextButton(
                        onPressed: () => Navigator.pop(dCtx),
                        child: const Text('Отмена'),
                      ),
                      FilledButton(
                        onPressed: () async {
                          final idx =
                              _playlists.indexWhere((e) => e.id == pl.id);
                          if (idx != -1 && ctrl.text.trim().isNotEmpty) {
                            if (mounted) {
                              setState(() {
                                _playlists[idx] = PlaylistSource(
                                  id: pl.id,
                                  title: ctrl.text.trim(),
                                  sourcePath: pl.sourcePath,
                                  isUrl: pl.isUrl,
                                );
                              });
                            }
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
              title: const Text(
                'Удалить плейлист',
                style: TextStyle(color: Colors.redAccent),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                if (mounted) {
                  setState(() {
                    _playlists.removeWhere((e) => e.id == pl.id);
                    if (_activePlaylistId == pl.id) {
                      _activePlaylistId = null;
                      _channels = [];
                    }
                  });
                }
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
          NavigationDestination(
            icon: Icon(Icons.tv_outlined),
            selectedIcon: Icon(Icons.tv),
            label: 'Каналы',
          ),
          NavigationDestination(
            icon: Icon(Icons.star_outline),
            selectedIcon: Icon(Icons.star),
            label: 'Избранное',
          ),
          NavigationDestination(
            icon: Icon(Icons.playlist_play),
            label: 'Плейлисты',
          ),
          NavigationDestination(
            icon: Icon(Icons.download_outlined),
            selectedIcon: Icon(Icons.download),
            label: 'Загрузки',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Настройки',
          ),
        ],
      ),
    );
  }

  Widget _buildChannelsListTab({required bool onlyFavorites}) {
    final filtered = _channels.where((c) {
      final matchesSearch =
          c.name.toLowerCase().contains(_searchQuery.toLowerCase());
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
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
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
                    : (_channels.isEmpty
                        ? 'Добавьте плейлист во вкладке «Плейлисты»'
                        : 'Каналы не найдены'),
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
                        ? Image.network(
                            ch.logo,
                            fit: BoxFit.contain,
                            errorBuilder: (c, e, s) => const Icon(
                              Icons.live_tv,
                              color: Colors.black,
                            ),
                          )
                        : const Icon(Icons.live_tv, color: Colors.black),
                  ),
                  title: Text(
                    ch.name,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(ch.group),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          ch.isFavorite ? Icons.star : Icons.star_border,
                          color: ch.isFavorite ? Colors.amber : null,
                        ),
                        onPressed: () =>
                            setState(() => ch.isFavorite = !ch.isFavorite),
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
                                        onStartArchiveDownload:
                                            _startRealArchiveDownload,
                                        onFavoriteToggled: () =>
                                            setState(() {}),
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
          IconButton(
            icon: const Icon(Icons.add),
            onPressed: _showAddPlaylistDialog,
          ),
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
                  subtitle: Text(
                    pl.sourcePath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isActive)
                        const Icon(Icons.check_circle, color: Colors.green),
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
                    item.isDownloading
                        ? Icons.downloading
                        : Icons.play_arrow_rounded,
                    color: item.isDownloading
                        ? Colors.lightBlueAccent
                        : Colors.green,
                    size: 32,
                  ),
                  title: Text(
                    item.title,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(
                    '${item.channelName} • ${item.intervalText}\n${item.status}',
                  ),
                  isThreeLine: true,
                  trailing: item.isDownloading
                      ? IconButton(
                          icon: const Icon(
                            Icons.stop_circle_outlined,
                            color: Colors.redAccent,
                          ),
                          onPressed: () =>
                              setState(() => item.isDownloading = false),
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
                            channel: Channel(
                              name: item.title,
                              url: item.savedFilePath!,
                            ),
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
            subtitle: Text(
              _xmltvUrl.isEmpty ? 'Автопоиск или задать вручную' : _xmltvUrl,
            ),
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
```[cite: 23]

### `epg_screen.dart`

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

class EpgProgram {
  final DateTime start;
  final DateTime end;
  final String title;

  EpgProgram({
    required this.start,
    required this.end,
    required this.title,
  });
}

class XmltvCache {
  static String? cachedSource;
  static String? cachedXml;

  static Future<String?> getXml(String customUrl) async {
    final sources = <String>[
      if (customUrl.isNotEmpty) customUrl,
      'https://iptvx.one',
      'https://it999.ru',
      'https://teleguide.info',
    ];

    for (final url in sources) {
      if (cachedSource == url && cachedXml != null) return cachedXml;
      try {
        final res = await http
            .get(
              Uri.parse(url),
              headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
            )
            .timeout(const Duration(seconds: 15));

        if (res.statusCode == 200 && res.bodyBytes.length > 1000) {
          List<int> bytes = res.bodyBytes;
          if (url.toLowerCase().endsWith('.gz') ||
              (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)) {
            bytes = gzip.decode(bytes);
          }
          final decoded = utf8.decode(bytes, allowMalformed: true);
          if (decoded.contains('<programme')) {
            cachedSource = url;
            cachedXml = decoded;
            return cachedXml;
          }
        }
      } catch (_) {}
    }
    return null;
  }
}

class ChannelScheduleScreen extends StatefulWidget {
  final Channel channel;
  final String xmltvUrl;
  final VoidCallback onPlayLive;
  final Function(Channel, DateTime, DateTime, String) onPlayArchive;
  final Function(Channel, DateTime, DateTime, String) onDownloadArchive;

  const ChannelScheduleScreen({
    super.key,
    required this.channel,
    required this.xmltvUrl,
    required this.onPlayLive,
    required this.onPlayArchive,
    required this.onDownloadArchive,
  });

  @override
  State<ChannelScheduleScreen> createState() => _ChannelScheduleScreenState();
}

class _ChannelScheduleScreenState extends State<ChannelScheduleScreen> {
  late List<DateTime> _days;
  int _selectedDayIdx = 6;
  int _tzOffsetMinutes = 0;
  String _archiveMode = 'Из плейлиста';
  String _customArchiveTemplate = '';
  int _archiveDays = 3;

  String? _channelSlug;
  String? _xmlChannelId;
  bool _isLoading = true;
  List<EpgProgram> _programs = [];

  final List<String> _weekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
  final List<String> _months = [
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _days = List.generate(7, (i) => today.subtract(Duration(days: 6 - i)));
    _customArchiveTemplate = widget.channel.catchupSource.isNotEmpty
        ? widget.channel.catchupSource
        : '?offset=-\${offset}&utcstart=\${timestamp}';
    _archiveDays = int.tryParse(widget.channel.catchupDays) ?? 3;
    _tzOffsetMinutes = _extractTimezoneOffset(widget.channel.name) * 60;
    _loadChannelPrefs().then((_) => _initAndLoad());
  }

  Future<void> _loadChannelPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final key = widget.channel.name;
    setState(() {
      _tzOffsetMinutes = prefs.getInt('epg_shift_$key') ?? _tzOffsetMinutes;
      _archiveMode = prefs.getString('arch_mode_$key') ?? 'Из плейлиста';
      _customArchiveTemplate =
          prefs.getString('arch_tpl_$key') ?? _customArchiveTemplate;
      _archiveDays = prefs.getInt('arch_days_$key') ?? _archiveDays;
    });
  }

  int _extractTimezoneOffset(String name) {
    final match = RegExp(r'\(([+-]\d+)\)').firstMatch(name);
    return match != null ? (int.tryParse(match.group(1)!) ?? 0) : 0;
  }

  String _cleanChannelName(String name) {
    return name
        .replaceAll(RegExp(r'\([^)]*\)'), '')
        .replaceAll(
          RegExp(r'\b(HD|FHD|4K|SD|50fps|Orig)\b', caseSensitive: false),
          '',
        )
        .trim()
        .toLowerCase();
  }

  DateTime? _parseXmltvDate(String raw) {
    final m = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-]\d{4}))?',
    ).firstMatch(raw.trim());
    if (m == null) return null;
    var utc = DateTime.utc(
      int.parse(m.group(1)!),
      int.parse(m.group(2)!),
      int.parse(m.group(3)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
    final tz = m.group(7);
    if (tz != null && tz.length == 5) {
      final sign = tz.startsWith('-') ? -1 : 1;
      utc = utc.subtract(
        Duration(
          hours: sign * int.parse(tz.substring(1, 3)),
          minutes: sign * int.parse(tz.substring(3, 5)),
        ),
      );
    }
    return utc.toLocal();
  }

  Future<void> _initAndLoad() async {
    setState(() => _isLoading = true);
    final cleanName = _cleanChannelName(widget.channel.name);

    try {
      final xml = await XmltvCache.getXml(widget.xmltvUrl);
      if (xml != null) {
        if (widget.channel.tvgId.isNotEmpty &&
            xml.contains('id="${widget.channel.tvgId}"')) {
          _xmlChannelId = widget.channel.tvgId;
        } else {
          final chMatches = RegExp(
            r'<channel\s+id="([^"]+)"[\s\S]*?<display-name[^>]*>([^<]+)</display-name>',
            caseSensitive: false,
          ).allMatches(xml);

          for (final m in chMatches) {
            final id = m.group(1)!;
            final dName = _cleanChannelName(m.group(2)!);
            if (dName == cleanName ||
                dName.contains(cleanName) ||
                cleanName.contains(dName)) {
              _xmlChannelId = id;
              break;
            }
          }
        }
      }
    } catch (_) {}

    if (_xmlChannelId == null) {
      final knownSlugs = <String, String>{
        'первый канал': '/pervyj-kanal/',
        'россия 1': '/rossija-1/',
        'матч тв': '/match/',
        'нтв': '/ntv/',
        'пятый канал': '/pjatyj/',
        'культура': '/kultura/',
        'россия 24': '/rossija-24/',
        'карусель': '/karusel/',
        'отр': '/otr/',
        'тв центр': '/tvc/',
        'твц': '/tvc/',
        'рен-тв': '/ren-tv/',
        'рен тв': '/ren-tv/',
        'спас': '/spas/',
        'стс': '/sts/',
        'домашний': '/domashnij/',
        'тв-3': '/tv3/',
        'тв3': '/tv3/',
        'пятница': '/pjatnica/',
        'звезда': '/zvezda/',
        'мир': '/mir/',
        'тнт': '/tnt/',
        'муз-тв': '/muz-tv/',
        'че': '/che/',
        'ю': '/ju/',
        'суббота': '/super/',
        'тнт4': '/tnt4/',
        '2х2': '/2x2/',
        'солнце': '/solnce/',
      };

      for (final entry in knownSlugs.entries) {
        if (cleanName == entry.key || cleanName.startsWith(entry.key)) {
          _channelSlug = entry.value;
          break;
        }
      }
    }

    await _loadProgramsForDay(_days[_selectedDayIdx]);
  }

  Future<void> _loadProgramsForDay(DateTime day) async {
    setState(() {
      _isLoading = true;
      _programs = [];
    });

    final List<EpgProgram> parsed = [];
    final dayStart = DateTime(day.year, day.month, day.day, 0, 0);
    final dayEnd = dayStart.add(const Duration(days: 1));

    if (_xmlChannelId != null && XmltvCache.cachedXml != null) {
      final escapedId = RegExp.escape(_xmlChannelId!);
      final progMatches = RegExp(
        '<programme[^>]*start="([^"]+)"[^>]*stop="([^"]+)"[^>]*channel="$escapedId"[^>]*>[\\s\\S]*?<title[^>]*>([^<]+)</title>',
        caseSensitive: false,
      ).allMatches(XmltvCache.cachedXml!);

      for (final m in progMatches) {
        final st = _parseXmltvDate(m.group(1)!);
        final en = _parseXmltvDate(m.group(2)!);
        final title = m.group(3)!.trim();
        if (st != null && en != null) {
          final shiftedStart = st.add(Duration(minutes: _tzOffsetMinutes));
          final shiftedEnd = en.add(Duration(minutes: _tzOffsetMinutes));
          if (shiftedEnd.isAfter(dayStart) && shiftedStart.isBefore(dayEnd)) {
            parsed.add(
              EpgProgram(start: shiftedStart, end: shiftedEnd, title: title),
            );
          }
        }
      }
    }

    if (parsed.isEmpty && _channelSlug != null) {
      try {
        final dateStr =
            '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
        final url = 'https://programma-peredach.com$_channelSlug$dateStr/';
        final res = await http.get(
          Uri.parse(url),
          headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
        );

        if (res.statusCode == 200) {
          final html = utf8.decode(res.bodyBytes, allowMalformed: true);
          final items = RegExp(
            r'>(\d{2}:\d{2})<[\s\S]{1,400}?>([^<]{3,140})<',
          ).allMatches(html);

          final rawList = >[];
          for (final m in items) {
            final timePart = m.group(1)!;
            final titlePart = m.group(2)!.trim();
            if (titlePart.startsWith('http') ||
                titlePart.contains('{') ||
                titlePart == 'Меню' ||
                titlePart == 'Сейчас') {
              continue;
            }

            final parts = timePart.split(':');
            DateTime dt = DateTime(
              day.year,
              day.month,
              day.day,
              int.parse(parts[0]),
              int.parse(parts[1]),
            );
            if (rawList.isNotEmpty && dt.isBefore(rawList.last['start'])) {
              dt = dt.add(const Duration(days: 1));
            }
            dt = dt.add(Duration(minutes: _tzOffsetMinutes));
            rawList.add({'start': dt, 'title': titlePart});
          }

          for (int i = 0; i < rawList.length; i++) {
            final start = rawList[i]['start'] as DateTime;
            final end = (i + 1 < rawList.length)
                ? rawList[i + 1]['start'] as DateTime
                : start.add(const Duration(hours: 1));
            parsed.add(
              EpgProgram(
                start: start,
                end: end,
                title: rawList[i]['title'] as String,
              ),
            );
          }
        }
      } catch (_) {}
    }

    if (parsed.isEmpty) {
      for (int i = 0; i < 24; i++) {
        final h = (6 + i) % 24;
        final slotDate = h < 6 ? day.add(const Duration(days: 1)) : day;
        final start = DateTime(
          slotDate.year,
          slotDate.month,
          slotDate.day,
          h,
          0,
        );
        parsed.add(
          EpgProgram(
            start: start,
            end: start.add(const Duration(hours: 1)),
            title: 'Эфир ${h.toString().padLeft(2, '0')}:00',
          ),
        );
      }
    }

    if (mounted) {
      setState(() {
        _programs = parsed;
        _isLoading = false;
      });
    }
  }

  void _showChannelSettingsSheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                widget.channel.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ListTile(
              title: const Text('Время телепрограммы'),
              subtitle: Text('Текущий сдвиг: $_tzOffsetMinutes мин.'),
              onTap: () {
                Navigator.pop(ctx);
                _showEpgShiftDialog();
              },
            ),
            ListTile(
              title: const Text('Параметры архива'),
              subtitle: Text(
                'Тип: $_archiveMode • Глубина: $_archiveDays сут.',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _showArchiveParamsDialog();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showEpgShiftDialog() {
    final ctrl = TextEditingController(text: '$_tzOffsetMinutes');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Время телепрограммы'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Дополнительный сдвиг только для этого канала, в минутах. Плюс переносит начало позже.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              decoration: const InputDecoration(labelText: 'Сдвиг (мин)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              ctrl.text = '${_extractTimezoneOffset(widget.channel.name) * 60}';
            },
            child: const Text('АВТОМАТИЧЕСКИ'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ОТМЕНА'),
          ),
          FilledButton(
            onPressed: () async {
              final val = int.tryParse(ctrl.text.trim()) ?? 0;
              final prefs = await SharedPreferences.getInstance();
              await prefs.setInt('epg_shift_${widget.channel.name}', val);
              setState(() => _tzOffsetMinutes = val);
              if (ctx.mounted) Navigator.pop(ctx);
              _loadProgramsForDay(_days[_selectedDayIdx]);
            },
            child: const Text('СОХРАНИТЬ'),
          ),
        ],
      ),
    );
  }

  void _showArchiveParamsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Архив канала'),
        content: Text(
          'Тип: ${widget.channel.catchupType.isNotEmpty ? widget.channel.catchupType : _archiveMode}\nГлубина: $_archiveDays сут.',
          style: const TextStyle(fontSize: 15),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showManualArchiveParamsDialog();
            },
            child: const Text('ВРУЧНУЮ'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ЗАКРЫТЬ'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _runArchiveAutoCheck();
            },
            child: const Text('АВТОПРОВЕРКА'),
          ),
        ],
      ),
    );
  }

  Future<void> _runArchiveAutoCheck() async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Проверка архива на сервере...')),
    );

    final nowUtc = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final testStart = nowUtc - 3600;
    const offset = 3600;

    final tpl = _customArchiveTemplate.isNotEmpty
        ? _customArchiveTemplate
        : '?offset=-\${offset}&utcstart=\${timestamp}';

    final query = tpl
        .replaceAll('\${offset}', '$offset')
        .replaceAll('{offset}', '$offset')
        .replaceAll('\${timestamp}', '$testStart')
        .replaceAll('{timestamp}', '$testStart');

    final sep = widget.channel.url.contains('?') ? '&' : '?';
    final cleanQuery =
        query.startsWith('?') || query.startsWith('&') ? query.substring(1) : query;
    final testUrl = '${widget.channel.url}$sep$cleanQuery';

    try {
      final res = await http
          .get(
            Uri.parse(testUrl),
            headers: {
              'User-Agent': widget.channel.userAgent.isNotEmpty
                  ? widget.channel.userAgent
                  : 'Mozilla/5.0 (Linux; Android 13)',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (!mounted) return;
      if (res.statusCode == 200 &&
          (res.body.contains('.ts') || res.body.contains('.m3u8'))) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Архив работает! Поток найден (HTTP 200)'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Ответ сервера: код ${res.statusCode}. Проверьте шаблон вручную.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка проверки: $e')),
        );
      }
    }
  }

  void _showManualArchiveParamsDialog() {
    final modes = [
      'Из плейлиста',
      'По шаблону (default)',
      'Дополнить URL (append)',
      'Timeshift (shift)',
      'Flussonic',
      'Xtream Codes',
    ];
    String selectedMode =
        modes.contains(_archiveMode) ? _archiveMode : modes.first;
    final tplCtrl = TextEditingController(text: _customArchiveTemplate);
    final daysCtrl = TextEditingController(text: '$_archiveDays');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Параметры архива'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: selectedMode,
                isExpanded: true,
                items: modes
                    .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                    .toList(),
                onChanged: (v) => setDlgState(() => selectedMode = v!),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: tplCtrl,
                decoration: const InputDecoration(labelText: 'Шаблон ссылки'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: daysCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Глубина архива (суток)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('ОТМЕНА'),
            ),
            FilledButton(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                final key = widget.channel.name;
                final d = int.tryParse(daysCtrl.text.trim()) ?? 3;
                await prefs.setString('arch_mode_$key', selectedMode);
                await prefs.setString('arch_tpl_$key', tplCtrl.text.trim());
                await prefs.setInt('arch_days_$key', d);
                setState(() {
                  _archiveMode = selectedMode;
                  _customArchiveTemplate = tplCtrl.text.trim();
                  _archiveDays = d;
                });
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('СОХРАНИТЬ'),
            ),
          ],
        ),
      ),
    );
  }

  void _showCustomIntervalDialog() {
    final day = _days[_selectedDayIdx];
    TimeOfDay startTime = const TimeOfDay(hour: 22, minute: 0);
    TimeOfDay endTime = const TimeOfDay(hour: 23, minute: 0);
    final titleCtrl = TextEditingController(text: widget.channel.name);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Скачать по интервалу'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Название файла'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: startTime,
                        );
                        if (t != null) setDlg(() => startTime = t);
                      },
                      child: Text('С: ${startTime.format(ctx)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: endTime,
                        );
                        if (t != null) setDlg(() => endTime = t);
                      },
                      child: Text('До: ${endTime.format(ctx)}'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('ОТМЕНА'),
            ),
            FilledButton(
              onPressed: () {
                final st = DateTime(
                  day.year,
                  day.month,
                  day.day,
                  startTime.hour,
                  startTime.minute,
                );
                var en = DateTime(
                  day.year,
                  day.month,
                  day.day,
                  endTime.hour,
                  endTime.minute,
                );
                if (en.isBefore(st) || en.isAtSameMomentAs(st)) {
                  en = en.add(const Duration(days: 1));
                }
                Navigator.pop(ctx);
                widget.onDownloadArchive(
                  widget.channel,
                  st,
                  en,
                  titleCtrl.text.trim(),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Загрузка по интервалу запущена'),
                  ),
                );
              },
              child: const Text('СКАЧАТЬ'),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDateSelector(DateTime d) {
    final wd = _weekdays[d.weekday - 1];
    final m = _months[d.month - 1];
    return '$wd, ${d.day} $m';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final currentDay = _days[_selectedDayIdx];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Телегид'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Параметры канала',
            onPressed: _showChannelSettingsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: widget.channel.logo.isNotEmpty
                      ? Image.network(
                          widget.channel.logo,
                          fit: BoxFit.contain,
                          errorBuilder: (c, e, s) =>
                              const Icon(Icons.tv, color: Colors.black),
                        )
                      : const Icon(Icons.tv, color: Colors.black),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.channel.group.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.grey,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        widget.channel.name,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: widget.onPlayLive,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Эфир'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: () {
                      final pastProg =
                          _programs.where((p) => p.end.isBefore(now)).toList();
                      if (pastProg.isNotEmpty) {
                        final last = pastProg.last;
                        widget.onDownloadArchive(
                          widget.channel,
                          last.start,
                          last.end,
                          last.title,
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Запись «${last.title}» запущена'),
                          ),
                        );
                      } else {
                        _showCustomIntervalDialog();
                      }
                    },
                    child: const Text('Запись'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: _showCustomIntervalDialog,
                    child: const Text('Интервал'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _selectedDayIdx > 0
                    ? () {
                        setState(() => _selectedDayIdx--);
                        _loadProgramsForDay(_days[_selectedDayIdx]);
                      }
                    : null,
              ),
              Text(
                _formatDateSelector(currentDay),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _selectedDayIdx < _days.length - 1
                    ? () {
                        setState(() => _selectedDayIdx++);
                        _loadProgramsForDay(_days[_selectedDayIdx]);
                      }
                    : null,
              ),
            ],
          ),
          const Divider(height: 1),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView.separated(
                    itemCount: _programs.length,
                    separatorBuilder: (context, index) =>
                        const Divider(height: 1),
                    itemBuilder: (ctx, i) {
                      final prog = _programs[i];
                      final isPast = prog.start.isBefore(now);
                      final isCurrent =
                          now.isAfter(prog.start) && now.isBefore(prog.end);
                      final timeStr =
                          '${prog.start.hour.toString().padLeft(2, '0')}:${prog.start.minute.toString().padLeft(2, '0')}';
                      final mins = prog.end.difference(prog.start).inMinutes;

                      return Container(
                        color: isCurrent
                            ? Theme.of(context)
                                .colorScheme
                                .primaryContainer
                                .withOpacity(0.25)
                            : null,
                        child: ListTile(
                          leading: Text(
                            timeStr,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey,
                            ),
                          ),
                          title: Text(
                            prog.title,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          subtitle: Text(
                            isCurrent
                                ? '$mins мин • В эфире'
                                : (isPast
                                    ? '$mins мин'
                                    : '$mins мин • Позже'),
                            style: TextStyle(
                              fontSize: 12,
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.grey,
                            ),
                          ),
                          trailing: isPast
                              ? IconButton(
                                  icon: const Icon(Icons.download_outlined),
                                  onPressed: () {
                                    widget.onDownloadArchive(
                                      widget.channel,
                                      prog.start,
                                      prog.end,
                                      prog.title,
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Загрузка «${prog.title}» запущена',
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : const Icon(
                                  Icons.chevron_right,
                                  color: Colors.grey,
                                ),
                          onTap: () {
                            if (isPast) {
                              widget.onPlayArchive(
                                widget.channel,
                                prog.start,
                                prog.end,
                                prog.title,
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Передача ещё не началась'),
                                ),
                              );
                            }
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
