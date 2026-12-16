import { useEffect, useRef, useState } from "react";
import { Check, Copy, Printer } from "lucide-react";
import { BG, PANEL, PANEL_BORDER, TEXT, MUTED, INWINDOW, OVERDUE, INK, FONT } from "../theme.js";

const actionButton = {
  display: "flex", alignItems: "center", gap: 7, padding: "10px 18px", borderRadius: 8,
  fontSize: 12, fontWeight: 700, letterSpacing: "0.06em", textTransform: "uppercase", cursor: "pointer",
};

export function SharePanel({ digest }) {
  const [copyState, setCopyState] = useState("idle"); // idle | copied | failed
  const timer = useRef(null);
  useEffect(() => () => clearTimeout(timer.current), []);

  async function copyDigest() {
    try {
      await navigator.clipboard.writeText(digest);
      setCopyState("copied");
    } catch {
      setCopyState("failed");
    }
    clearTimeout(timer.current);
    timer.current = setTimeout(() => setCopyState("idle"), 2000);
  }

  const copied = copyState === "copied";
  return (
    <div>
      <div className="no-print" style={{ display: "flex", gap: 10, marginBottom: 14, flexWrap: "wrap" }}>
        <button type="button" onClick={copyDigest} style={{ ...actionButton, border: "none", background: copied ? INWINDOW : OVERDUE, color: INK }}>
          {copied ? <Check size={14} /> : <Copy size={14} />}
          {copied ? "Copied" : copyState === "failed" ? "Copy blocked — select the text" : "Copy for text / Slack"}
        </button>
        <button type="button" onClick={() => window.print()} style={{ ...actionButton, border: "1px solid " + PANEL_BORDER, background: PANEL, color: TEXT }}>
          <Printer size={14} /> Print for the desk
        </button>
      </div>
      <p className="no-print" style={{ fontSize: 11, color: MUTED, margin: "0 0 14px", lineHeight: 1.6, maxWidth: 560 }}>
        Plain-language version for the store — no login, no dashboard, nothing Numa-specific. Paste it into a text,
        Slack message, or print it for the front desk.
      </p>
      <pre
        className="printable-digest"
        style={{
          background: BG, border: "1px solid " + PANEL_BORDER, borderRadius: 10, padding: "20px 22px",
          fontFamily: FONT, fontSize: 12.5, lineHeight: 1.8, color: TEXT,
          whiteSpace: "pre-wrap", wordBreak: "break-word", margin: 0,
        }}
      >
        {digest}
      </pre>
    </div>
  );
}
