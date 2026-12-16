// Server-side live refresh: asks Claude (with the COPS MCP server attached via
// the MCP connector) to rebuild the missed-call board for one account.
// Runs on the server so the Anthropic credential never reaches the browser.
import Anthropic from "@anthropic-ai/sdk";

const COPS_MCP_URL = process.env.COPS_MCP_URL || "https://numa-cops.tools.numa.dev/mcp";
const MODEL = process.env.DISPATCH_MODEL || "claude-sonnet-4-6";
const MAX_CONTINUATIONS = 8; // pause_turn resumes while the COPS agent is still polling

export function buildPrompt(windowDays, accountName) {
  return "Use the COPS SE/PA agent (quick_lookup / ask_agent, async_mode as needed, polling get_async_result "
    + "until status is done \u2014 do not give up early, this can take several minutes) to reproduce this live for "
    + "account \"" + accountName + "\":\n\n"
    + "1) Over the last " + windowDays + " day(s), find callers who hung up on Numa more than once without "
    + "resolution (call_outcome = HANGUP, excluding BOT_HANDLED/PATCH as resolved, excluding USER_REPORTED_SPAM). "
    + "Join phonecall.participant_id to participant.address for the E.164 number, best available name from "
    + "participant or crm_contact/DMS, name_confidence high/low/unknown. Exclude institutional/corporate/toll-free "
    + "numbers, report how many were excluded.\n"
    + "2) For each caller with 2+ calls, take their SECOND call chronologically, convert to local dealership time, "
    + "and build a 24-bucket local-hour-of-day histogram of when second calls happen.\n"
    + "3) Compute the median gap in minutes between a caller's first and second call, and what percent of second "
    + "calls happen within 60 minutes of the first.\n\n"
    + "Respond with JSON only, no markdown, no commentary:\n"
    + "{\"institutional_excluded\":0,\"median_gap_minutes\":0,\"within_hour_pct\":0,"
    + "\"hour_histogram\":[0,0,...24 values...],"
    + "\"consumers\":[{\"number\":\"+15551234567\",\"name\":\"\",\"calls\":2,"
    + "\"first\":\"2026-08-01T00:00:00Z\",\"last\":\"2026-08-02T00:00:00Z\",\"avg_sec\":30.0,\"name_confidence\":\"high\"}]}";
}

function extractJson(text) {
  const cleaned = text.replace(/```json/g, "").replace(/```/g, "").trim();
  try {
    return JSON.parse(cleaned);
  } catch {
    // Tolerate a stray sentence around the object.
    const start = cleaned.indexOf("{");
    const end = cleaned.lastIndexOf("}");
    if (start === -1 || end <= start) throw new Error("Model reply contained no JSON object");
    return JSON.parse(cleaned.slice(start, end + 1));
  }
}

export function normalize(parsed) {
  return {
    calls: Array.isArray(parsed.consumers)
      ? parsed.consumers.map((c) => ({
          number: c.number,
          name: c.name || "",
          calls: c.calls,
          first: c.first ?? null,
          last: c.last ?? null,
          avgSec: c.avg_sec ?? null,
          nameConfidence: c.name_confidence || "unknown",
        }))
      : [],
    institutionalExcluded: parsed.institutional_excluded || 0,
    hourHistogram:
      Array.isArray(parsed.hour_histogram) && parsed.hour_histogram.length === 24 ? parsed.hour_histogram : null,
    medianGapMinutes: typeof parsed.median_gap_minutes === "number" ? parsed.median_gap_minutes : null,
    withinHourPct: typeof parsed.within_hour_pct === "number" ? parsed.within_hour_pct : null,
  };
}

export async function fetchMissedCalls(windowDays, accountName) {
  const client = new Anthropic({ timeout: 15 * 60 * 1000 });
  const mcpServer = { type: "url", url: COPS_MCP_URL, name: "cops-agent" };
  if (process.env.COPS_MCP_TOKEN) mcpServer.authorization_token = process.env.COPS_MCP_TOKEN;

  const messages = [{ role: "user", content: buildPrompt(windowDays, accountName) }];
  let final;
  for (let i = 0; i <= MAX_CONTINUATIONS; i++) {
    const stream = client.beta.messages.stream({
      model: MODEL,
      max_tokens: 64000,
      thinking: { type: "adaptive" },
      betas: ["mcp-client-2025-11-20"],
      mcp_servers: [mcpServer],
      tools: [{ type: "mcp_toolset", mcp_server_name: "cops-agent" }],
      messages,
    });
    final = await stream.finalMessage();
    if (final.stop_reason !== "pause_turn") break;
    messages.push({ role: "assistant", content: final.content });
  }

  if (final.stop_reason === "refusal") throw new Error("Request was declined by the model");
  if (final.stop_reason === "max_tokens") throw new Error("Model reply was cut off (max_tokens)");
  if (final.stop_reason === "pause_turn") throw new Error("COPS agent was still working after the continuation limit");

  const text = final.content
    .filter((b) => b.type === "text")
    .map((b) => b.text)
    .join("");
  return normalize(extractJson(text));
}

// Minimal Node http handler, shared by the Vite dev middleware and the prod server.
export async function handleMissedCallsRequest(req, res) {
  if (req.method !== "POST") {
    res.statusCode = 405;
    res.end();
    return;
  }
  let body = "";
  for await (const chunk of req) body += chunk;
  res.setHeader("Content-Type", "application/json");
  try {
    const { windowDays, accountName } = JSON.parse(body || "{}");
    if (!accountName) throw new Error("accountName is required");
    const result = await fetchMissedCalls(String(windowDays || "7"), accountName);
    res.end(JSON.stringify(result));
  } catch (e) {
    console.error("[missed-calls] live refresh failed:", e);
    res.statusCode = 502;
    res.end(JSON.stringify({ error: e instanceof Error ? e.message : String(e) }));
  }
}
