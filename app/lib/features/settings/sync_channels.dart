// Sync channels and external importers shown on the "同步与导入导出" screen.
//
// This model is declarative only: it records which channels are supported by
// the current local-first / Supabase architecture and which are placeholders
// awaiting backend or native configuration. Placeholder entries expose no
// network client, endpoint or callback; the UI renders them disabled with an
// explicit blocker note instead of pretending the channel works.

enum SyncChannelStatus {
  /// Implemented inside the existing local database or Supabase code path.
  available,

  /// Placeholder only: backend, credentials or native capability are missing.
  blocked,
}

/// A remote storage / sync channel entry for the settings screen.
class SyncChannel {
  const SyncChannel({
    required this.id,
    required this.label,
    required this.status,
    required this.description,
    this.blocker,
  });

  final String id;
  final String label;
  final SyncChannelStatus status;
  final String description;

  /// Non-empty only when [status] is [SyncChannelStatus.blocked]; explains
  /// the missing backend / native dependency.
  final String? blocker;

  bool get isAvailable => status == SyncChannelStatus.available;

  /// Local SQLite store plus the optional Supabase cloud sync.
  static const List<SyncChannel> channels = [
    SyncChannel(
      id: 'local',
      label: '本机本地存储',
      status: SyncChannelStatus.available,
      description: 'SQLite 本地优先，离线可用；全部剪藏保存在本机数据库。',
    ),
    SyncChannel(
      id: 'supabase',
      label: 'Supabase 云端同步',
      status: SyncChannelStatus.available,
      description: '登录后与 Supabase 仓库双向同步；未配置密钥时处于本地模式。',
    ),
    SyncChannel(
      id: 'webdav',
      label: 'WebDAV / 坚果云',
      status: SyncChannelStatus.blocked,
      description: 'WebDAV 远程仓库备份。',
      blocker: '暂未接入：需要 WebDAV 客户端、服务器地址与凭据配置；当前版本不发起任何 WebDAV 网络请求。',
    ),
    SyncChannel(
      id: 's3',
      label: 'S3 / Cloudflare R2 对象存储',
      status: SyncChannelStatus.blocked,
      description: '对象存储备份与多端同步。',
      blocker: '暂未接入：需要对象存储 endpoint、bucket 与访问密钥配置；当前版本不发起 S3 / R2 网络请求。',
    ),
    SyncChannel(
      id: 'lan',
      label: '局域网直连（LAN）',
      status: SyncChannelStatus.blocked,
      description: '同一局域网内设备之间直接传输。',
      blocker: '暂未接入：需要局域网设备发现与对等连接的原生能力；当前版本不提供 LAN 传输通道。',
    ),
  ];

  static List<SyncChannel> get available =>
      channels.where((c) => c.isAvailable).toList();

  static List<SyncChannel> get blocked =>
      channels.where((c) => !c.isAvailable).toList();
}

/// A third-party source that could feed clips into the library.
///
/// Only local file-based bookmark import is wired through the existing file
/// picker; service-backed importers are placeholders with no network client.
class ExternalImporter {
  const ExternalImporter({
    required this.id,
    required this.label,
    required this.status,
    required this.description,
    this.blocker,
  });

  final String id;
  final String label;
  final SyncChannelStatus status;
  final String description;
  final String? blocker;

  bool get isAvailable => status == SyncChannelStatus.available;

  static const List<ExternalImporter> importers = [
    ExternalImporter(
      id: 'chrome-bookmarks',
      label: 'Chrome / 浏览器书签 HTML',
      status: SyncChannelStatus.available,
      description: '通过下方“选择书签 / CSV 文件”导入本地导出的书签 HTML 文件。',
    ),
    ExternalImporter(
      id: 'obsidian',
      label: 'Obsidian 笔记库',
      status: SyncChannelStatus.blocked,
      description: '扫描本地 vault 并导入 Markdown 笔记。',
      blocker: '暂未接入：需要 vault 路径扫描与 front matter 解析；当前仅支持通用 Markdown 文件导入。',
    ),
    ExternalImporter(
      id: 'notion',
      label: 'Notion 工作区',
      status: SyncChannelStatus.blocked,
      description: '导入 Notion 页面与数据库条目。',
      blocker: '暂未接入：需要 Notion OAuth 与 API 集成；当前版本不发起 Notion 网络请求。',
    ),
    ExternalImporter(
      id: 'readwise',
      label: 'Readwise 高亮',
      status: SyncChannelStatus.blocked,
      description: '导入阅读器高亮与笔记。',
      blocker: '暂未接入：需要 Readwise API token；当前版本不发起 Readwise 网络请求。',
    ),
    ExternalImporter(
      id: 'pocket',
      label: 'Pocket 收藏',
      status: SyncChannelStatus.blocked,
      description: '导入 Pocket 已保存链接。',
      blocker: '暂未接入：需要 Pocket OAuth；当前版本不发起 Pocket 网络请求。',
    ),
  ];

  static List<ExternalImporter> get available =>
      importers.where((i) => i.isAvailable).toList();

  static List<ExternalImporter> get blocked =>
      importers.where((i) => !i.isAvailable).toList();
}
