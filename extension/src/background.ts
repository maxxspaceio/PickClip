/**
 * Service worker：右键菜单「剪藏此页」，采集结果暂存，弹窗打开时读取。
 */
import type { PageExtract } from './content';

const PENDING_KEY = 'weaveclip.pending';

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.create({
    id: 'weaveclip-clip',
    title: '剪藏此页到 Weaveclip',
    contexts: ['page', 'selection'],
  });
});

chrome.contextMenus.onClicked.addListener(async (info: any, tab: any) => {
  if (info.menuItemId !== 'weaveclip-clip' || !tab?.id) return;
  try {
    const res = await chrome.tabs.sendMessage(tab.id, { type: 'WEAVECLIP_EXTRACT' });
    if (res?.ok && res.page) {
      await chrome.storage.local.set({ [PENDING_KEY]: res.page as PageExtract });
    }
  } catch {
    // 页面未注入内容脚本（如 chrome:// 页面），静默忽略
  }
});

export { PENDING_KEY };
