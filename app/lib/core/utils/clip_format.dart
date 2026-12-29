import '../../data/models/clip_item.dart';

/// Human-readable clip timestamp, shared by the library card, search card and
/// reader so every surface formats consistently:
/// - today: `HH:mm`
/// - yesterday: `昨天 HH:mm`
/// - this year: `MM-dd`
/// - earlier: `yyyy-MM-dd HH:mm`
///
/// Pure function; [nowValue] is injectable for unit testing.
String formatClipTime(DateTime value, {DateTime? nowValue}) {
  final local = value.toLocal();
  final now = (nowValue ?? DateTime.now()).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(local.hour)}:${two(local.minute)}';

  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  if (sameDay(local, now)) return hm;
  final yesterday = DateTime(now.year, now.month, now.day)
      .subtract(const Duration(days: 1));
  if (sameDay(local, yesterday)) return '昨天 $hm';
  if (local.year == now.year) return '${two(local.month)}-${two(local.day)}';
  return '${local.year}-${two(local.month)}-${two(local.day)} $hm';
}

/// Short host label used on compact result cards when the full URL is hidden.
String hostOfUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return url.trim();
  var host = uri.host;
  if (host.startsWith('www.')) host = host.substring(4);
  return host;
}

/// Source platform label for an item, mirroring [ClipStore.sourceLabel].
String sourceLabelOf(ClipItem item) {
  final site = item.siteName?.trim();
  if (site != null && site.isNotEmpty) return site;
  return item.deviceSource ?? '网页';
}
