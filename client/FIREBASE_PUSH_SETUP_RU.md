# Push и входящие звонки — свяzь 1.6.0

## Firebase Admin на staging

Сервисная учётная запись Firebase хранится только на VPS, не в ZIP и не в Git. Рекомендуемый путь для staging: `/etc/svyaz-staging/firebase-admin.json`. В systemd environment staging укажите:

```ini
GOOGLE_APPLICATION_CREDENTIALS=/etc/svyaz-staging/firebase-admin.json
```

Сервер также поддерживает `FIREBASE_SERVICE_ACCOUNT_JSON`, но предпочтительнее отдельный файл с ограниченными правами. Не задавайте staging переменную на production-файл `/etc/svyaz/firebase-admin.json`.

Права на файл: владелец `root`, группа пользователя сервиса, режим `0640`. После настройки перезапустите только staging unit и проверьте его журнал. Не печатайте содержимое JSON-ключа в терминал/чат.

## Android
- `google-services.json` должен соответствовать Firebase project, в котором создан service account, и Android package `com.example.svyaz_messenger`.
- Пользователь должен разрешить уведомления. FCM token автоматически регистрируется после входа.
- Для входящего звонка push содержит только метаданные вызова; медиа и ключи шифрования в push не передаются.
- При нажатии на уведомление приложение открывает входящий диалог; ответ запускает существующий WebRTC экран.

## Ограничения
Полноэкранный CallStyle/ConnectionService и iOS CallKit/APNs пока не реализованы. Фактическую доставку нужно проверить на двух Android-устройствах после настройки staging credentials.
