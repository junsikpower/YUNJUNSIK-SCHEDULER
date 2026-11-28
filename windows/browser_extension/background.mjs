import { makeRule } from './site_rules.mjs';

const bridgeUrl = 'ws://127.0.0.1:49362/focus';
const blockedUrl = chrome.runtime.getURL('blocked.html');
let socket;
let retryTimer;
let rules = [];
let patterns = [];
let applying = Promise.resolve();

function redirectTab(tabId, url) {
  if (tabId == null || !patterns.some((pattern) => pattern.test(url ?? ''))) return;
  return chrome.tabs.update(tabId, { url: blockedUrl }).catch(() => {});
}

function applySites(sites) {
  applying = applying.catch(console.error).then(async () => {
    const nextRules = sites.map((site, index) => makeRule(site, index + 1));
    const previousIds = rules.map((rule) => rule.id);
    await chrome.declarativeNetRequest.updateSessionRules({
      removeRuleIds: previousIds,
      addRules: nextRules,
    });
    rules = nextRules;
    patterns = rules.map((rule) => new RegExp(rule.condition.regexFilter));
    if (patterns.length > 0) {
      const tabs = await chrome.tabs.query({});
      await Promise.all(tabs.map((tab) => redirectTab(tab.id, tab.pendingUrl || tab.url)));
    }
  });
  applying.catch(console.error);
}

function connect() {
  if (socket) return;
  clearTimeout(retryTimer);
  const connection = new WebSocket(bridgeUrl);
  socket = connection;
  connection.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    if (message.type === 'state') applySites(message.sites);
  });
  connection.addEventListener('close', () => {
    if (socket !== connection) return;
    socket = undefined;
    applySites([]);
    retryTimer = setTimeout(connect, 2000);
  });
}

chrome.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.url) redirectTab(tabId, changeInfo.url);
});

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url !== blockedUrl || message !== 'openAlarmCenter') return;
  const connected = socket?.readyState === WebSocket.OPEN;
  if (connected) socket.send(message);
  reply({ connected });
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === 'scheduler-reconnect') connect();
});
chrome.alarms.create('scheduler-reconnect', { periodInMinutes: 0.5 });

// Session rules can outlive a service worker. Clear them before reconnecting
// so the browser stays available when the desktop app is closed.
applying = chrome.declarativeNetRequest.getSessionRules().then(async (existing) => {
  if (existing.length > 0) {
    await chrome.declarativeNetRequest.updateSessionRules({
      removeRuleIds: existing.map((rule) => rule.id),
    });
  }
});
applying.catch(console.error).finally(connect);
