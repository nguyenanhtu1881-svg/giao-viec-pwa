import { assert, assertEquals } from "jsr:@std/assert@1";
import { isTrustedPushEndpoint, isValidPushRecipientList, isValidPushSubscription } from "./validation.ts";

const validKeys = {
  p256dh: "A".repeat(87),
  auth: "B".repeat(22),
};

Deno.test("accepts supported browser push services", () => {
  for (const endpoint of [
    "https://fcm.googleapis.com/fcm/send/example",
    "https://updates.push.services.mozilla.com/wpush/v2/example",
    "https://web.push.apple.com/example",
    "https://wns2-example.notify.windows.com/w/?token=example",
  ]) {
    assert(isTrustedPushEndpoint(endpoint), endpoint);
    assert(isValidPushSubscription({ endpoint, keys: validKeys }), endpoint);
  }
});

Deno.test("rejects untrusted, insecure, and malformed endpoints", () => {
  for (const endpoint of [
    "http://fcm.googleapis.com/fcm/send/example",
    "https://localhost/admin",
    "https://127.0.0.1/",
    "https://attacker.example/push",
    "https://fcm.googleapis.com.evil.example/push",
    "https://user:pass@fcm.googleapis.com/push",
    "https://fcm.googleapis.com:8443/push",
    "not a URL",
  ]) {
    assertEquals(isTrustedPushEndpoint(endpoint), false, endpoint);
  }
});

Deno.test("rejects malformed keys and oversized endpoints", () => {
  const endpoint = "https://fcm.googleapis.com/fcm/send/example";
  assertEquals(isValidPushSubscription({ endpoint, keys: { p256dh: "short", auth: "short" } }), false);
  assertEquals(isValidPushSubscription({ endpoint, keys: { p256dh: "A".repeat(87), auth: "!" .repeat(22) } }), false);
  assertEquals(isValidPushSubscription({ endpoint: "https://fcm.googleapis.com/" + "x".repeat(2050), keys: validKeys }), false);
  assertEquals(isValidPushSubscription(null), false);
});

Deno.test("push recipients must be unique active assignees", () => {
  const assigned = [
    "00000000-0000-4000-8000-000000000001",
    "00000000-0000-4000-8000-000000000002",
  ];
  assert(isValidPushRecipientList([assigned[0]], assigned));
  assert(isValidPushRecipientList(assigned, assigned));
  assertEquals(isValidPushRecipientList([], assigned), false);
  assertEquals(isValidPushRecipientList([assigned[0], assigned[0]], assigned), false);
  assertEquals(isValidPushRecipientList(["00000000-0000-4000-8000-000000000003"], assigned), false);
  assertEquals(isValidPushRecipientList(["not-a-uuid"], assigned), false);
  assertEquals(isValidPushRecipientList(null, assigned), false);
});

Deno.test("push recipient list enforces the 100-recipient limit", () => {
  const ids = Array.from({ length: 100 }, (_, index) =>
    `00000000-0000-4000-8000-${String(index + 1).padStart(12, "0")}`
  );
  assert(isValidPushRecipientList(ids, ids));
  assertEquals(isValidPushRecipientList([...ids, "00000000-0000-4000-8000-000000000101"], [
    ...ids,
    "00000000-0000-4000-8000-000000000101",
  ]), false);
});
