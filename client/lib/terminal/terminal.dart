import '../core/config.dart';
import '../core/palette.dart';
import '../network/network_service.dart';

class SvyazTerminal {
  Future<String> execute(String raw) async {
    final input = raw.trim();
    if (input.isEmpty) return '';
    final parts = input.split(RegExp(r'\s+'));
    final command = parts.first.toLowerCase();

    switch (command) {
      case 'help':
        return 'help — список команд\nversion — версия приложения\nstatus — состояние сессии и сервера\nsync — проверить API\nme — текущий профиль\nchats — количество чатов\ncalls — последние звонки\npeers — состояние P2P/mesh\ndiagnostics — краткая диагностика\ntheme — тема и цвет (theme #RRGGBB, theme dark|light|svyaz, theme reset)';
      case 'version':
        return 'свяzь ${SvyazConfig.version}';
      case 'status':
        final online = await NetworkService.instance.health();
        return 'Авторизация: ${NetworkService.instance.token == null ? 'нет' : 'есть'}\nСервер: ${online ? 'доступен' : 'недоступен'}\nАдрес API: ${SvyazConfig.serverUrl}';
      case 'sync':
        final ok = await NetworkService.instance.health();
        return ok
            ? 'API доступен. Проверка завершена.'
            : 'API недоступен. Проверь сервер и адрес.';
      case 'me':
        try {
          final user = await NetworkService.instance.currentUser();
          return 'ID: ${user['id']}\nUsername: @${user['username']}\nИмя: ${user['displayName'] ?? '—'}';
        } catch (e) {
          return 'Не удалось получить профиль: $e';
        }
      case 'chats':
        try {
          final chats = await NetworkService.instance.conversations();
          final groups = chats.where((c) => c['isGroup'] == true).length;
          return 'Всего чатов: ${chats.length}\nЛичных: ${chats.length - groups}\nГрупп: $groups';
        } catch (e) {
          return 'Не удалось получить список чатов: $e';
        }
      case 'calls':
        try {
          final calls = await NetworkService.instance.callHistory();
          if (calls.isEmpty) return 'История звонков пуста.';
          return calls
              .take(10)
              .map((call) =>
                  '${call['callType'] ?? 'audio'} · ${call['status']} · ${call['createdAt']}')
              .join('\n');
        } catch (e) {
          return 'Не удалось получить историю звонков: $e';
        }
      case 'peers':
        return 'P2P/mesh пока не подключён к реальному транспорту. Интернет API: ${await NetworkService.instance.health() ? 'доступен' : 'недоступен'}';
      case 'diagnostics':
        final online = await NetworkService.instance.health();
        final authenticated = NetworkService.instance.token != null;
        return 'Приложение: ${SvyazConfig.appName} ${SvyazConfig.version}\nСессия: ${authenticated ? 'активна' : 'не активна'}\nAPI: ${online ? 'OK' : 'FAIL'}\nP2P/mesh: не подключён\nЛокальные данные: доступны через хранилище приложения';
      case 'theme':
      case 'color':
      case 'colour':
      case 'тема':
      case 'цвет':
        return _theme(parts.sublist(1));
      default:
        return 'Неизвестная команда. Введите help.';
    }
  }

  String _themeStatus() {
    final ctl = SvyazThemeController.instance;
    final accent = ctl.customAccent;
    final accentText =
        accent == null ? 'по умолчанию' : SvyazThemeController.hexOf(accent);
    return 'Тема: ${ctl.mode.title}\nАкцент: $accentText';
  }

  /// theme                  — текущая тема
  /// theme dark|light|svyaz — выбрать тему
  /// theme #RRGGBB          — цветовая гамма по hex (#RGB, #RRGGBB, #AARRGGBB)
  /// theme accent reset     — убрать свой цвет, оставить тему
  /// theme reset            — вернуть «Связь» и стандартный цвет
  Future<String> _theme(List<String> args) async {
    final ctl = SvyazThemeController.instance;
    if (args.isEmpty) {
      return '${_themeStatus()}\n'
          'theme svyaz|dark|light — выбрать тему\n'
          'theme #RRGGBB — задать цвет гаммы (hex: #RGB, #RRGGBB, #AARRGGBB)\n'
          'theme accent reset — убрать свой цвет\n'
          'theme reset — вернуть «Связь» и стандартный цвет';
    }
    var arg = args.first.toLowerCase();
    var accentOnly = false;
    if (arg == 'accent' || arg == 'акцент' || arg == 'set') {
      if (args.length < 2) return 'Укажи цвет: theme accent #RRGGBB';
      accentOnly = true;
      arg = args[1].toLowerCase();
    }
    switch (arg) {
      case 'svyaz':
      case 'связь':
      case 'свяzь':
        await ctl.setMode(SvyazThemeMode.svyaz);
        return _themeStatus();
      case 'dark':
      case 'тёмная':
      case 'темная':
        await ctl.setMode(SvyazThemeMode.dark);
        return _themeStatus();
      case 'light':
      case 'светлая':
        await ctl.setMode(SvyazThemeMode.light);
        return _themeStatus();
      case 'reset':
      case 'default':
      case 'сброс':
        if (accentOnly) {
          await ctl.setAccent(null);
        } else {
          await ctl.reset();
        }
        return _themeStatus();
      default:
        final color = SvyazThemeController.parseHex(arg);
        if (color == null) {
          return 'Не понял цвет «${args.last}». Формат: #RGB, #RRGGBB или #AARRGGBB, например theme #D0005B';
        }
        await ctl.setAccent(color);
        return _themeStatus();
    }
  }
}
