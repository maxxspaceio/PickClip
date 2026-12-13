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
}
