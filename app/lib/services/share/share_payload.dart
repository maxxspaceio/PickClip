/// A piece of content forwarded from the OS share sheet (iOS Share Extension)
/// or an Android share Intent before it reaches the capture screen.
class SharePayload {
  const SharePayload({
    required this.url,
    this.title,
    this.text,
  });

  /// First http(s) URL found in the shared text.
  final String url;

  /// Subject / page title supplied by the source app, when available.
  final String? title;

  /// Remaining shared text: excerpt, note or surrounding context.
  final String? text;

  bool get isValid =>
      url.startsWith('http://') || url.startsWith('https://');

  factory SharePayload.fromMap(Map<String, dynamic> map) {
    String? stringOrNull(Object? value) {
      if (value == null) return null;
      final s = value.toString().trim();
      return s.isEmpty ? null : s;
    }

    return SharePayload(
      url: stringOrNull(map['url']) ?? '',
      title: stringOrNull(map['title']),
      text: stringOrNull(map['text']),
    );
  }

  /// Parses shared `subject` (e.g. EXTRA_SUBJECT / item title) and free
  /// `text` (EXTRA_TEXT / attachment content) into a [SharePayload].
  factory SharePayload.parse({String? subject, String? text}) {
    final sharedText = text?.trim() ?? '';
    final url = extractUrl(sharedText) ?? '';
    final rawSubject = subject?.trim();
    final title = (rawSubject == null || rawSubject.isEmpty || rawSubject == url)
        ? null
        : rawSubject;
    final body = sharedText.isEmpty || sharedText == url ? null : sharedText;
    return SharePayload(url: url, title: title, text: body);
  }

  /// Returns the first http(s) URL in [text], with trailing punctuation and
  /// brackets trimmed. Returns null when no URL is present.
  static String? extractUrl(String? text) {
    if (text == null || text.isEmpty) return null;
    final match = RegExp(r"""https?://[^\s<>"')\]]+""", caseSensitive: false)
        .firstMatch(text);
    if (match == null) return null;
    final raw = text.substring(match.start, match.end);
    var end = raw.length;
    while (end > 0 && _trailingPunctuation.contains(raw[end - 1])) {
      end--;
    }
    return raw.substring(0, end);
  }

  static const _trailingPunctuation = '.,;:)}>，。）】';

  Map<String, dynamic> toMap() => {
        'url': url,
        'title': title,
        'text': text,
      };
}
