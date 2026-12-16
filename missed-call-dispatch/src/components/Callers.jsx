import { CheckCircle2, ChevronLeft, ChevronRight, PhoneCall, PhoneOff } from "lucide-react";
import { PANEL, PANEL_BORDER, TEXT, MUTED, RESOLVED, INK } from "../theme.js";
import {
  STATE_COLOR, STATE_LABEL, formatNumber, likelyConnectionFailure, minsLeftLabel, relTime, windowState,
} from "../lib/dispatch.js";

function StatePill({ state }) {
  return (
    <span
      style={{
        fontSize: 9, fontWeight: 700, letterSpacing: "0.1em", textTransform: "uppercase",
        color: INK, background: STATE_COLOR[state], padding: "3px 10px", borderRadius: 20, whiteSpace: "nowrap",
      }}
    >
      {STATE_LABEL[state]}
    </span>
  );
}

const ghostButton = {
  display: "flex", alignItems: "center", gap: 4, background: "transparent", border: "none",
  fontSize: 11, letterSpacing: "0.05em", textTransform: "uppercase",
};

export function CallerRow({ c, onResolve }) {
  const state = windowState(c.last);
  const color = STATE_COLOR[state];
  const connFail = likelyConnectionFailure(c);

  return (
    <div
      style={{
        display: "flex", alignItems: "center", gap: 16, padding: "14px 18px", flexWrap: "wrap",
        background: PANEL, border: "1px solid " + color + "50", borderRadius: 14,
      }}
    >
      <div style={{ flex: 1, minWidth: 220 }}>
        <div style={{ display: "flex", alignItems: "baseline", gap: 10, flexWrap: "wrap" }}>
          <span style={{ fontSize: 15, color: TEXT, fontWeight: 600, letterSpacing: "0.01em" }}>{formatNumber(c.number)}</span>
          <span style={{ fontSize: 12, color: c.name ? MUTED : RESOLVED, fontStyle: c.name ? "normal" : "italic" }}>
            {c.name || "Name unknown"}
            {c.nameConfidence === "low" ? " (unconfirmed)" : ""}
          </span>
          <StatePill state={state} />
        </div>
        <div style={{ fontSize: 11, color: MUTED, marginTop: 6 }}>
          Called {c.calls}x{c.avgSec !== null && c.avgSec !== undefined ? " · avg " + Math.round(c.avgSec) + "s" : ""}
          {connFail ? " · may not have connected" : ""}
        </div>
      </div>
      <div style={{ textAlign: "right", flexShrink: 0 }}>
        <div style={{ fontSize: 11, color: MUTED, marginBottom: 8 }}>last try {relTime(c.last)}</div>
        <div style={{ display: "flex", gap: 8, justifyContent: "flex-end" }}>
          <a
            href={"tel:" + c.number}
            style={{
              display: "flex", alignItems: "center", gap: 6, padding: "8px 14px", borderRadius: 8,
              background: color, color: INK, fontSize: 11, fontWeight: 700, letterSpacing: "0.06em",
              textTransform: "uppercase", textDecoration: "none",
            }}
          >
            <PhoneCall size={13} /> Call
          </a>
          <button
            type="button"
            onClick={() => onResolve(c.number)}
            title="Mark resolved"
            aria-label={"Mark " + formatNumber(c.number) + " resolved"}
            style={{
              display: "flex", alignItems: "center", justifyContent: "center", width: 32,
              borderRadius: 8, border: "1px solid " + PANEL_BORDER, background: "transparent", color: MUTED, cursor: "pointer",
            }}
          >
            <CheckCircle2 size={14} />
          </button>
        </div>
      </div>
    </div>
  );
}

export function FocusCard({ c, index, total, onDone, onSkip, onBack }) {
  const state = windowState(c.last);
  const color = STATE_COLOR[state];
  const connFail = likelyConnectionFailure(c);
  const left = minsLeftLabel(c.last);
  const atStart = index === 0;
  const atEnd = index >= total - 1;

  return (
    <div style={{ background: PANEL, borderRadius: 14, border: "1px solid " + color + "50", padding: "28px 26px" }}>
      <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", marginBottom: 18 }}>
        <span style={{ fontSize: 10, color: MUTED, letterSpacing: "0.06em" }}>
          {index + 1} of {total} to call
        </span>
        <StatePill state={state} />
      </div>

      <div style={{ fontSize: 28, fontWeight: 700, color: TEXT, marginBottom: 4, letterSpacing: "-0.01em" }}>
        {c.name || "Name unknown"}
      </div>
      <div style={{ fontSize: 20, color, marginBottom: 14 }}>{formatNumber(c.number)}</div>

      <div style={{ fontSize: 13, color: MUTED, lineHeight: 1.7, marginBottom: 20 }}>
        Called {c.calls}x, last try {relTime(c.last)}. {left ? left + "." : ""}
        {connFail
          ? " Short calls suggest they may not have heard an agent — lead with “following up,” not “sorry we missed you.”"
          : ""}
      </div>

      <div style={{ display: "flex", gap: 10 }}>
        <a
          href={"tel:" + c.number}
          style={{
            flex: 1, display: "flex", alignItems: "center", justifyContent: "center", gap: 8,
            padding: 14, borderRadius: 10, background: color, color: INK,
            fontSize: 13, fontWeight: 700, letterSpacing: "0.08em", textTransform: "uppercase", textDecoration: "none",
          }}
        >
          {connFail ? <PhoneOff size={16} /> : <PhoneCall size={16} />} Call now
        </a>
        <button
          type="button"
          onClick={onDone}
          style={{
            padding: "14px 18px", borderRadius: 10, border: "1px solid " + PANEL_BORDER, background: "transparent",
            color: TEXT, fontSize: 12, fontWeight: 700, cursor: "pointer", letterSpacing: "0.06em", textTransform: "uppercase",
          }}
        >
          Done
        </button>
      </div>

      <div style={{ display: "flex", justifyContent: "space-between", marginTop: 16 }}>
        <button type="button" onClick={onBack} disabled={atStart} style={{ ...ghostButton, color: atStart ? RESOLVED : MUTED, cursor: atStart ? "default" : "pointer" }}>
          <ChevronLeft size={13} /> Back
        </button>
        <button type="button" onClick={onSkip} disabled={atEnd} style={{ ...ghostButton, color: atEnd ? RESOLVED : MUTED, cursor: atEnd ? "default" : "pointer" }}>
          Skip for now <ChevronRight size={13} />
        </button>
      </div>
    </div>
  );
}

export function EmptyQueue({ icon: Icon }) {
  return (
    <div style={{ textAlign: "center", padding: "70px 20px", color: MUTED, background: PANEL, border: "1px dashed " + PANEL_BORDER, borderRadius: 12 }}>
      <Icon size={22} color={MUTED} style={{ marginBottom: 10 }} />
      <div style={{ fontSize: 14 }}>Queue's clear. Everyone's been called back.</div>
    </div>
  );
}
