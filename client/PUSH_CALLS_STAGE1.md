# связЬ 1.4.0 — Push & Calls, этап 1

## Реализовано в этом проходе
- Серверные таблицы push_devices и call_sessions с additive CREATE TABLE IF NOT EXISTS.
- API регистрации/удаления FCM device token.
- API начала, принятия, отклонения, завершения вызова и получения истории.
- Ограничение вызовов личными чатами.
- WebSocket relay для call_offer, call_answer_sdp, call_ice и call_media_state с проверкой участника активного звонка и лимитом payload.
- Необязательная интеграция Firebase Admin SDK через FIREBASE_SERVICE_ACCOUNT_JSON.
- Flutter NetworkService: методы push token/call REST, отправка call signaling и callback call_* событий.

## Пока НЕ реализовано
- Flutter UI входящего/исходящего вызова.
- WebRTC media engine: аудио, видео, screen capture.
- Android background/lock-screen call UI and runtime permissions.
- Firebase Flutter SDK, google-services.json и FCM token acquisition.
- STUN/TURN deployment and connectivity tests.
- Проверка звонка между двумя реальными устройствами.

## Проверки
- node --check server/index.js: passed.
- node --check server/db.js: passed.
- Flutter analyzer/tests/build: not run in this environment.
- API runtime integration with live SQLite/users: not run.
- Firebase delivery: not configured or tested.

Это промежуточный этап серверной основы, не готовый релиз звонков/push.
