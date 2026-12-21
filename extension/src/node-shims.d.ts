/**
 * 最小 Node 测试类型声明（无 @types/node 依赖）。
 * 正式开发可替换为 @types/node。
 */
declare module 'node:test' {
  export function test(name: string, fn: () => void | Promise<void>): void;
}

declare module 'node:assert/strict' {
  interface Assert {
    equal(actual: unknown, expected: unknown, message?: string): void;
    notEqual(actual: unknown, expected: unknown, message?: string): void;
    deepEqual(actual: unknown, expected: unknown, message?: string): void;
    ok(value: unknown, message?: string): void;
    rejects(
      block: () => Promise<unknown>,
      error?: RegExp | Error | ((err: unknown) => boolean),
      message?: string,
    ): Promise<void>;
  }
  const assert: Assert;
  export default assert;
}
