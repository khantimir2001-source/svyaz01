import '../core/config.dart';
import '../network/network_service.dart';

class SvyazTerminal {
  Future<String> execute(String raw) async {
    final input = raw.trim();
    if (input.isEmpty) return '';
    final parts = input.split(RegExp(r'\s+'));
    final command = parts.first.toLowerCase();

    switch (command) {
      case 'help':
        return 'help — список команд\nversion — версия приложения\nstatus — состояние сессии и сервера\nsync — проверить API\nme — текущий профиль\nchats — количество чатов\ncalls — последние звонки\npeers — состояние P2P/mesh\ndiagnostics — краткая диагностика';
      case 'version':
        return 'связЬ ${SvyazConfig.version}';
      case 'status':
        final online = await NetworkService.instance.health();
        return 'Авторизация: ${NetworkService.instance.token == null ? 'нет' : 'есть'}\nСервер: ${online ? 'доступен' : 'недоступен'}\nАдрес API: ${SvyazConfig.serverUrl}';
      case 'sync':
        final ok = await NetworkService.instance.health();
        return ok ? 'API доступен. Проверка завершена.' : 'API недоступен. Проверь сервер и адрес.';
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
          return calls.take(10).map((call) => '${call['callType'] ?? 'audio'} · ${call['status']} · ${call['createdAt']}').join('\n');
        } catch (e) {
          return 'Не удалось получить историю звонков: $e';
        }
      case 'peers':
        return 'P2P/mesh пока не подключён к реальному транспорту. Интернет API: ${await NetworkService.instance.health() ? 'доступен' : 'недоступен'}';
      case 'diagnostics':
        final online = await NetworkService.instance.health();
        final authenticated = NetworkService.instance.token != null;
        return 'Приложение: ${SvyazConfig.appName} ${SvyazConfig.version}\nСессия: ${authenticated ? 'активна' : 'не активна'}\nAPI: ${online ? 'OK' : 'FAIL'}\nP2P/mesh: не подключён\nЛокальные данные: доступны через хранилище приложения';
      default:
        return 'Неизвестная команда. Введите help.';
    }
  }
}
