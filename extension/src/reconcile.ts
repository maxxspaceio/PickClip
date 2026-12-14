/**
 * 标签 / 集合名称对账（纯函数），与 Flutter 端 reconcileNames 一致：
 * 已存在的名字复用 id，缺失的名字待插入，去重并丢弃空白。
 */

export interface ExistingName {
  id: string;
  name: string;
}

export interface ReconcilePlan {
  /** 待插入的新名字（已去重、去空白）。 */
  missing: string[];
  /** 名字 -> 已有 id（缺失的名字不在此表，插入后再补）。 */
  nameToId: Record<string, string>;
}

export function normalizeNames(names: string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of names) {
    const name = raw.trim();
    if (!name || seen.has(name)) continue;
    seen.add(name);
    out.push(name);
  }
  return out;
}

export function reconcileNames(desired: string[], existing: ExistingName[]): ReconcilePlan {
  const wanted = normalizeNames(desired);
  const nameToId: Record<string, string> = {};
  for (const row of existing) {
    nameToId[row.name] = row.id;
  }
  const missing: string[] = [];
  for (const name of wanted) {
    if (!(name in nameToId)) missing.push(name);
  }
  return { missing, nameToId };
}
