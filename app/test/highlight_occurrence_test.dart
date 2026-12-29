import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/highlight.dart';

void main() {
  Highlight hl({Map<String, dynamic>? position}) => Highlight(
        id: 'hl-1',
        userId: 'user-1',
        itemId: 'item-1',
        quote: '引文',
        position: position,
        createdAt: DateTime.now().toUtc(),
      );

  test('occurrence is null when position map has no occurrence key', () {
    expect(hl(position: {'paragraph': 2}).occurrence, isNull);
    expect(hl().occurrence, isNull);
  });

  test('occurrence reads an int from the position map', () {
    expect(hl(position: {'occurrence': 3}).occurrence, 3);
  });

  test('occurrence coerces a numeric double to int', () {
    expect(hl(position: {'occurrence': 2.0}).occurrence, 2);
  });
}
