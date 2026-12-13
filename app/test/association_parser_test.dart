import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/remote/association_parser.dart';

void main() {
  test('namesFromLinks flattens embedded relation names', () {
    final links = [
      {
        'tag_id': 't1',
        'tags': {'id': 't1', 'name': 'AI'},
      },
      {
        'tag_id': 't2',
        'tags': {'id': 't2', 'name': '阅读'},
      },
    ];

    final names = AssociationCodec.namesFromLinks(links, 'tags');
    expect(names, ['AI', '阅读']);
  });

  test('namesFromLinks tolerates null, empty and malformed rows', () {
    expect(AssociationCodec.namesFromLinks(null, 'tags'), isEmpty);
    expect(
      AssociationCodec.namesFromLinks([
        null,
        'not-a-map',
        {'tags': null},
        {'tags': {'name': '   '}},
      ], 'tags'),
      isEmpty,
    );
  });

  test('idsFromLinks reads scalar foreign-key columns', () {
    final links = [
      {'collection_id': 'c1'},
      {'collection_id': 'c2'},
    ];
    expect(AssociationCodec.idsFromLinks(links, 'collection_id'), ['c1', 'c2']);
  });

  test('reconcileNames returns missing names and existing id map', () {
    final existing = [
      {'id': 'c1', 'name': 'AI'},
      {'id': 'c2', 'name': '阅读'},
    ];
    final plan = reconcileNames(['AI', '收藏', '  阅读  ', '收藏'], existing);
    expect(plan.missing, ['收藏']);
    expect(plan.nameToId, {'AI': 'c1', '阅读': 'c2'});
  });

  test('reconcileNames ignores blank, duplicate and malformed rows', () {
    final plan = reconcileNames(['', '  ', 'x'], [
      {'id': 'c1', 'name': 'x'},
      {'id': null, 'name': 'y'},
      {'name': 'z'},
    ]);
    expect(plan.missing, isEmpty);
    expect(plan.nameToId, {'x': 'c1'});
  });
}
