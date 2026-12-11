export const isTrustedPushEndpoint = (endpoint: unknown): endpoint is string => {
  if (typeof endpoint !== "string" || endpoint.length > 2048) return false;
  try {
    const parsed = new URL(endpoint);
    const host = parsed.hostname.toLowerCase();
    const trustedHost = host === "fcm.googleapis.com" ||
      host === "android.googleapis.com" ||
      host === "web.push.apple.com" ||
      host === "push.services.mozilla.com" ||
      host.endsWith(".push.services.mozilla.com") ||
      host.endsWith(".notify.windows.com");
    return parsed.protocol === "https:" &&
      !parsed.username && !parsed.password &&
      (!parsed.port || parsed.port === "443") &&
      trustedHost;
  } catch {
    return false;
  }
};

export const isValidPushSubscription = (value: unknown): value is Record<string, unknown> => {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const subscription = value as Record<string, unknown>;
  const keys = subscription.keys;
  if (!keys || typeof keys !== "object" || Array.isArray(keys)) return false;
  const keySet = keys as Record<string, unknown>;
  return isTrustedPushEndpoint(subscription.endpoint) &&
    typeof keySet.p256dh === "string" &&
    /^[A-Za-z0-9_-]{80,100}$/.test(keySet.p256dh) &&
    typeof keySet.auth === "string" &&
    /^[A-Za-z0-9_-]{16,32}$/.test(keySet.auth);
};
