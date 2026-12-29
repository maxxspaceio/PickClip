import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/utils/share_text.dart';
import 'package:pickclip/data/models/clip_item.dart';

ClipItem _item({String? excerpt}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: 'item-1',
    userId: 'local-user',
    canonicalUrl: 'https://example.com/article',
    url: 'https://example.com/article?utm_source=x',
    title: '示例文章',
    excerpt: excerpt,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('forItem includes title and URL, excerpt when present', () {
    final withExcerpt = ShareText.forItem(_item(excerpt: '一段摘要'));
    expect(withExcerpt, '示例文章\nhttps://example.com/article?utm_source=x\n\n一段摘要');

    final withoutExcerpt = ShareText.forItem(_item());
    expect(withoutExcerpt, '示例文章\nhttps://example.com/article?utm_source=x');
    expect(withoutExcerpt, isNot(contains('\n\n')));
  });

  test('emptyStateMessage distinguishes search no-results, filtered '
      'no-results and first run', () {
    final noResults = ShareText.emptyStateMessage(hasQuery: true, query: 'AI');
    expect(noResults, '没有找到匹配「AI」的内容');

    final filtered = ShareText.emptyStateMessage(
      hasQuery: false,
      query: '',
      hasFilter: true,
    );
    expect(filtered, '当前筛选条件下没有匹配的内容');

    final welcome = ShareText.emptyStateMessage(hasQuery: false, query: '');
    expect(welcome, '还没有剪藏内容，点右下角添加链接');
  });
}
