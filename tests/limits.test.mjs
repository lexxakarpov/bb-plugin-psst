import assert from "node:assert/strict";
import { test } from "node:test";
import { limitsOf } from "../lib/limits.ts";

const now = 1_000_000;
const window = (windowMinutes, utilization, resetAt = now + 1) => ({ windowMinutes, utilization, resetAt });
const account = (provider, limitWindows, more = {}) => ({ provider, enabled: true, active: true, lastUsedAt: 1, limitWindows, ...more });
const on = { claude: true, codex: true };

test("each provider shows the windows of the account in use, the shorter one first", () => {
  const accounts = [
    account("codex", [window(10080, 0.034)]),
    account("claude", [window(10080, 0.51), window(300, 0.5)]),
    account("claude", [window(300, 0.9)], { active: false }),
  ];
  assert.deepEqual(limitsOf({ routing: on, accounts }, now), [
    { provider: "claude", windows: [{ label: "5h", used: 0.5, resetsAt: now + 1 }, { label: "7d", used: 0.51, resetsAt: now + 1 }] },
    { provider: "codex", windows: [{ label: "7d", used: 0.03, resetsAt: now + 1 }] },
  ]);
});

test("of several accounts that take turns it is the last one used", () => {
  const accounts = [account("claude", [window(300, 0.1)], { lastUsedAt: 5 }), account("claude", [window(300, 0.2)], { lastUsedAt: 9 })];
  assert.equal(limitsOf({ routing: on, accounts }, now)[0].windows[0].used, 0.2);
});

test("a window that has ended is empty again, and more than everything is everything", () => {
  const accounts = [account("claude", [window(300, 0.8, now), window(10080, 1.2, null)])];
  assert.deepEqual(limitsOf({ routing: on, accounts }, now)[0].windows, [
    { label: "5h", used: 0, resetsAt: null },
    { label: "7d", used: 1, resetsAt: null },
  ]);
});

test("a provider that does not go through the pooler, or has no limits to tell, is left out", () => {
  const accounts = [account("claude", [window(300, 0.5)]), account("codex", [{ windowMinutes: null, utilization: null }]), account("codex", [], { enabled: false })];
  assert.deepEqual(limitsOf({ routing: { claude: false, codex: true }, accounts }, now), []);
});
