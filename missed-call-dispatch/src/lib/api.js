// Calls the server-side refresh endpoint (server/missedCalls.js), which talks
// to Claude + the COPS MCP server. The API key stays on the server.
export async function fetchMissedCalls(windowDays, accountName) {
  const res = await fetch("/api/missed-calls", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ windowDays, accountName }),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || "Refresh failed with HTTP " + res.status);
  return data;
}
