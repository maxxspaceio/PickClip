/**
 * 云端 AI 摘要 / 分类 / 标签（OpenAI 兼容 /chat/completions）。
 * 与 Flutter 端 CloudAiProvider 的结构化解析保持一致：失败静默降级。
 */

export interface AiResult {
  summary: string;
  category: string;
  tags: string[];
}

/** 从模型输出中提取 JSON 对象，剥离代码块围栏与多余文字。 */
export function parseAiResult(raw: string): AiResult | null {
  if (!raw) return null;
  let text = raw.trim();
  const fence = text.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fence) text = fence[1].trim();
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start === -1 || end === -1 || end <= start) return null;
  try {
    const obj = JSON.parse(text.slice(start, end + 1));
    const summary = String(obj.summary ?? obj.excerpt ?? '').trim();
    const category = String(obj.category ?? obj.category_path ?? '').trim();
    const tags = Array.isArray(obj.tags)
      ? obj.tags.map((t: unknown) => String(t).trim()).filter(Boolean)
      : [];
    if (!summary && !category && tags.length === 0) return null;
    return { summary, category, tags };
  } catch {
    return null;
  }
}

/** 构造剪藏摘要 prompt。 */
export function buildClipPrompt(title: string, content: string): string {
  const body = content.slice(0, 6000);
  return [
    '你是剪藏助手。阅读下面的网页内容，输出严格 JSON（不要代码块、不要解释）：',
    '{"summary":"100字以内中文摘要","category":"一级/二级分类，如 AI/大模型","tags":["标签1","标签2"]}',
    `标题：${title}`,
    `正文：\n${body}`,
  ].join('\n');
}

export interface AiConfig {
  apiKey: string;
  baseUrl: string; // 如 https://api.deepseek.com
  model: string;
}

/** 调用 OpenAI 兼容接口；任何失败返回 null，不中断剪藏。 */
export async function callChat(
  cfg: AiConfig,
  prompt: string,
  fetchImpl: typeof fetch = fetch,
): Promise<string | null> {
  if (!cfg.apiKey) return null;
  try {
    const res = await fetchImpl(`${cfg.baseUrl.replace(/\/$/, '')}/chat/completions`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${cfg.apiKey}`,
      },
      body: JSON.stringify({
        model: cfg.model,
        messages: [{ role: 'user', content: prompt }],
        temperature: 0.2,
        response_format: { type: 'json_object' },
      }),
    });
    if (!res.ok) return null;
    const data = await res.json();
    const content = data?.choices?.[0]?.message?.content;
    return typeof content === 'string' ? content : null;
  } catch {
    return null;
  }
}
