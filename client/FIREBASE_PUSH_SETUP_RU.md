# Firebase Push для связЬ 1.4.0

## Уже подключено в исходниках
- Firebase Core и Firebase Messaging в Flutter.
- Android Google Services Gradle plugin и `android/app/google-services.json`.
- Запрос разрешения Android 13+, получение и обновление FCM-токена.
- Регистрация токена на авторизованном сервере `/push/devices`.
- Отображение уведомлений в foreground через локальный канал Android.
- Push о новых сообщениях без передачи текста сообщения в Firebase.
- Push о входящих звонках уже предусмотрен серверным этапом 1.

## Важно: серверная отправка
На VPS в `server/.env` нужно добавить `FIREBASE_SERVICE_ACCOUNT_JSON` со значением JSON сервисного аккаунта Firebase Admin SDK в одну строку. Получить его можно в Firebase Console → Project settings → Service accounts → Generate new private key. Файл ключа не отправлять в чат, не добавлять в архив и не коммитить в Git.

На VPS установить серверную зависимость (если ещё не установлена): `cd /opt/svyaz/app/server && npm install`. Затем перезапустить `systemctl restart svyaz.service` и проверить `journalctl -u svyaz.service -n 80 --no-pager`.

## Ограничения текущего прохода
- Flutter-зависимости нужно разрешить командой `flutter pub get`.
- Требуется сборка и проверка на реальном Android-устройстве.
- Нажатие на уведомление пока открывает приложение; переход сразу в конкретный чат/экран звонка будет следующим UI-этапом.
- Это push-уведомления, не полноценный native full-screen incoming-call experience. Для этого нужен отдельный Android call UI/ConnectionService этап.
- Для iOS отдельно потребуются APNs credentials и проверка iOS-конфигурации.
