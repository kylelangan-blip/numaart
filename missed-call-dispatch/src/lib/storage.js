import { ACCOUNT_NAME } from "../config.js";

function cacheKey() {
  return "missed_call_cache_v2:" + ACCOUNT_NAME.toLowerCase().replace(/[^a-z0-9]+/g, "-");
}

export function loadCache() {
  try {
    const raw = window.localStorage.getItem(cacheKey());
    return raw ? JSON.parse(raw) : null;
  } catch {
    return null;
  }
}

export function saveCache(snapshot) {
  try {
    window.localStorage.setItem(cacheKey(), JSON.stringify(snapshot));
  } catch {
    // Storage full or disabled: the board still works, it just won't persist.
  }
}
