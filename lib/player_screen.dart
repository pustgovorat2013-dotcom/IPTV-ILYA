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
  bool _hwPlus = false;
  BoxFit _videoFit = BoxFit.contain;
  Timer? _sleepTimer;
  int? _sleepMinutesLeft;
  bool _isRecording = false;
  String? _errorText;
  bool _isBuffering = true;

  @override
  void initState() {
    super.initState();
    _currentChannel = widget.channel;
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
      ),
    );
    _controller = VideoController(
      _player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: false,
      ),
    );

    _player.stream.error.listen((err) {
      if (mounted) {
        setState(() => _errorText = err);
      }
    });

    _player.stream.buffering.listen((buf) {
      if (mounted) {
        setState(() => _isBuffering = buf);
      }
    });

    _playChannel(_currentChannel);
  }

  void _playChannel(Channel ch) {
    setState(() {
      _currentChannel = ch;
      _errorText = null;
      _isBuffering = true;
    });
    _player.open(
      Media(
        ch.url,
        httpHeaders: const {
          'User-Agent': 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36',
        },
      ),
      play: true,
    );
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
    TimeOfDay startTime = TimeOfDay.fromDateTime(DateTime.now().subtract(const Duration(hours: 1)));
    TimeOfDay endTime = TimeOfDay.now();
    final titleController = TextEditingController(text: _currentChannel.name);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Скачать архив'),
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
                      child: Text('С: ${startTime.format(ctx)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(context: ctx, initialTime: endTime);
                        if (t != null) setDialogState(() => endTime = t);
                      },
                      child: Text('До: ${endTime.format(ctx)}'),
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
                  const SnackBar(content: Text('Скачивание запущено (см. вкладку Загрузки)')),
                );
              },
              child: const Text('СКАЧАТЬ'),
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

  void _showChannelsQuickSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      builder: (ctx) => ListView.builder(
        itemCount: widget.allChannels.length,
        itemBuilder: (c, i) {
          final item = widget.allChannels[i];
          return ListTile(
            title: Text(item.name, style: const TextStyle(color: Colors.white)),
            trailing: item.url == _currentChannel.url
                ? const Icon(Icons.play_arrow, color: Colors.lightBlueAccent)
                : null,
            onTap: () {
              Navigator.pop(ctx);
              _playChannel(item);
            },
          );
        },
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
    final now = TimeOfDay.now();
    final nextHour = TimeOfDay(hour: (now.hour + 1) % 24, minute: 0);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: Video(
              controller: _controller,
              fit: _videoFit,
              controls: NoVideoControls,
            ),
          ),
          if (_isBuffering && _errorText == null)
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
          if (_errorText != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, color: Colors.redAccent, size: 48),
                    const SizedBox(height: 12),
                    Text(
                      'Ошибка потока:\n$_errorText\n\nСсылка: ${_currentChannel.url}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => _playChannel(_currentChannel),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              ),
            ),
          if (_isLocked)
            Positioned(
              top: 40,
              left: 16,
              child: IconButton(
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.lock_open, color: Colors.white),
                onPressed: () => setState(() => _isLocked = false),
              ),
            )
          else ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  color: Colors.black54,
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Text(
                          _currentChannel.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _hwPlus = !_hwPlus);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(_hwPlus ? 'Декодер: HW+' : 'Декодер: SW (Программный)')),
                          );
                        },
                        child: Text(
                          _hwPlus ? 'HW+' : 'SW',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.closed_caption_outlined, color: Colors.white),
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Аудиодорожки и субтитры: Авто')),
                          );
                        },
                      ),
                      IconButton(
                        icon: Icon(
                          _currentChannel.isFavorite ? Icons.star : Icons.star_border,
                          color: _currentChannel.isFavorite ? Colors.amber : Colors.white,
                        ),
                        onPressed: () => setState(() => _currentChannel.isFavorite = !_currentChannel.isFavorite),
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: Colors.white),
                        color: const Color(0xFF2B2B2B),
                        onSelected: (value) {
                          if (value == 'lock') setState(() => _isLocked = true);
                          if (value == 'sleep') _showSleepDialog();
                          if (value == 'archive') _showArchiveIntervalDialog();
                          if (value == 'record') {
                            setState(() => _isRecording = !_isRecording);
                            _showArchiveIntervalDialog();
                          }
                        },
                        itemBuilder: (ctx) => [
                          const PopupMenuItem(
                            value: 'lock',
                            child: Text('Блокировка экрана', style: TextStyle(color: Colors.white)),
                          ),
                          PopupMenuItem(
                            value: 'sleep',
                            child: Text(
                              _sleepMinutesLeft != null ? 'Таймер сна ($_sleepMinutesLeft мин)' : 'Таймер сна',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'archive',
                            child: Text('Скачать архив по времени', style: TextStyle(color: Colors.white)),
                          ),
                          PopupMenuItem(
                            value: 'record',
                            child: Text(
                              _isRecording ? 'Остановить запись' : 'Начать запись',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  color: Colors.black54,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            '${now.hour.toString().padLeft(2, '0')}:00',
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 2,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                              ),
                              child: Slider(
                                value: now.minute / 60.0,
                                activeColor: Colors.lightBlueAccent,
                                inactiveColor: Colors.white24,
                                onChanged: (_) {},
                              ),
                            ),
                          ),
                          Text(
                            '${nextHour.hour.toString().padLeft(2, '0')}:00',
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.playlist_play, color: Colors.white, size: 28),
                            onPressed: _showChannelsQuickSheet,
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_previous, color: Colors.white, size: 30),
onPressed: () => _switchChannel(-1),
),
IconButton(
icon: const Icon(Icons.pause, color: Colors.white, size: 34),
onPressed: () => _player.playOrPause(),
),
IconButton(
icon: const Icon(Icons.skip_next, color: Colors.white, size: 30),
onPressed: () => _switchChannel(1),
),
IconButton(
icon: const Icon(Icons.crop_free, color: Colors.white, size: 26),
onPressed: () {
setState(() {
_videoFit = _videoFit == BoxFit.contain ? BoxFit.cover : BoxFit.contain;
});
},
),
],
),
],
),
),
),
),
],
],
),
);
}
}
