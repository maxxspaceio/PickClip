import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/clip_item.dart';

/// Lightweight JSON-file-backed local cache. MVP storage; can later be
/// replaced by drift/SQLite without touching the repository interface.
class LocalStore {
  LocalStore._();
  static final LocalStore instance = LocalStore._();

  File? _itemsFile;

  Future<File> _resolveFile() async {
    if (_itemsFile != null) return _itemsFile!;
    final dir = await getApplicationDocumentsDirectory();
    _itemsFile = File(p.join(dir.path, 'cache', 'items.json'));
    if (!await _itemsFile!.parent.exists()) {
      await _itemsFile!.parent.create(recursive: true);
    }
    return _itemsFile!;
  }

  Future<List<ClipItem>> loadItems() async {
    final file = await _resolveFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => ClipItem.fromRow(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveItems(List<ClipItem> items) async {
    final file = await _resolveFile();
    final payload = items.map((e) => e.toRow()).toList();
    await file.writeAsString(jsonEncode(payload));
  }

  Future<void> upsert(ClipItem item) async {
    final items = await loadItems();
    final index = items.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
    await saveItems(items);
  }

  Future<void> delete(String id) async {
    final items = await loadItems()..removeWhere((e) => e.id == id);
    await saveItems(items);
  }
}
