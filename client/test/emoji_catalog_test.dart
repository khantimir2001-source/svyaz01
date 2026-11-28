import 'package:flutter_test/flutter_test.dart';
import 'package:svyaz_messenger/widgets/emoji_picker.dart';

void main() {
  test('каталог содержит 188 уникальных PNG-эмодзи', () {
    expect(svyazEmojiCodes.length, 188);
    expect(svyazEmojiCodes.toSet().length, 188);
  });

  test('проверка кода кастомного эмодзи', () {
    expect(isSvyazEmoji('s1_01'), isTrue);
    expect(isSvyazEmoji('s5_38'), isTrue);
    expect(isSvyazEmoji('s2_99'), isFalse);
    expect(isSvyazEmoji('❤️'), isFalse);
  });
}
