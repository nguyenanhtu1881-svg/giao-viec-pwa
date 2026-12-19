const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs.readFileSync("sw.js", "utf8");

async function clickNotification({ windows, notificationUrl = "./xe/123" }) {
  let clickHandler;
  const scope = "https://example.test/giao-viec-pwa/";
  const calls = [];
  const self = {
    registration: { scope },
    addEventListener(type, handler) {
      if (type === "notificationclick") clickHandler = handler;
    },
  };
  const clients = {
    async matchAll() { return windows; },
    async openWindow(url) { calls.push(["openWindow", url]); },
  };
  vm.runInNewContext(source, { self, clients, URL, Promise });
  let completion;
  const event = {
    notification: {
      data: { url: notificationUrl },
      close() { calls.push(["close"]); },
    },
    waitUntil(promise) { completion = promise; },
  };
  clickHandler(event);
  await completion;
  return calls;
}

test("notification click navigates and focuses an existing app window", async () => {
  const calls = [];
  const windowClient = {
    url: "https://example.test/giao-viec-pwa/",
    async navigate(url) { calls.push(["navigate", url]); },
    async focus() { calls.push(["focus"]); },
  };
  const result = await clickNotification({ windows: [windowClient] });
  assert.deepEqual(result, [["close"], ["navigate", "https://example.test/giao-viec-pwa/xe/123"], ["focus"]]);
});

test("notification click opens the app when no app window exists", async () => {
  const result = await clickNotification({ windows: [] });
  assert.deepEqual(result, [["close"], ["openWindow", "https://example.test/giao-viec-pwa/xe/123"]]);
});

test("notification click rejects an external destination", async () => {
  const result = await clickNotification({
    windows: [],
    notificationUrl: "https://attacker.test/phishing",
  });
  assert.deepEqual(result, [["close"], ["openWindow", "https://example.test/giao-viec-pwa/"]]);
});
