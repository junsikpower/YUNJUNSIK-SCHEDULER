import { test } from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate } from 'node:timers/promises';

test('ordinary / overnight / digest: redirect only still-selected tabs on transition', async (t) => {
  const tabs = [
    { id: 1, url: 'https://www.video.example/watch?v=42' },
    { id: 2, url: 'https://video.example/safe' },
    { id: 3, url: 'https://other.example/watch' },
    { id: 4, url: 'https://video.example/watch', pendingUrl: 'https://other.example/' },
    { id: 5, url: 'https://video.example/watch' },
    { id: 6, url: 'chrome://settings/' },
  ];
  const redirects = [];
  let rules, listeners = {};
  const hook = { addListener() {} };
  const oldSocket = globalThis.WebSocket;
  t.after(() => {
    globalThis.WebSocket = oldSocket;
    delete globalThis.chrome;
  });
  globalThis.WebSocket = class {
    addEventListener(name, callback) { listeners[name] = callback; }
  };
  globalThis.chrome = {
    runtime: { getURL: (path) => 'chrome-extension://example/' + path, onMessage: hook },
    alarms: { onAlarm: hook, create() {} },
    tabs: {
      onUpdated: hook, onRemoved: hook,
      query: async () => tabs,
      get: async (id) => id === 5 ? { id, url: 'https://other.example/' } : tabs.find(tab => tab.id === id),
      update: async (id, opts) => redirects.push([id, opts.url]),
    },
    declarativeNetRequest: {
      getSessionRules: async () => [],
      updateSessionRules: async ({ addRules }) => { rules = addRules; },
    },
  };
  await import('../windows/browser_extension/background.mjs');
  await setImmediate();
  const sites = [{ host: 'video.example', port: null, path: '/watch' }];
  async function send(sites, overnight) {
    listeners.message({ data: JSON.stringify({ type: 'state', sites, overnight }) });
    await setImmediate();
  }
  await send(sites, false);
  assert.equal(rules.length, 1);
  assert.deepEqual(redirects, []);
  await send(sites, true);
  assert.deepEqual(redirects, [[1, 'chrome-extension://example/blocked.html']]);
  await send([], false);
  assert.deepEqual(rules, []);
  assert.equal(redirects.length, 1);
});
