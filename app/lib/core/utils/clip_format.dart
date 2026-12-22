import '../../data/models/clip_item.dart';

/// Formats a clip timestamp the way the Stitch list cards show it: HH:mm on
/// the same day, otherwise MM-dd. Pure function exposed for unit testing.
String formatClipTime(DateTime value) {
  final local = value.toLocal();
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return '${two(local.hour)}:${two(local.minute)}';
  return '${two(local.month)}-${two(local.day)}';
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
