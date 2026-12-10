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

class RegionalEpgPreset {
  final String id;
  final String label;
  final int defaultShiftMinutes;
  final List<String> cityKeywords;

  const RegionalEpgPreset({
    required this.id,
    required this.label,
    required this.defaultShiftMinutes,
    this.cityKeywords = const [],
  });
}

const List<RegionalEpgPreset> kRegionalEpgPresets = [
  RegionalEpgPreset(
    id: 'auto',
    label: 'Авто (по каналу и поясу)',
    defaultShiftMinutes: 0,
  ),
  RegionalEpgPreset(
    id: 'moscow',
    label: 'Москва / Федеральное (+0 ч)',
    defaultShiftMinutes: 0,
    cityKeywords: ['москва', 'мск'],
  ),
  RegionalEpgPreset(
    id: 'plus2',
    label: 'Екатеринбург / Урал (+2 ч)',
    defaultShiftMinutes: 120,
    cityKeywords: ['екатеринбург', 'урал', '+2'],
  ),
  RegionalEpgPreset(
    id: 'plus4',
    label: 'Красноярск / Новосибирск (+4 ч)',
    defaultShiftMinutes: 240,
    cityKeywords: ['красноярск', 'новосибирск', '+4'],
  ),
  RegionalEpgPreset(
    id: 'plus7',
    label: 'Иркутск / Чита / Якутск (+7 ч)',
    defaultShiftMinutes: 420,
    cityKeywords: ['иркутск', 'чита', 'якутск', '+7'],
  ),
  RegionalEpgPreset(
    id: 'plus9',
    label: 'Владивосток / Дальний Восток (+9 ч)',
    defaultShiftMinutes: 540,
    cityKeywords: ['владивосток', 'хабаровск', 'дв', '+9'],
  ),
  RegionalEpgPreset(
    id: 'custom_xml',
    label: 'Свой региональный XMLTV URL',
    defaultShiftMinutes: 0,
  ),
];

class XmltvCache {
  static final Map<String, String> _cacheByUrl = {};
  static String? lastLoadedXml;

