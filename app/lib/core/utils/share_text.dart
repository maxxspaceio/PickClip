import '../../data/models/clip_item.dart';

/// Plain-text payloads used when copying / sharing an item, and empty-state
/// messages for the home list. Kept as pure functions so formatting can be
/// unit-tested without touching the platform clipboard or widgets.
class ShareText {
  const ShareText._();

  /// Copy/share body for an item: title, URL, and the excerpt when present.
  static String forItem(ClipItem item) {
    final buffer = StringBuffer()
      ..write(item.title.trim())
      ..write('\n')
      ..write(item.url.trim());
    final excerpt = item.excerpt?.trim();
    if (excerpt != null && excerpt.isNotEmpty) {
      buffer
        ..write('\n\n')
        ..write(excerpt);
    }
    return buffer.toString().trim();
  }

  /// Empty-list message: a no-results variant when a search query or filter
  /// is active, otherwise the first-run welcome message.
  static String emptyStateMessage({
    required bool hasQuery,
    required String query,
    bool hasFilter = false,
  }) {
    if (hasQuery) return '没有找到匹配「${query.trim()}」的内容';
    if (hasFilter) return '当前筛选条件下没有匹配的内容';
    return '还没有剪藏内容，点右下角添加链接';
  }
}
