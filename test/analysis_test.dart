import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/tidy/analysis.dart';

void main() {
  test('alphabet', () {
    expect(nonLatinScript('Salut ça va ?'), isNull);
    expect(nonLatinScript('Привет, как дела? Всё хорошо'), 'cyrillique');
    expect(nonLatinScript('مرحبا كيف حالك'), 'arabe');
    expect(nonLatinScript('ok 你好'), isNull); // trop peu
    expect(nonLatinScript('你好你好，我们明天见'), 'chinois');
  });
  test('langue', () {
    expect(guessLanguage('Salut, tu viens ce soir ? Je suis chez moi, on mange avec les enfants et c\'est bien'), 'français');
    expect(guessLanguage('Hello, how are you? I will see you there, thanks for the good news and have a nice day'), 'anglais');
    expect(guessLanguage('Hola, gracias por todo. Estoy muy bien y también mi familia, hay mucho trabajo'), 'espagnol');
    expect(guessLanguage('ok'), isNull);
    // conversation mixte : reste en français
    expect(guessLanguage('ok thanks, je suis pas sûr que ce soit bien, the meeting is at 5, tu viens avec moi ?'), 'français');
  });
}
