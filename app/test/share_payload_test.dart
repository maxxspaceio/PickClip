import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/services/share/share_payload.dart';

void main() {
  test('plain URL becomes a valid payload with no title or body', () {
    final payload = SharePayload.parse(text: 'https://example.com/article/1');
    expect(payload.url, 'https://example.com/article/1');
    expect(payload.title, isNull);
    expect(payload.text, isNull);
    expect(payload.isValid, isTrue);
  });

  test('trailing punctuation and brackets are trimmed from the URL', () {
    final payload = SharePayload.parse(
      text: 'See https://example.com/a?x=1#section).',
    );
    expect(payload.url, 'https://example.com/a?x=1#section');
  });

  test('subject is kept as title unless it equals the URL', () {
    final titled = SharePayload.parse(
      subject: 'Article title',
      text: 'https://example.com/a',
    );
    expect(titled.title, 'Article title');

    final subjectIsUrl = SharePayload.parse(
      subject: 'https://example.com/a',
      text: 'https://example.com/a',
    );
    expect(subjectIsUrl.title, isNull);
  });

  test('remaining shared text is kept as body context', () {
    final payload = SharePayload.parse(
      subject: 'Saved for later',
      text: 'https://example.com/a — worth reading the section on sync.',
    );
    expect(payload.url, 'https://example.com/a');
    expect(payload.title, 'Saved for later');
    expect(payload.text, contains('worth reading'));
  });

  test('first URL is extracted when several are present', () {
    final payload = SharePayload.parse(
      text: 'https://first.example.com and https://second.example.com',
    );
    expect(payload.url, 'https://first.example.com');
  });

  test('text without a URL yields an invalid payload', () {
    final payload = SharePayload.parse(text: 'just a note, no link here');
    expect(payload.isValid, isFalse);
    expect(payload.url, isEmpty);
  });

  test('map round-trips title and body', () {
    final original = SharePayload(
      url: 'https://example.com/a',
      title: 'Title',
      text: 'Body note',
    );
    final restored = SharePayload.fromMap(original.toMap());
    expect(restored.url, original.url);
    expect(restored.title, original.title);
    expect(restored.text, original.text);
  });
}
