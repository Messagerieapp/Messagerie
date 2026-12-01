import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/chat/link_preview.dart';

void main() {
  test('liens', () {
    expect(firstUrl('regarde https://youtu.be/dQw4w9WgXcQ !'), 'https://youtu.be/dQw4w9WgXcQ');
    expect(youtubeId('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=3'), 'dQw4w9WgXcQ');
    expect(youtubeId('https://youtube.com/shorts/abcdefghijk'), 'abcdefghijk');
    final parts = splitLinks('a https://x.fr/b. c');
    expect(parts.map((p) => p.$1).join(), 'a https://x.fr/b. c');
    expect(parts.where((p) => p.$2).single.$1, 'https://x.fr/b');
  });
}
