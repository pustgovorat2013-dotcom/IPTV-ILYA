import 'dart:convert';
import 'dart:io';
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
        final res = await http.get(
          Uri.parse(url),
          headers: {'User-Agent': 'Mozilla/5.0 (Linux; Android 13)'},
        ).timeout(const Duration(seconds: 15));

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
  final Function(Channel, DateTime, DateTime) onPlayArchive;
  final Function(Channel, DateTime, DateTime, String) onDownloadArchive;

  const ChannelScheduleScreen({
    super.key,
    required this.channel,
    required this.xmltvUrl,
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
  String? _xmlChannelId;
  bool _isLoading = true;
  String _epgSourceLabel = '';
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
    _initAndLoad();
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
        .replaceAll(RegExp(r'\b(HD|FHD|4K|SD|50fps|Orig)\b', caseSensitive: false), '')
        .trim()
        .toLowerCase();
  }

  DateTime? _parseXmltvDate(String raw) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-]\d{4}))?').firstMatch(raw.trim());
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final h = int.parse(m.group(4)!);
    final mi = int.parse(m.group(5)!);
    final s = int.parse(m.group(6)!);

    var utc = DateTime.utc(y, mo, d, h, mi, s);
    final tz = m.group(7);
    if (tz != null && tz.length == 5) {
      final sign = tz.startsWith('-') ? -1 : 1;
      final tzh = int.parse(tz.substring(1, 3));
      final tzm = int.parse(tz.substring(3, 5));
      utc = utc.subtract(Duration(hours: sign * tzh, minutes: sign * tzm));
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
            if (dName == cleanName || dName.contains(cleanName) || cleanName.contains(dName)) {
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

    await _loadProgramsForDay(_days[_tabController.index]);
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
      _epgSourceLabel = 'XMLTV';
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
          final shiftedStart = st.add(Duration(hours: _tzOffsetHours));
          final shiftedEnd = en.add(Duration(hours: _tzOffsetHours));
          if (shiftedEnd.isAfter(dayStart) && shiftedStart.isBefore(dayEnd)) {
            parsed.add(EpgProgram(
              start: shiftedStart,
              end: shiftedEnd,
              title: title,
            ));
          }
        }
      }
    }

    if (parsed.isEmpty && _channelSlug != null) {
      _epgSourceLabel = 'programma-peredach.com';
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

          final rawList = <Map<String, dynamic>>[];
          for (final m in items) {
            final timePart = m.group(1)!;
            final titlePart = m.group(2)!.trim();
            if (titlePart.startsWith('http') ||
                titlePart.contains('{') ||
                titlePart == 'Меню' ||
                titlePart == 'Сейчас') continue;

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
      _epgSourceLabel = 'Почасовой архив';
      for (int i = 0; i < 24; i++) {
        final h = (6 + i) % 24;
        final slotDate = h < 6 ? day.add(const Duration(days: 1)) : day;
        final start = DateTime(slotDate.year, slotDate.month, slotDate.day, h, 0);
        parsed.add(EpgProgram(
          start: start,
          end: start.add(const Duration(hours: 1)),
          title: 'Архив за ${h.toString().padLeft(2, '0')}:00',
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
              '$_epgSourceLabel • Пояс: $tzLabel',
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
                                  prog.title,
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