  static Future<String?> getXml(String customUrl) async {
    final sources = <String>[
      if (customUrl.trim().isNotEmpty) customUrl.trim(),
      '[https://iptvx.one](https://iptvx.one)',
      '[https://it999.ru](https://it999.ru)',
      '[https://teleguide.info](https://teleguide.info)',
    ];

    for (final url in sources) {
      if (_cacheByUrl.containsKey(url)) {
        lastLoadedXml = _cacheByUrl[url];
        return lastLoadedXml;
      }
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
            _cacheByUrl[url] = decoded;
            lastLoadedXml = decoded;
            return decoded;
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
  String _regionId = 'auto';
  String _regionXmlUrl = '';
  String _archiveMode = 'Из плейлиста';
  String _customArchiveTemplate = '';
  int _archiveDays = 3;

  String? _channelSlug;
  String? _xmlChannelId;
  String? _activeXmlContent;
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
    if (widget.channel.epgUrl.isNotEmpty) {
      _regionId = 'custom_xml';
      _regionXmlUrl = widget.channel.epgUrl;
    } else if (widget.channel.epgRegion.isNotEmpty) {
      _regionId = widget.channel.epgRegion;
    }
    _loadChannelPrefs().then((_) => _initAndLoad());
  }

  Future<void> _loadChannelPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final key = widget.channel.name;
    setState(() {
      _regionId = prefs.getString('epg_region_$key') ?? _regionId;
      _regionXmlUrl = prefs.getString('epg_region_url_$key') ?? _regionXmlUrl;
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

  RegionalEpgPreset get _currentRegionPreset {
    return kRegionalEpgPresets.firstWhere(
      (p) => p.id == _regionId,
      orElse: () => kRegionalEpgPresets.first,
    );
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
    setState(() {
      _isLoading = true;
      _xmlChannelId = null;
      _activeXmlContent = null;
    });
    final cleanName = _cleanChannelName(widget.channel.name);
    final sourceUrl =
        (_regionId == 'custom_xml' && _regionXmlUrl.trim().isNotEmpty)
            ? _regionXmlUrl.trim()
            : widget.xmltvUrl;

    try {
      final xml = await XmltvCache.getXml(sourceUrl);
      if (xml != null) {
        _activeXmlContent = xml;
        if (widget.channel.tvgId.isNotEmpty &&
            xml.contains('id="${widget.channel.tvgId}"')) {
          _xmlChannelId = widget.channel.tvgId;
        } else {
          final chMatches = RegExp(
            r'<channel\s+id="([^"]+)"[\s\S]*?<display-name[^>]*>([^<]+)</display-name>',
            caseSensitive: false,
          ).allMatches(xml);

          String? fallbackMatchId;
          for (final m in chMatches) {
            final id = m.group(1)!;
            final dName = _cleanChannelName(m.group(2)!);
            if (dName == cleanName ||
                dName.contains(cleanName) ||
                cleanName.contains(dName)) {
              fallbackMatchId ??= id;
              final lowerRaw = m.group(0)!.toLowerCase();
              final matchesRegion = _currentRegionPreset.cityKeywords
                  .any((kw) => lowerRaw.contains(kw));
              if (matchesRegion) {
                _xmlChannelId = id;
                break;
              }
            }
          }
          _xmlChannelId ??= fallbackMatchId;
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

    if (_xmlChannelId != null && _activeXmlContent != null) {
      final escapedId = RegExp.escape(_xmlChannelId!);
      final progMatches = RegExp(
        '<programme[^>]*start="([^"]+)"[^>]*stop="([^"]+)"[^>]*channel="$escapedId"[^>]*>[\\s\\S]*?<title[^>]*>([^<]+)</title>',
        caseSensitive: false,
      ).allMatches(_activeXmlContent!);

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
        final url = '[https://programma-peredach.com](https://programma-peredach.com)$_channelSlug$dateStr/';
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
              title: const Text('Региональная телепрограмма'),
              subtitle: Text(_currentRegionPreset.label),
              onTap: () {
                Navigator.pop(ctx);
                _showRegionalEpgDialog();
              },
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

  void _showRegionalEpgDialog() {
    String selectedId = _regionId;
    final urlCtrl = TextEditingController(text: _regionXmlUrl);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Региональная телепрограмма'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Выберите регион или часовой пояс для программы этого канала:',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 10),
                ...kRegionalEpgPresets.map(
                  (preset) => RadioListTile<String>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      preset.label,
                      style: const TextStyle(fontSize: 14),
                    ),
                    value: preset.id,
                    groupValue: selectedId,
                    onChanged: (val) {
                      if (val == null) return;
                      setDlg(() => selectedId = val);
                    },
                  ),
                ),
                if (selectedId == 'custom_xml') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: urlCtrl,
                    decoration: const InputDecoration(
                      labelText: 'URL регионального XMLTV (.xml / .xml.gz)',
                      hintText: 'https://.../region-epg.xml.gz',
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('ОТМЕНА'),
            ),
            FilledButton(
              onPressed: () async {
                final preset = kRegionalEpgPresets.firstWhere(
                  (p) => p.id == selectedId,
                  orElse: () => kRegionalEpgPresets.first,
                );
                final nextShift = selectedId == 'auto'
                    ? _extractTimezoneOffset(widget.channel.name) * 60
                    : preset.defaultShiftMinutes;

                final prefs = await SharedPreferences.getInstance();
                final key = widget.channel.name;
                await prefs.setString('epg_region_$key', selectedId);
                await prefs.setString('epg_region_url_$key', urlCtrl.text.trim());
                await prefs.setInt('epg_shift_$key', nextShift);

                if (!mounted) return;
                setState(() {
                  _regionId = selectedId;
                  _regionXmlUrl = urlCtrl.text.trim();
                  _tzOffsetMinutes = nextShift;
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _initAndLoad();
              },
              child: const Text('СОХРАНИТЬ'),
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
                      if (_regionId != 'auto')
                        Text(
                          'Регион: ${_currentRegionPreset.label}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.lightBlueAccent,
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
