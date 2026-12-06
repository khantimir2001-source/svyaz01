import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../storage/local_database.dart';
import '../network/network_service.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, this.prefillTitle, this.prefillDescription});
  final String? prefillTitle;
  final String? prefillDescription;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _selected = DateTime.now();
  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _invitations = [];
  bool _syncing = false;
  bool _loading = true;
  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  bool _notificationsReady = false;
  bool _refreshingReminders = false;
  StreamSubscription<Map<String, dynamic>>? _calendarSubscription;

  static const _repeatOptions = <String, String>{
    'none': 'Не повторять',
    'daily': 'Каждый день',
    'weekly': 'Каждую неделю',
    'monthly': 'Каждый месяц',
    'yearly': 'Каждый год',
  };

  @override
  void initState() {
    super.initState();
    _initializeReminders();
    _load();
    _calendarSubscription =
        NetworkService.instance.calendarEventsStream.listen((event) {
      if (event['type'] == 'calendar_event_deleted') {
        final deletedId = '${event['eventId']}';
        _events.removeWhere(
            (item) => '${item['remoteId'] ?? item['id']}' == deletedId);
        _save();
      }
      _syncCalendar();
    });
    if (widget.prefillTitle != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          _addEvent(
              prefillTitle: widget.prefillTitle,
              prefillDescription: widget.prefillDescription);
      });
    }
  }

  @override
  void dispose() {
    _calendarSubscription?.cancel();
    super.dispose();
  }

  Future<void> _initializeReminders() async {
    try {
      tz_data.initializeTimeZones();
      final zoneName = await const MethodChannel('com.svyaz/device')
          .invokeMethod<String>('getTimeZone');
      if (zoneName == null || zoneName.isEmpty) return;
      tz.setLocalLocation(tz.getLocation(zoneName));

      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      );
      await _notifications.initialize(settings);
      final android = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.requestNotificationsPermission();
      const channel = AndroidNotificationChannel(
        'calendar_events',
        'Напоминания календаря',
        description: 'Локальные напоминания о событиях свяzь',
        importance: Importance.high,
      );
      await android?.createNotificationChannel(channel);
      _notificationsReady = true;
      if (mounted && !_loading) await _refreshReminders();
    } catch (error) {
      debugPrint('свяzь: календарные напоминания недоступны: $error');
    }
  }

  Future<void> _load() async {
    final raw = await LocalDatabase.instance.getSetting('calendar_events_v1');
    if (raw != null && raw.isNotEmpty) {
      try {
        _events = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => e['start'] is int && '${e['title'] ?? ''}'.isNotEmpty)
            .toList();
      } catch (_) {
        _events = [];
      }
    }
    if (mounted) setState(() => _loading = false);
    await _syncCalendar();
    if (_notificationsReady) await _refreshReminders();
  }

  Future<void> _syncCalendar() async {
    if (NetworkService.instance.token == null || _syncing) return;
    _syncing = true;
    try {
      final now = DateTime.now();
      final remote = await NetworkService.instance.calendarEvents(
        from: DateTime(now.year - 1, 1, 1).millisecondsSinceEpoch,
        to: DateTime(now.year + 3, 12, 31).millisecondsSinceEpoch,
      );
      final byId = <String, Map<String, dynamic>>{};
      for (final item in remote) {
        byId['${item['id']}'] = {
          ...item,
          'color': item['color'] == 'burgundy' ? 'rose' : item['color'],
          'remoteId': '${item['id']}',
          'id': '${item['id']}',
          'createdAt': item['start'],
          'excludedDates': <String>[],
        };
      }
      // Upload locally-created events that have not yet reached the server.
      for (final local in List<Map<String, dynamic>>.from(_events)) {
        final remoteId = local['remoteId']?.toString();
        if (remoteId != null && remoteId.isNotEmpty) continue;
        try {
          final created = await NetworkService.instance
              .createCalendarEvent(_toServerEvent(local));
          local['remoteId'] = '${created['id']}';
          local['id'] = '${created['id']}';
          byId['${created['id']}'] = {
            ...local,
            ...created,
            'remoteId': '${created['id']}',
            'id': '${created['id']}'
          };
        } catch (error) {
          byId['${local['id']}'] = local;
          debugPrint('свяzь: событие осталось локальным: $error');
        }
      }
      // Preserve local-only recurrence exclusions and events outside the sync window.
      for (final local in _events) {
        final id = '${local['remoteId'] ?? local['id']}';
        if (!byId.containsKey(id)) byId[id] = local;
        if ((local['excludedDates'] as List?)?.isNotEmpty == true) {
          byId[id]?['excludedDates'] = local['excludedDates'];
        }
      }
      final invitations = await NetworkService.instance.calendarInvitations();
      if (!mounted) return;
      setState(() {
        _events = byId.values.toList()
          ..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int));
        _invitations = invitations;
      });
      await _save();
    } catch (error) {
      debugPrint('свяzь: синхронизация календаря не удалась: $error');
    } finally {
      _syncing = false;
    }
  }

  Map<String, dynamic> _toServerEvent(Map<String, dynamic> event) => {
        'title': event['title'],
        'description': event['description'] ?? '',
        'location': event['location'] ?? '',
        'color': event['color'] == 'rose' ? 'burgundy' : event['color'],
        'start': event['start'],
        'end': event['end'],
        'allDay': event['allDay'] == true,
        'repeat': event['repeat'] ?? 'none',
        'repeatUntil': event['repeatUntil'],
        'timezone': DateTime.now().timeZoneName,
      };

  Future<void> _save() => LocalDatabase.instance.setting(
        'calendar_events_v1',
        jsonEncode(_events),
      );

  int _notificationId(String eventId, DateTime date) {
    final value = '$eventId:${_dateKey(date)}';
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(value)) {
      hash = ((hash ^ byte) * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 ? 1 : hash;
  }

  Future<void> _refreshReminders() async {
    if (!_notificationsReady || _refreshingReminders) return;
    _refreshingReminders = true;
    try {
      final oldRaw =
          await LocalDatabase.instance.getSetting('calendar_reminder_ids_v1');
      if (oldRaw != null && oldRaw.isNotEmpty) {
        try {
          for (final id in (jsonDecode(oldRaw) as List).whereType<num>()) {
            await _notifications.cancel(id.toInt());
          }
        } catch (_) {}
      }
      final now = DateTime.now();
      final scheduledIds = <int>[];
      for (final event in _events) {
        var scheduledForEvent = 0;
        for (var offset = 0; offset <= 180 && scheduledForEvent < 8; offset++) {
          final day = DateTime(now.year, now.month, now.day)
              .add(Duration(days: offset));
          if (!_occursOn(event, day)) continue;
          final original =
              DateTime.fromMillisecondsSinceEpoch(event['start'] as int);
          final occurrence = DateTime(
              day.year, day.month, day.day, original.hour, original.minute);
          final remindAt = occurrence.subtract(const Duration(minutes: 10));
          if (!remindAt.isAfter(now)) continue;
          final id = _notificationId('${event['id']}', day);
          await _notifications.zonedSchedule(
            id,
            'Скоро событие: ${event['title']}',
            '${original.hour.toString().padLeft(2, '0')}:${original.minute.toString().padLeft(2, '0')} · ${event['description'] ?? ''}',
            tz.TZDateTime.from(remindAt, tz.local),
            const NotificationDetails(
              android: AndroidNotificationDetails(
                'calendar_events',
                'Напоминания календаря',
                channelDescription: 'Локальные напоминания о событиях свяzь',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
            payload: 'calendar:${event['id']}:${_dateKey(day)}',
          );
          scheduledIds.add(id);
          scheduledForEvent++;
          if (scheduledIds.length >= 400) break;
        }
        if (scheduledIds.length >= 400) break;
      }
      await LocalDatabase.instance.setting(
        'calendar_reminder_ids_v1',
        jsonEncode(scheduledIds),
      );
    } catch (error) {
      debugPrint('свяzь: ошибка обновления напоминаний: $error');
    } finally {
      _refreshingReminders = false;
    }
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  bool _occursOn(Map<String, dynamic> event, DateTime date) {
    final start = DateTime.fromMillisecondsSinceEpoch(event['start'] as int);
    final excluded = (event['excludedDates'] as List?)
            ?.map((value) => value.toString())
            .toSet() ??
        <String>{};
    if (excluded.contains(_dateKey(date))) return false;
    if (date.isBefore(DateTime(start.year, start.month, start.day)))
      return false;
    final until = event['repeatUntil'] is int
        ? DateTime.fromMillisecondsSinceEpoch(event['repeatUntil'] as int)
        : null;
    if (until != null &&
        date.isAfter(DateTime(until.year, until.month, until.day))) {
      return false;
    }
    switch ('${event['repeat'] ?? 'none'}') {
      case 'daily':
        return true;
      case 'weekly':
        return start.weekday == date.weekday;
      case 'monthly':
        return start.day == date.day;
      case 'yearly':
        return start.month == date.month && start.day == date.day;
      default:
        return _sameDay(start, date);
    }
  }

  List<Map<String, dynamic>> get _dayEvents =>
      _events.where((event) => _occursOn(event, _selected)).toList()
        ..sort((a, b) => (a['start'] as int).compareTo(b['start'] as int));

  Future<void> _addEvent(
      {Map<String, dynamic>? existing,
      String? prefillTitle,
      String? prefillDescription}) async {
    final title = TextEditingController(
        text: '${existing?['title'] ?? prefillTitle ?? ''}');
    final description = TextEditingController(
        text: '${existing?['description'] ?? prefillDescription ?? ''}');
    final location =
        TextEditingController(text: '${existing?['location'] ?? ''}');
    var allDay = existing?['allDay'] == true;
    var colorKey = '${existing?['color'] ?? 'rose'}';
    var repeat = '${existing?['repeat'] ?? 'none'}';
    final existingStart = existing?['start'] is int
        ? DateTime.fromMillisecondsSinceEpoch(existing!['start'] as int)
        : _selected;
    final date = await showDatePicker(
      context: context,
      initialDate: existingStart,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: ColorScheme.dark(
            primary: Pal.c(0xFFD36A8D),
            surface: Pal.c(0xFF211820),
          ),
        ),
        child: child!,
      ),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(existingStart),
    );
    if (time == null || !mounted) return;
    final existingEnd = existing?['end'] is int
        ? DateTime.fromMillisecondsSinceEpoch(existing!['end'] as int)
        : existingStart.add(const Duration(hours: 1));
    final endTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(existingEnd),
      helpText: 'Время окончания',
    );
    if (endTime == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refreshDialog) => AlertDialog(
          backgroundColor: Pal.c(0xFF211820),
          title: Text(existing == null ? 'Новое событие' : 'Изменить событие'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: title,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Название'),
              ),
              TextField(
                controller: description,
                decoration: const InputDecoration(labelText: 'Описание'),
                maxLines: 3,
              ),
              TextField(
                controller: location,
                decoration: const InputDecoration(
                    labelText: 'Место проведения',
                    prefixIcon: Icon(Icons.place_outlined)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Весь день'),
                value: allDay,
                onChanged: (value) => refreshDialog(() => allDay = value),
              ),
              DropdownButtonFormField<String>(
                value: colorKey,
                decoration: const InputDecoration(labelText: 'Цвет события'),
                items: const [
                  DropdownMenuItem(value: 'rose', child: Text('Бордовый')),
                  DropdownMenuItem(value: 'blue', child: Text('Синий')),
                  DropdownMenuItem(value: 'green', child: Text('Зелёный')),
                  DropdownMenuItem(value: 'amber', child: Text('Янтарный')),
                ],
                onChanged: (value) =>
                    refreshDialog(() => colorKey = value ?? 'rose'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: repeat,
                decoration: const InputDecoration(labelText: 'Повторение'),
                items: _repeatOptions.entries
                    .map((e) => DropdownMenuItem(
                          value: e.key,
                          child: Text(e.value),
                        ))
                    .toList(),
                onChanged: (value) => refreshDialog(
                  () => repeat = value ?? 'none',
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final start = DateTime(date.year, date.month, date.day,
        allDay ? 0 : time.hour, allDay ? 0 : time.minute);
    var end =
        DateTime(date.year, date.month, date.day, endTime.hour, endTime.minute);
    if (allDay) end = DateTime(date.year, date.month, date.day, 23, 59);
    if (!allDay && !end.isAfter(start)) end = end.add(const Duration(days: 1));
    setState(() {
      _selected = date;
      final updated = <String, dynamic>{
        ...?existing,
        'id':
            existing?['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'title': title.text.trim(),
        'description': description.text.trim(),
        'location': location.text.trim(),
        'allDay': allDay,
        'color': colorKey,
        'start': start.millisecondsSinceEpoch,
        'end': end.millisecondsSinceEpoch,
        'repeat': repeat,
        'createdAt':
            existing?['createdAt'] ?? DateTime.now().millisecondsSinceEpoch,
        'excludedDates': existing?['excludedDates'] ?? <String>[],
      };
      if (existing == null) {
        _events.add(updated);
      } else {
        final index = _events.indexWhere((e) => e['id'] == existing['id']);
        if (index >= 0) _events[index] = updated;
      }
    });
    await _save();
    final saved = _events
        .firstWhere((e) => e['id'] == (existing?['id'] ?? _events.last['id']));
    try {
      final remoteId = saved['remoteId']?.toString();
      final remote = remoteId == null
          ? await NetworkService.instance
              .createCalendarEvent(_toServerEvent(saved))
          : await NetworkService.instance
              .updateCalendarEvent(remoteId, _toServerEvent(saved));
      saved['id'] = '${remote['id']}';
      saved['remoteId'] = '${remote['id']}';
      await _save();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content:
                  Text('Сохранено локально; синхронизация не удалась: $error')),
        );
    }
    await _refreshReminders();
  }

  Future<void> _deleteEvent(Map<String, dynamic> event,
      {bool onlyThisDate = false}) async {
    final repeat = '${event['repeat'] ?? 'none'}';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Pal.c(0xFF211820),
        title: const Text('Удалить событие?'),
        content: Text(onlyThisDate && repeat != 'none'
            ? 'Событие не будет показываться ${_dateKey(_selected)}. Остальные повторы сохранятся.'
            : repeat == 'none'
                ? 'Событие будет удалено.'
                : 'Будет удалена вся серия повторяющихся событий.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() {
      if (onlyThisDate && repeat != 'none') {
        final index = _events.indexWhere((e) => e['id'] == event['id']);
        if (index >= 0) {
          final updated = Map<String, dynamic>.from(_events[index]);
          final excluded = (updated['excludedDates'] as List? ?? <dynamic>[])
              .map((value) => value.toString())
              .toSet();
          excluded.add(_dateKey(_selected));
          updated['excludedDates'] = excluded.toList();
          _events[index] = updated;
        }
      } else {
        _events.removeWhere((e) => e['id'] == event['id']);
      }
    });
    if (!(onlyThisDate && repeat != 'none')) {
      final remoteId = event['remoteId']?.toString();
      if (remoteId != null) {
        try {
          await NetworkService.instance.deleteCalendarEvent(remoteId);
        } catch (error) {
          debugPrint('свяzь: серверное удаление не удалось: $error');
        }
      }
    }
    await _save();
    await _refreshReminders();
  }

  Future<void> _respondInvitation(
      Map<String, dynamic> invitation, String response) async {
    try {
      await NetworkService.instance
          .respondCalendarInvitation('${invitation['id']}', response);
      await _syncCalendar();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Не удалось ответить: $error')));
    }
  }

  Future<void> _inviteToEvent(Map<String, dynamic> event) async {
    final controller = TextEditingController();
    final username = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: const Text('Пригласить пользователя'),
              content: TextField(
                  controller: controller,
                  autofocus: true,
                  decoration:
                      const InputDecoration(labelText: 'Имя пользователя')),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Отмена')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, controller.text.trim()),
                    child: const Text('Найти'))
              ],
            ));
    if (username == null || username.length < 2) return;
    try {
      final users = await NetworkService.instance.searchUsers(username);
      if (!mounted) return;
      if (users.isEmpty) throw Exception('Пользователь не найден');
      final selected = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (ctx) => SimpleDialog(
                title: const Text('Выберите пользователя'),
                children: users
                    .map((u) => SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, u),
                        child: Text('@${u['username']}')))
                    .toList(),
              ));
      if (selected == null) return;
      final remoteId = event['remoteId']?.toString();
      if (remoteId == null) throw Exception('Сначала синхронизируйте событие');
      await NetworkService.instance
          .inviteCalendarUser(remoteId, (selected['id'] as num).toInt());
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Приглашение отправлено')));
      await _syncCalendar();
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Ошибка приглашения: $error')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Календарь'),
          actions: [
            IconButton(
              onPressed: () async {
                final date = await showDatePicker(
                  context: context,
                  initialDate: _selected,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                );
                if (date != null) setState(() => _selected = date);
              },
              icon: const Icon(Icons.calendar_month),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _addEvent,
          backgroundColor: Pal.c(0xFF7D2346),
          child: const Icon(Icons.add),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                if (_invitations.isNotEmpty)
                  SizedBox(
                    height: 126,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: _invitations.length,
                      itemBuilder: (_, i) {
                        final invite = _invitations[i];
                        final start = DateTime.fromMillisecondsSinceEpoch(
                            invite['start'] as int);
                        return SizedBox(
                            width: 290,
                            child: Card(
                              color: Pal.c(0xFF30202A),
                              child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          'Приглашение от @${invite['ownerUsername']}',
                                          style: TextStyle(
                                              color: Pal.c(0xFFD36A8D),
                                              fontSize: 12)),
                                      Text(
                                          '${invite['title']} · ${_dateKey(start)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      const Spacer(),
                                      Row(children: [
                                        TextButton(
                                            onPressed: () => _respondInvitation(
                                                invite, 'declined'),
                                            child: const Text('Отклонить')),
                                        const Spacer(),
                                        TextButton(
                                            onPressed: () => _respondInvitation(
                                                invite, 'maybe'),
                                            child: const Text('Возможно')),
                                        FilledButton(
                                            onPressed: () => _respondInvitation(
                                                invite, 'accepted'),
                                            child: const Text('Принять')),
                                      ]),
                                    ],
                                  )),
                            ));
                      },
                    ),
                  ),
                CalendarDatePicker(
                  initialDate: _selected,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                  onDateChanged: (date) => setState(() => _selected = date),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${_selected.day.toString().padLeft(2, '0')}.${_selected.month.toString().padLeft(2, '0')}.${_selected.year} · ${_weekday(_selected.weekday)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Pal.c(0xFFD36A8D),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: _dayEvents.isEmpty
                      ? Center(
                          child: Text(
                            'На этот день событий нет',
                            style: TextStyle(color: Pal.fg(0.54)),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: _dayEvents.length,
                          itemBuilder: (_, i) {
                            final event = _dayEvents[i];
                            final start = DateTime.fromMillisecondsSinceEpoch(
                              event['start'] as int,
                            );
                            final repeat = '${event['repeat'] ?? 'none'}';
                            return Card(
                              color: Pal.c(0xFF211820),
                              child: ListTile(
                                leading: Icon(
                                  repeat == 'none' ? Icons.event : Icons.repeat,
                                  color: _eventColor(event['color']),
                                ),
                                title: Text('${event['title']}'),
                                subtitle: Text(
                                  '${event['allDay'] == true ? 'Весь день' : '${start.hour.toString().padLeft(2, '0')}:${start.minute.toString().padLeft(2, '0')}–${_formatEnd(event)}'}'
                                  '${(event['location'] ?? '').toString().isEmpty ? '' : '\n📍 ${event['location']}'}'
                                  '${(event['description'] ?? '').toString().isEmpty ? '' : '\n${event['description']}'}'
                                  '${repeat == 'none' ? '' : '\n${_repeatOptions[repeat] ?? ''}'}',
                                ),
                                isThreeLine: repeat != 'none',
                                onTap: () => _addEvent(existing: event),
                                trailing: PopupMenuButton<String>(
                                  icon: const Icon(Icons.more_vert),
                                  onSelected: (action) {
                                    if (action == 'edit')
                                      _addEvent(existing: event);
                                    if (action == 'skip') {
                                      _deleteEvent(event, onlyThisDate: true);
                                    }
                                    if (action == 'delete') _deleteEvent(event);
                                    if (action == 'invite')
                                      _inviteToEvent(event);
                                  },
                                  itemBuilder: (context) => [
                                    const PopupMenuItem(
                                        value: 'invite',
                                        child: Text('Пригласить')),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Изменить серию'),
                                    ),
                                    if (repeat != 'none')
                                      const PopupMenuItem(
                                        value: 'skip',
                                        child:
                                            Text('Удалить только этот повтор'),
                                      ),
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Удалить всю серию'),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ]),
      );

  String _formatEnd(Map<String, dynamic> event) {
    final raw = event['end'];
    if (raw is! int) return '';
    final end = DateTime.fromMillisecondsSinceEpoch(raw);
    return '${end.hour.toString().padLeft(2, '0')}:${end.minute.toString().padLeft(2, '0')}';
  }

  Color _eventColor(dynamic key) =>
      {
        'rose': Pal.c(0xFFD36A8D),
        'blue': Pal.c(0xFF64A8E8),
        'green': Pal.c(0xFF63BD91),
        'amber': Pal.c(0xFFE0AE58),
      }['$key'] ??
      Pal.c(0xFFD36A8D);

  String _weekday(int n) => const [
        'Понедельник',
        'Вторник',
        'Среда',
        'Четверг',
        'Пятница',
        'Суббота',
        'Воскресенье',
      ][n - 1];
}
