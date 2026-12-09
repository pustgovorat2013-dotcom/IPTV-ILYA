import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'models.dart';

class PlayerScreen extends StatefulWidget {
  final Channel channel;
  final List<Channel> allChannels;
  final Function(Channel, DateTime, DateTime, String) onStartArchiveDownload;

  const PlayerScreen({
    super.key,
    required this.channel,
    required this.allChannels,
    required this.onStartArchiveDownload,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;
  late Channel _currentChannel;
  bool _isLocked = false;
  BoxFit _videoFit = BoxFit.contain;
  Timer? _sleepTimer;
  int? _sleepMinutesLeft;

  @override
  void initState() {
    super.initState();
    _currentChannel = widget.channel;
    _player = Player();
    _controller = VideoController(_player);
    _playChannel(_currentChannel);
  }

  void _playChannel(Channel ch) {
    setState(() => _currentChannel = ch);
    _player.open(Media(ch.url));
  }

  void _switchChannel(int delta) {
    final idx = widget.allChannels.indexWhere((c) => c.url == _currentChannel.url);
    if (idx == -1) return;
    final nextIdx = (idx + delta + widget.allChannels.length) % widget.allChannels.length;
    _playChannel(widget.allChannels[nextIdx]);
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes == 0) {
      setState(() => _sleepMinutesLeft = null);
      return;
    }
    setState(() => _sleepMinutesLeft = minutes);
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  void _showArchiveIntervalDialog() {
    DateTime selectedDate = DateTime.now();
    TimeOfDay startTime = const TimeOfDay(hour: 12, minute: 0);
    TimeOfDay endTime = const TimeOfDay(hour: 13, minute: 0);
    final titleController = TextEditingController(text: _currentChannel.name);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Интервал архива'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Название передачи'),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Дата эфира'),
                trailing: Text(
                  '${selectedDate.day.toString().padLeft(2, '0')}.${selectedDate.month.toString().padLeft(2, '0')}.${selectedDate.year}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: selectedDate,
                    firstDate: DateTime.now().subtract(const Duration(days: 14)),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) setDialogState(() => selectedDate = picked);
                },
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(context: ctx, initialTime: startTime);
                        if (t != null) setDialogState(() => startTime = t);
                      },
                      child: Text('Начало: ${startTime.format(ctx)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(context: ctx, initialTime: endTime);
                        if (t != null) setDialogState(() => endTime = t);
                      },
                      child: Text('Конец: ${endTime.format(ctx)}'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ОТМЕНА')),
            FilledButton(
              onPressed: () {
                final start = DateTime(selectedDate.year, selectedDate.month, selectedDate.day, startTime.hour, startTime.minute);
                final end = DateTime(selectedDate.year, selectedDate.month, selectedDate.day, endTime.hour, endTime.minute);
                Navigator.pop(ctx);
                widget.onStartArchiveDownload(_currentChannel, start, end, titleController.text);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Добавлено в очередь загрузок')),
                );
              },
              child: const Text('СКАЧАТЬ'),
            ),
          ],
        ),
      ),
    );
  }
  void _openExtendedMenu() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.download_for_offline),
              title: const Text('Скачать архив по интервалу'),
              subtitle: const Text('Задать дату и время начала/конца'),
              onTap: () {
                Navigator.pop(ctx);
                _showArchiveIntervalDialog();
              },
            ),
            ListTile(
              leading: const Icon(Icons.lock),
              title: const Text('Блокировка экрана'),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _isLocked = true);
              },
            ),
            ListTile(
              leading: const Icon(Icons.aspect_ratio),
              title: const Text('Соотношение сторон'),
              subtitle: Text(_videoFit == BoxFit.contain ? 'Вписать в экран' : 'Растянуть'),
              onTap: () {
                setState(() {
                  _videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain;
                });
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.bedtime),
              title: const Text('Таймер сна'),
              subtitle: Text(_sleepMinutesLeft != null ? 'Осталось $_sleepMinutesLeft мин.' : 'Выключен'),
              onTap: () {
                Navigator.pop(ctx);
                _showSleepDialog();
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSleepDialog() {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Таймер сна'),
        children: [0, 15, 30, 45, 60].map((m) {
          return SimpleDialogOption(
            onPressed: () {
              _setSleepTimer(m);
              Navigator.pop(ctx);
            },
            child: Text(m == 0 ? 'Отключить' : 'Через $m минут'),
          );
        }).toList(),
      ),
    );
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _player.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Center(
            child: Video(
              controller: _controller,
              fit: _videoFit,
            ),
          ),
          if (_isLocked)
            Positioned(
              top: 40,
              left: 20,
              child: FilledButton.icon(
                onPressed: () => setState(() => _isLocked = false),
                icon: const Icon(Icons.lock_open),
                label: const Text('Разблокировать'),
              ),
            )
          else ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
                title: Text(_currentChannel.name, overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    icon: const Icon(Icons.tune),
                    tooltip: 'Меню канала',
                    onPressed: _openExtendedMenu,
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 24,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.skip_previous, color: Colors.white, size: 30),
                      onPressed: () => _switchChannel(-1),
                    ),
                    IconButton(
                      icon: const Icon(Icons.pause_circle_filled, color: Colors.white, size: 34),
                      onPressed: () => _player.playOrPause(),
                    ),
                    IconButton(
                      icon: const Icon(Icons.skip_next, color: Colors.white, size: 30),
                      onPressed: () => _switchChannel(1),
                    ),
                    IconButton(
                      icon: const Icon(Icons.download, color: Colors.white, size: 28),
                      onPressed: _showArchiveIntervalDialog,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
