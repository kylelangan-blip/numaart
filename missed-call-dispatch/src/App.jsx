import { useEffect, useMemo, useState } from "react";
import { ListChecks, PhoneMissed, Radio, RefreshCw, Share2, Target } from "lucide-react";
import { BG, PANEL, PANEL_BORDER, TEXT, MUTED, OVERDUE, INK, FONT } from "./theme.js";
import { ACCOUNT_NAME } from "./config.js";
import {
  SEED_CALLERS, SEED_HOUR_HISTOGRAM, SEED_INSTITUTIONAL_EXCLUDED, SEED_MEDIAN_GAP_MIN,
  SEED_SYNCED_AT, SEED_WINDOW_DAYS, SEED_WITHIN_HOUR_PCT,
} from "./seed.js";
import { buildDigestText, buildQueue, relTime, windowState } from "./lib/dispatch.js";
import { fetchMissedCalls } from "./lib/api.js";
import { loadCache, saveCache } from "./lib/storage.js";
import { GoldenNowPanel, ImpactPanel, PeakHoursPanel } from "./components/Panels.jsx";
import { CallerRow, EmptyQueue, FocusCard } from "./components/Callers.jsx";
import { SharePanel } from "./components/SharePanel.jsx";

const SEED_BOARD = {
  callers: SEED_CALLERS,
  syncedAt: SEED_SYNCED_AT,
  resolved: {},
  institutionalExcluded: SEED_INSTITUTIONAL_EXCLUDED,
  hourHistogram: SEED_HOUR_HISTOGRAM,
  medianGap: SEED_MEDIAN_GAP_MIN,
  withinHourPct: SEED_WITHIN_HOUR_PCT,
};

// Board state = seed, overlaid with whatever was cached from the last session.
function initialBoard() {
  const cached = loadCache() || {};
  const board = { ...SEED_BOARD };
  if (Array.isArray(cached.callers)) board.callers = cached.callers;
  if (cached.syncedAt) board.syncedAt = cached.syncedAt;
  if (cached.resolved && typeof cached.resolved === "object") board.resolved = cached.resolved;
  if (typeof cached.institutionalExcluded === "number") board.institutionalExcluded = cached.institutionalExcluded;
  if (Array.isArray(cached.hourHistogram) && cached.hourHistogram.length === 24) board.hourHistogram = cached.hourHistogram;
  if (typeof cached.medianGap === "number") board.medianGap = cached.medianGap;
  if (typeof cached.withinHourPct === "number") board.withinHourPct = cached.withinHourPct;
  return board;
}

const MODES = [
  { id: "focus", label: "Focus", icon: Target },
  { id: "list", label: "Full list", icon: ListChecks },
  { id: "share", label: "Share", icon: Share2 },
];

