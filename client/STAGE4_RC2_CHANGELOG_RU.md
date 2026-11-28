# связЬ 1.4.0 — финальная упаковка VPS candidate

## Исправления упаковки относительно RC2

- Версия приложения в `SvyazConfig` синхронизирована с `1.4.0`.
- Android versionName/versionCode синхронизированы с `1.4.0+12`.
- Добавлен `scripts/deploy_server.sh`: резервное копирование кода и SQLite, сохранение `.env`/`data`, добавочные миграции, проверка health endpoint и откат при ошибке.
- Добавлен `scripts/build_android.sh`: `flutter pub get`, `flutter analyze`, `flutter test`, release APK и SHA-256.
- Документация установки переписана под текущий VPS `/opt/svyaz/app` и Tailscale.

## Проверки, выполненные при упаковке

- `node --check server/index.js` — пройдено.
- `node --check server/db.js` — пройдено.
- JSON `server/package.json` и `server/package-lock.json` — корректные, версии согласованы.
- `bash -n` для обоих скриптов — пройдено.
- SQL миграции проверены ранее на временной SQLite-базе.
- ZIP целостность проверена после упаковки.

## Что обязательно проверить на VPS

Flutter SDK и Node-модули в среде упаковки недоступны. Поэтому Flutter analyze/test/build, живые API/WebSocket тесты и запуск миграции на копии текущей БД не объявляются пройденными. Скрипт сборки остановится при ошибке analyze/test. Серверный deploy script резервирует БД и откатывает файлы/БД при неуспешном health check.
