import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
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

class ChannelScheduleScreen extends StatefulWidget {
  final Channel channel;
  final Function(Channel, DateTime, DateTime) onPlayArchive;
  final Function(Channel, DateTime, DateTime, String) onDownloadArchive;

  const ChannelScheduleScreen({
    super.key,
    required this.channel,
    required this.onPlayArchive,
    required this.onDownloadArchive,
  });

  @override
  State<ChannelScheduleScreen> createState() => _ChannelScheduleScreenState();
}

class _ChannelScheduleScreenState extends State<ChannelScheduleScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late List<DateTime> _days;
  int _tzOffsetHours = 0;
  String? _channelSlug;
  bool _isLoading = true;
  List<EpgProgram> _programs = [];

  final List<String> _weekdays = ['ПН', 'ВТ', 'СР', 'ЧТ', 'ПТ', 'СБ', 'ВС'];
  final List<String> _months = [
    'ЯНВАРЯ', 'ФЕВРАЛЯ', 'МАРТА', 'АПРЕЛЯ', 'МАЯ', 'ИЮНЯ',
    'ИЮЛЯ', 'АВГУСТА', 'СЕНТЯБРЯ', 'ОКТЯБРЯ', 'НОЯБРЯ', 'ДЕКАБРЯ'
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _days = List.generate(7, (i) => today.subtract(Duration(days: 6 - i)));
    _tabController = TabController(length: _days.length, vsync: this, initialIndex: 6);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        _loadProgramsForDay(_days[_tabController.index]);
      }
    });

    _tzOffsetHours = _extractTimezoneOffset(widget.channel.name);
    _initChannelAndLoad();
  }

  int _extractTimezoneOffset(String name) {
    final match = RegExp(r'\(([+-]\d+)\)').firstMatch(name);
    if (match != null) {
      return int.tryParse(match.group(1)!) ?? 0;
    }
    return 0;
  }

  String _cleanChannelName(String name) {
    return name
        .replaceAll(RegExp(r'\([^)]*\)'), '')
        .replaceAll(RegExp(r'\b(HD|FHD|4K|SD|50fps)\b', caseSensitive: false), '')
        .trim()
        .toLowerCase();
  }

  Future<void> _initChannelAndLoad() async {
    setState(() => _isLoading = true);
    try {
      final cleanName = _cleanChannelName(widget.channel.name);
      final res = await http.get(
        Uri.parse('https://programma-peredach.com/'),
        headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
      );
      if (res.statusCode == 200) {
        final html = utf8.decode(res.bodyBytes, allowMalformed: true);
        final linkMatches = RegExp(
          r'href="(/[a-z0-9-]+/)"[^>]*>(?:<img[^>]*>)?\s*([^<]+)<',
          caseSensitive: false,
        ).allMatches(html);

        for (final m in linkMatches) {
          final slug = m.group(1) ?? '';
          final title = (m.group(2) ?? '').trim().toLowerCase();
          if (title.isNotEmpty &&
              (title == cleanName || title.contains(cleanName) || cleanName.contains(title))) {
            _channelSlug = slug;
            break;
          }
        }
      }
    } catch (_) {}

    await _loadProgramsForDay(_days[_tabController.index]);
  }
    Future<void> _loadProgramsForDay(DateTime day) async {
    setState(() {
      _isLoading = true;
      _programs = [];
    });

    final List<EpgProgram> parsed = [];
    if (_channelSlug != null) {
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
            r'>(\d{2}:\d{2})<[\s\S]{1,400}?>([^<]{3,120})<',
          ).allMatches(html);

          final rawList = <Map<String, dynamic>>[];
          for (final m in items) {
            final timePart = m.group(1)!;
            final titlePart = m.group(2)!.trim();
            if (titlePart.startsWith('http') || titlePart.contains('{')) continue;

            final parts = timePart.split(':');
            final h = int.parse(parts[0]);
            final min = int.parse(parts[1]);

            DateTime dt = DateTime(day.year, day.month, day.day, h, min);
            if (rawList.isNotEmpty && dt.isBefore(rawList.last['start'])) {
              dt = dt.add(const Duration(days: 1));
            }
            dt = dt.add(Duration(hours: _tzOffsetHours));

            rawList.add({'start': dt, 'title': titlePart});
          }

          for (int i = 0; i < rawList.length; i++) {
            final start = rawList[i]['start'] as DateTime;
            final end = (i + 1 < rawList.length)
                ? rawList[i + 1]['start'] as DateTime
                : start.add(const Duration(hours: 1));
            parsed.add(EpgProgram(
              start: start,
              end: end,
              title: rawList[i]['title'] as String,
            ));
          }
        }
      } catch (_) {}
    }

    if (parsed.isEmpty) {
      for (int i = 0; i < 24; i++) {
        final h = (6 + i) % 24;
        final slotDate = h < 6 ? day.add(const Duration(days: 1)) : day;
        final start = DateTime(slotDate.year, slotDate.month, slotDate.day, h, 0);
        parsed.add(EpgProgram(
          start: start,
          end: start.add(const Duration(hours: 1)),
          title: 'Нет данных',
        ));
      }
    }

    if (mounted) {
      setState(() {
        _programs = parsed;
        _isLoading = false;
      });
    }
  }

  String _formatDayTab(DateTime d) {
    final wd = _weekdays[d.weekday - 1];
    final m = _months[d.month - 1];
    return '$wd, ${d.day} $m';
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final tzLabel = _tzOffsetHours == 0
        ? 'МСК'
        : (_tzOffsetHours > 0 ? 'МСК+$_tzOffsetHours' : 'МСК$_tzOffsetHours');

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.channel.name, style: const TextStyle(fontSize: 18)),
            Text(
              'Телепрограмма • Часовой пояс: $tzLabel',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: _days.map((d) => Tab(text: _formatDayTab(d))).toList(),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              itemCount: _programs.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (ctx, i) {
                final prog = _programs[i];
                final isPast = prog.start.isBefore(now);
                final isCurrent = now.isAfter(prog.start) && now.isBefore(prog.end);
                final timeStr =
                    '${prog.start.hour.toString().padLeft(2, '0')}:${prog.start.minute.toString().padLeft(2, '0')}';

                final totalMins = prog.end.difference(prog.start).inMinutes;
                final passedMins = now.difference(prog.start).inMinutes;
                final progress = totalMins > 0 ? (passedMins / totalMins).clamp(0.0, 1.0) : 0.0;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      title: Row(
                        children: [
                          Text(
                            timeStr,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isCurrent ? Colors.lightBlueAccent : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              prog.title,
                              style: TextStyle(
                                color: isPast ? null : Colors.grey,
                              ),
                            ),
                          ),
                        ],
                      ),
                      trailing: isPast
                          ? IconButton(
                              icon: const Icon(Icons.download_outlined),
                              tooltip: 'Скачать эту передачу',
                              onPressed: () {
                                widget.onDownloadArchive(
                                  widget.channel,
                                  prog.start,
                                  prog.end,
                                  '${prog.title} ($timeStr)',
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Загрузка «${prog.title}» запущена')),
                                );
                              },
                            )
                          : null,
                      onTap: () {
                        if (isPast) {
                          widget.onPlayArchive(widget.channel, prog.start, prog.end);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Эта передача ещё не началась')),
                          );
                        }
                      },
                    ),
                    if (isCurrent)
                      LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                      ),
                  ],
                );
              },
            ),
    );
  }
}