export default function MissedCallDispatch() {
  const [board, setBoard] = useState(initialBoard);
  const [windowDays] = useState(SEED_WINDOW_DAYS);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);
  const [mode, setMode] = useState("focus");
  const [focusIndex, setFocusIndex] = useState(0);
  const [, setTick] = useState(0);

  const { callers, resolved, hourHistogram, medianGap, withinHourPct, institutionalExcluded, syncedAt } = board;

  // Persist every board change.
  useEffect(() => saveCache(board), [board]);

  // Golden-window countdowns are time-based; re-render every 30s so they stay honest.
  useEffect(() => {
    const id = setInterval(() => setTick((t) => t + 1), 30000);
    return () => clearInterval(id);
  }, []);

  async function sync() {
    setLoading(true);
    setError(null);
    try {
      const result = await fetchMissedCalls(windowDays, ACCOUNT_NAME);
      setBoard((prev) => ({
        ...prev,
        callers: result.calls,
        institutionalExcluded: result.institutionalExcluded,
        hourHistogram: result.hourHistogram ?? prev.hourHistogram,
        medianGap: result.medianGapMinutes ?? prev.medianGap,
        withinHourPct: result.withinHourPct ?? prev.withinHourPct,
        syncedAt: new Date().toISOString(),
      }));
      setFocusIndex(0);
    } catch (e) {
      setError("Live refresh didn't come back cleanly (" + e.message + "). Showing the last known board.");
    } finally {
      setLoading(false);
    }
  }

  function toggleResolve(number) {
    setBoard((prev) => {
      const next = { ...prev.resolved };
      if (next[number]) delete next[number];
      else next[number] = true;
      return { ...prev, resolved: next };
    });
  }

  const queue = useMemo(() => buildQueue(callers, resolved), [callers, resolved]);
  const focusAt = Math.min(focusIndex, Math.max(0, queue.length - 1));

  const inWindowCount = queue.filter((c) => windowState(c.last) === "inwindow").length;
  const overdueCount = queue.filter((c) => windowState(c.last) === "overdue").length;

  function markDoneFocus() {
    const c = queue[focusAt];
    if (c) toggleResolve(c.number);
    // Index stays put: the list shrinks and the next caller slides into place.
    if (focusAt >= queue.length - 1) setFocusIndex(Math.max(0, queue.length - 2));
  }

  return (
    <div className="dispatch-root" style={{ fontFamily: FONT, background: BG, minHeight: "100vh", padding: "32px 28px", color: TEXT, boxSizing: "border-box", maxWidth: 1040, margin: "0 auto" }}>
      <style>{`
        @keyframes spin { to { transform: rotate(360deg); } }
        @media print {
          body, #root { background: #fff !important; }
          body * { visibility: hidden; }
          .printable-digest, .printable-digest * { visibility: visible; }
          .printable-digest {
            position: absolute; top: 0; left: 0; width: 100%;
            background: #fff !important; color: #000 !important; border: none !important;
          }
        }
      `}</style>

      <header style={{ display: "flex", alignItems: "flex-start", justifyContent: "space-between", flexWrap: "wrap", gap: 16, marginBottom: 20 }}>
        <div>
          <div style={{ display: "flex", alignItems: "center", gap: 8, marginBottom: 8 }}>
            <Radio size={13} color={OVERDUE} />
            <span style={{ fontSize: 10, fontWeight: 700, color: OVERDUE, letterSpacing: "0.16em", textTransform: "uppercase" }}>
              Callback Queue · {ACCOUNT_NAME}
            </span>
          </div>
          <h1 style={{ fontSize: 34, fontWeight: 400, margin: 0, letterSpacing: "-0.01em", color: TEXT }}>
            Speed <b style={{ fontWeight: 700 }}>beats</b> the list
          </h1>
          <p style={{ fontSize: 13, color: MUTED, margin: "8px 0 0", maxWidth: 560, lineHeight: 1.6 }}>
            Call back inside the hour and 3.3% of callers ring again. Miss that window and it's 14.2% — four times worse.
            Sorted to protect the ones you can still catch first
            {[
              inWindowCount > 0 ? inWindowCount + " are still inside the window right now" : null,
              overdueCount > 0 ? overdueCount + " are long overdue and come last" : null,
            ].filter(Boolean).map((part, i) => (i === 0 ? ": " : ", ") + part).join("")}.
          </p>
          <div style={{ fontSize: 10, color: MUTED, marginTop: 10, textTransform: "uppercase", letterSpacing: "0.06em" }}>
            {institutionalExcluded} institutional / OEM / vendor numbers excluded from this list
          </div>
        </div>

        <div style={{ display: "flex", flexDirection: "column", alignItems: "flex-end", gap: 10 }}>
          <div role="tablist" style={{ display: "flex", gap: 4, background: PANEL, border: "1px solid " + PANEL_BORDER, borderRadius: 8, padding: 3 }}>
            {MODES.map(({ id, label, icon: Icon }) => {
              const active = mode === id;
              return (
                <button
                  key={id}
                  type="button"
                  role="tab"
                  aria-selected={active}
                  onClick={() => {
                    setMode(id);
                    if (id === "focus") setFocusIndex(0);
                  }}
                  style={{
                    display: "flex", alignItems: "center", gap: 6, padding: "6px 12px", borderRadius: 6, border: "none", cursor: "pointer",
                    background: active ? OVERDUE : "transparent", color: active ? INK : MUTED,
                    fontSize: 11, fontWeight: 700, letterSpacing: "0.04em", textTransform: "uppercase",
                  }}
                >
                  <Icon size={12} /> {label}
                </button>
              );
            })}
          </div>
          <button
            type="button"
            onClick={sync}
            disabled={loading}
            style={{
              display: "flex", alignItems: "center", gap: 7, padding: "8px 14px", borderRadius: 8,
              border: "1px solid " + PANEL_BORDER, background: PANEL, color: TEXT,
              fontSize: 11, fontWeight: 700, letterSpacing: "0.06em", textTransform: "uppercase",
              cursor: loading ? "default" : "pointer",
            }}
          >
            <RefreshCw size={12} style={{ animation: loading ? "spin 0.9s linear infinite" : "none" }} />
            {loading ? "Syncing live" : "Refresh (live, ~2-6 min)"}
          </button>
          {syncedAt && <span style={{ fontSize: 10, color: MUTED }}>synced {relTime(syncedAt)}</span>}
        </div>
      </header>

      <GoldenNowPanel queue={queue} />
      <PeakHoursPanel histogram={hourHistogram} medianGap={medianGap} withinHourPct={withinHourPct} />
      <ImpactPanel />

      {error && (
        <div
          role="alert"
          style={{
            display: "flex", alignItems: "center", gap: 8, padding: "10px 16px", marginBottom: 16,
            background: OVERDUE + "14", border: "1px solid " + OVERDUE + "40", borderRadius: 8, fontSize: 12, color: OVERDUE,
          }}
        >
          {error}
        </div>
      )}

      {queue.length === 0 && mode !== "share" && <EmptyQueue icon={PhoneMissed} />}

      {queue.length > 0 && mode === "focus" && (
        <FocusCard
          c={queue[focusAt]}
          index={focusAt}
          total={queue.length}
          onDone={markDoneFocus}
          onSkip={() => setFocusIndex(Math.min(focusAt + 1, queue.length - 1))}
          onBack={() => setFocusIndex(Math.max(focusAt - 1, 0))}
        />
      )}

      {queue.length > 0 && mode === "list" && (
        <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
          {queue.map((c) => (
            <CallerRow key={c.number} c={c} onResolve={toggleResolve} />
          ))}
        </div>
      )}

      {mode === "share" && <SharePanel digest={buildDigestText(queue, hourHistogram, ACCOUNT_NAME)} />}
    </div>
  );
}
