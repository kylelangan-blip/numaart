import { PhoneCall, Target } from "lucide-react";
import { BG, PANEL, PANEL_BORDER, TEXT, MUTED, INWINDOW, OVERDUE, PREVENT, INK, FONT } from "../theme.js";
import { formatNumber, hourLabel, minutesLeftInWindow, recommendedWindows, windowState } from "../lib/dispatch.js";

const sectionLabel = { fontSize: 11, fontWeight: 700, textTransform: "uppercase", letterSpacing: "0.1em" };
const axisLabel = { fontSize: 9, color: MUTED, fontFamily: FONT };

export function GoldenNowPanel({ queue }) {
  const inWindow = queue.filter((c) => windowState(c.last) === "inwindow");
  return (
    <div style={{ background: PANEL, borderRadius: 12, border: "1px solid " + INWINDOW + "50", padding: "18px 20px", marginBottom: 14 }}>
      <div style={{ display: "flex", alignItems: "center", gap: 8, marginBottom: 12 }}>
        <span style={{ width: 8, height: 8, borderRadius: "50%", background: INWINDOW, flexShrink: 0 }} />
        <span style={{ ...sectionLabel, color: INWINDOW }}>1 · Call these now — still inside the golden window</span>
        <span style={{ fontSize: 11, color: MUTED, marginLeft: "auto" }}>{inWindow.length}</span>
      </div>
      {inWindow.length === 0 ? (
        <div style={{ fontSize: 13, color: MUTED }}>Nobody's inside the golden window right now.</div>
      ) : (
        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          {inWindow.map((c) => {
            const leftMin = minutesLeftInWindow(c.last);
            return (
              <div key={c.number} style={{ display: "flex", alignItems: "center", gap: 12, padding: "8px 12px", background: BG, borderRadius: 8 }}>
                <span style={{ fontSize: 13, color: TEXT, fontWeight: 600, minWidth: 130 }}>{formatNumber(c.number)}</span>
                <span style={{ fontSize: 12, color: MUTED, flex: 1 }}>{c.name || "Name unknown"}</span>
                <span style={{ fontSize: 11, color: INWINDOW }}>{leftMin !== null ? leftMin + "m left" : ""}</span>
                <a
                  href={"tel:" + c.number}
                  style={{
                    display: "flex", alignItems: "center", gap: 5, padding: "5px 10px", borderRadius: 6,
                    background: INWINDOW, color: INK, fontSize: 10, fontWeight: 700,
                    letterSpacing: "0.05em", textTransform: "uppercase", textDecoration: "none",
                  }}
                >
                  <PhoneCall size={11} /> Call
                </a>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

export function PeakHoursPanel({ histogram, medianGap, withinHourPct }) {
  const max = Math.max(...histogram);
  const total = histogram.reduce((a, b) => a + b, 0);
  const rec = recommendedWindows(histogram);

  return (
    <div style={{ background: PANEL, borderRadius: 12, border: "1px solid " + PANEL_BORDER, padding: "18px 20px", marginBottom: 14 }}>
      <div style={{ display: "flex", alignItems: "center", gap: 8, marginBottom: 4 }}>
        <Target size={14} color={PREVENT} />
        <span style={{ ...sectionLabel, color: PREVENT }}>2 · Best times to call, at this store</span>
      </div>
      {rec.ranges.length > 0 && (
        <div style={{ fontSize: 15, color: TEXT, fontWeight: 600, margin: "10px 0 8px" }}>
          Focus phone coverage: {rec.ranges.join(" and ")}, especially around {rec.peakLabel}.
        </div>
      )}
      <p style={{ fontSize: 12, color: MUTED, margin: "0 0 14px", lineHeight: 1.6, maxWidth: 620 }}>
        Based on when second calls actually happen here, last 7 days ({max} of {total} second calls fell in that peak hour).
        Median time between a missed call and the follow-up call: <b style={{ color: TEXT }}>{Math.round(medianGap)} min</b> —
        <b style={{ color: TEXT }}> {withinHourPct.toFixed(0)}%</b> land inside the first hour.
      </p>
      <div style={{ display: "flex", alignItems: "flex-end", gap: 2, height: 54 }}>
        {histogram.map((n, h) => {
          const isPeak = n === max && max > 0;
          return (
            <div
              key={h}
              title={hourLabel(h) + ": " + n + " second calls"}
              style={{ flex: 1, display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "flex-end", height: "100%" }}
            >
              <div
                style={{
                  width: "100%", maxWidth: 10,
                  height: max > 0 ? Math.max(2, (n / max) * 42) : 2,
                  background: isPeak ? PREVENT : PREVENT + "55",
                  borderRadius: 2,
                }}
              />
            </div>
          );
        })}
      </div>
      <div style={{ display: "flex", justifyContent: "space-between", marginTop: 6 }}>
        {["12a", "6a", "12p", "6p", "12a"].map((l, i) => (
          <span key={i} style={axisLabel}>{l}</span>
        ))}
      </div>
    </div>
  );
}

const FRUSTRATION_BY_CALL = [15, 21, 30, 31, 34];

export function ImpactPanel() {
  const peak = Math.max(...FRUSTRATION_BY_CALL);
  return (
    <div style={{ background: PANEL, borderRadius: 12, border: "1px solid " + PANEL_BORDER, padding: "18px 20px", marginBottom: 20 }}>
      <div style={{ ...sectionLabel, color: MUTED, marginBottom: 12 }}>3 · What this is worth</div>
      <div style={{ display: "grid", gridTemplateColumns: "repeat(auto-fit, minmax(240px, 1fr))", gap: 14 }}>
        <div>
          <div style={{ display: "flex", alignItems: "baseline", gap: 10, marginBottom: 4 }}>
            <span style={{ fontSize: 22, fontWeight: 700, color: INWINDOW }}>3.3%</span>
            <span style={{ fontSize: 11, color: MUTED }}>call back within the hour</span>
          </div>
          <div style={{ display: "flex", alignItems: "baseline", gap: 10 }}>
            <span style={{ fontSize: 22, fontWeight: 700, color: OVERDUE }}>14.2%</span>
            <span style={{ fontSize: 11, color: MUTED }}>call back if you wait past it</span>
          </div>
          <div style={{ fontSize: 11, color: MUTED, marginTop: 8 }}>
            That's a caller ringing again — 4x more often when the callback is slow.
          </div>
        </div>
        <div>
          <div style={{ fontSize: 11, color: MUTED, marginBottom: 6 }}>Frustration climbs with every unresolved call:</div>
          <div style={{ display: "flex", gap: 4, alignItems: "flex-end", height: 34 }}>
            {FRUSTRATION_BY_CALL.map((v, i) => (
              <div
                key={i}
                title={v + "% frustrated"}
                style={{ flex: 1, display: "flex", flexDirection: "column", alignItems: "center", justifyContent: "flex-end", height: "100%" }}
              >
                <div
                  style={{
                    width: "100%", maxWidth: 14, height: (v / peak) * 30,
                    background: OVERDUE + (i === FRUSTRATION_BY_CALL.length - 1 ? "" : "88"), borderRadius: 2,
                  }}
                />
              </div>
            ))}
          </div>
          <div style={{ display: "flex", justifyContent: "space-between", ...axisLabel, marginTop: 4 }}>
            <span>1st</span><span>2nd</span><span>3rd</span><span>4th</span><span>5th</span>
          </div>
        </div>
      </div>
    </div>
  );
}
