/**
 * Service worker：右键菜单「剪藏此页」。
 *
 * The extracted page is staged in `pickclip.pending` for the popup handoff and
 * also written to the persistent offline queue (`pickclip.queue`) so the clip
 * survives a signed-out session, network drop, or popup close. The queue is
 * replayed against Supabase once a session is available (see popup.ts).
 */
import type { PageExtract } from './content';
import { buildClipPayload } from './payload';
import { chromeQueueStore, enqueue } from './queue';

const PENDING_KEY = 'pickclip.pending';

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({
    id: 'pickclip-clip',
    title: '剪藏此页到 PickClip',
    contexts: ['page', 'selection'],
  });
});

chrome.contextMenus.onClicked.addListener(async (info: any, tab: any) => {
  if (info.menuItemId !== 'pickclip-clip' || !tab?.id) return;
  try {
    const res = await chrome.tabs.sendMessage(tab.id, { type: 'PICKCLIP_EXTRACT' });
    if (res?.ok && res.page) {
      const page = res.page as PageExtract;
      await chrome.storage.local.set({ [PENDING_KEY]: page });

      // Persist to the offline queue; duplicates collapse by canonical URL
      // + content hash on the next enqueue.
      const built = await buildClipPayload(page, [], null, crypto.randomUUID());
      await enqueue(chromeQueueStore(), built.item, built.tags);
    }
  } catch {
    // 页面未注入内容脚本（如 chrome:// 页面），静默忽略
  }
});

export { PENDING_KEY };
