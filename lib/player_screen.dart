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
  final VoidCallback? onFavoriteToggled;

  const PlayerScreen({
    super.key,
    required this.channel,
    required this.allChannels,
    required this.onStartArchiveDownload,
    this.onFavoriteToggled,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late Player _player;
  late VideoController _controller;
  late Channel _currentChannel;
  bool _isLocked = false;
  bool _hwPlus = true;
  BoxFit _videoFit = BoxFit.contain;
  Timer? _sleepTimer;
  int? _sleepMinutesLeft;
  String? _errorText;
  bool _isBuffering = true;
  bool _isPlaying = true;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  StreamSubscription? _errSub;
  StreamSubscription? _bufSub;
  StreamSubscription? _posSub;
  StreamSubscription? _durSub;
  StreamSubscription? _playSub;

  @override
  void initState() {
    super.initState();
    _currentChannel = widget.channel;
    _initPlayer(useHw: true);
    _playChannel(_currentChannel);
  }

  void _initPlayer({required bool useHw}) {
    _errSub?.cancel();
    _bufSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();

    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
      ),
    );
    _controller = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: useHw,
      ),
    );

    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        platform.setProperty('force-seekable', 'yes');
      }
    } catch (_) {}

    _errSub = _player.stream.error.listen((err) {
      if (mounted && err.isNotEmpty) setState(() => _errorText = err);
    });
    _bufSub = _player.stream.buffering.listen((buf) {
      if (mounted) setState(() => _isBuffering = buf);
    });
    _posSub = _player.stream.position.listen((pos) {
      if (mounted) setState(() => _position = pos);
    });
    _durSub = _player.stream.duration.listen((dur) {
      if (mounted) setState(() => _duration = dur);
    });
    _playSub = _player.stream.playing.listen((playing) {
      if (mounted) setState(() => _isPlaying = playing);
    });
  }

  void _playChannel(Channel ch) {
    setState(() {
      _currentChannel = ch;
      _errorText = null;
      _isBuffering = true;
      _isPlaying = true;
      _position = Duration.zero;
      _duration = Duration.zero;
    });

    final isLocalFile = ch.url.startsWith('/');
    if (isLocalFile) {
      _player.open(Media(ch.url), play: true);
    } else {
      final ua = ch.userAgent.isNotEmpty
          ? ch.userAgent
          : 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0.0.0 Mobile Safari/537.36';
      _player.open(
        Media(
          ch.url,
          httpHeaders: {
            'User-Agent': ua,
          },
        ),
        play: true,
      );
    }
  }

  void _switchChannel(int delta) {
    if (widget.allChannels.isEmpty) return;
    final idx =
        widget.allChannels.indexWhere((c) => c.url == _currentChannel.url);
    if (idx == -1) return;
    final nextIdx =
        (idx + delta + widget.allChannels.length) % widget.allChannels.length;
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

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void _showArchiveIntervalDialog() {
    DateTime selectedDate = DateTime.now();
    TimeOfDay startTime = TimeOfDay.fromDateTime(
      DateTime.now().subtract(const Duration(hours: 1)),
    );
    TimeOfDay endTime = TimeOfDay.now();
    final titleController = TextEditingController(text: _currentChannel.name);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Скачать архив в Галерею (.mp4)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Название файла'),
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
                  if (picked != null) {
                    setDialogState(() => selectedDate = picked);
                  }
                },
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: startTime,
                        );
                        if (t != null) setDialogState(() => startTime = t);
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
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('ОТМЕНА'),
            ),
            FilledButton(
              onPressed: () {
                final start = DateTime(
                  selectedDate.year,
                  selectedDate.month,
                  selectedDate.day,
                  startTime.hour,
                  startTime.minute,
                );
                final end = DateTime(
                  selectedDate.year,
                  selectedDate.month,
                  selectedDate.day,
                  endTime.hour,
                  endTime.minute,
                );
                Navigator.pop(ctx);
                widget.onStartArchiveDownload(
                  _currentChannel,
                  start,
                  end,
                  titleController.text,
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Скачивание запущено (см. вкладку Загрузки)'),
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
    if (widget.allChannels.isEmpty) return;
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
    _errSub?.cancel();
    _bufSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _player.dispose();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasDuration = _duration.inSeconds > 0;
    final maxSecs = hasDuration ? _duration.inSeconds.toDouble() : 1.0;
    final curSecs = hasDuration
        ? _position.inSeconds.toDouble().clamp(0.0, maxSecs)
        : 0.0;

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
                    const Icon(
                      Icons.error_outline,
                      color: Colors.redAccent,
                      size: 48,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Ошибка потока:\n$_errorText',
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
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
                        onPressed: () async {
                          final nextHw = !_hwPlus;
                          await _player.dispose();
                          if (!mounted) return;
                          setState(() => _hwPlus = nextHw);
                          _initPlayer(useHw: nextHw);
                          _playChannel(_currentChannel);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  nextHw ? 'Декодер: HW+' : 'Декодер: SW',
                                ),
                              ),
                            );
                          }
                        },
                        child: Text(
                          _hwPlus ? 'HW+' : 'SW',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _currentChannel.isFavorite
                              ? Icons.star
                              : Icons.star_border,
                          color: _currentChannel.isFavorite
                              ? Colors.amber
                              : Colors.white,
                        ),
                        onPressed: () {
                          setState(
                            () => _currentChannel.isFavorite =
                                !_currentChannel.isFavorite,
                          );
                          widget.onFavoriteToggled?.call();
                        },
                      ),
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: Colors.white),
                        color: const Color(0xFF2B2B2B),
                        onSelected: (value) {
                          if (value == 'lock') setState(() => _isLocked = true);
                          if (value == 'sleep') _showSleepDialog();
                          if (value == 'archive') _showArchiveIntervalDialog();
                        },
                        itemBuilder: (ctx) => [
                          const PopupMenuItem(
                            value: 'lock',
                            child: Text(
                              'Блокировка экрана',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'sleep',
                            child: Text(
                              _sleepMinutesLeft != null
                                  ? 'Таймер сна ($_sleepMinutesLeft мин)'
                                  : 'Таймер сна',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'archive',
                            child: Text(
                              'Скачать архив по времени',
                              style: TextStyle(color: Colors.white),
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
                            _formatDuration(_position),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                              ),
                              child: Slider(
                                value: curSecs,
                                min: 0.0,
                                max: maxSecs,
                                activeColor: Colors.lightBlueAccent,
                                inactiveColor: Colors.white24,
                                onChanged: hasDuration
                                    ? (val) => _player.seek(
                                          Duration(seconds: val.toInt()),
                                        )
                                    : null,
                              ),
                            ),
                          ),
                          Text(
                            hasDuration
                                ? _formatDuration(_duration)
                                : 'LIVE',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.playlist_play,
                              color: Colors.white,
                              size: 28,
                            ),
                            onPressed: _showChannelsQuickSheet,
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_previous,
                              color: Colors.white,
                              size: 28,
                            ),
                            onPressed: () => _switchChannel(-1),
                          ),
                          IconButton(
                            icon: Icon(
                              _isPlaying ? Icons.pause : Icons.play_arrow,
                              color: Colors.white,
                              size: 34,
                            ),
                            onPressed: () => _player.playOrPause(),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.skip_next,
                              color: Colors.white,
                              size: 28,
                            ),
                            onPressed: () => _switchChannel(1),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.crop_free,
                              color: Colors.white,
                              size: 26,
                            ),
                            onPressed: () {
                              setState(() {
                                _videoFit = _videoFit == BoxFit.contain
                                    ? BoxFit.cover
                                    : BoxFit.contain;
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
