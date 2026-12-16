import { GOLDEN_WINDOW_MIN, OVERDUE_AFTER_MIN } from "../config.js";
import { INWINDOW, PASTWINDOW, OVERDUE, MUTED } from "../theme.js";

export function elapsedMinutes(iso) {
  if (!iso) return null;
  const t = new Date(iso).getTime();
  if (isNaN(t)) return null;
  return (Date.now() - t) / 60000;
}

export function windowState(iso) {
  const m = elapsedMinutes(iso);
  if (m === null) return "unknown";
  if (m <= GOLDEN_WINDOW_MIN) return "inwindow";
  if (m <= OVERDUE_AFTER_MIN) return "pastwindow";
  return "overdue";
}

export const STATE_COLOR = { inwindow: INWINDOW, pastwindow: PASTWINDOW, overdue: OVERDUE, unknown: MUTED };
export const STATE_LABEL = {
  inwindow: "In the golden window",
  pastwindow: "Window passed",
  overdue: "Long overdue",
  unknown: "Timing unknown",
};
const STATE_RANK = { inwindow: 0, pastwindow: 1, overdue: 2, unknown: 3 };

export function minutesLeftInWindow(iso) {
  const m = elapsedMinutes(iso);
  return m === null ? null : Math.max(0, Math.round(GOLDEN_WINDOW_MIN - m));
}

export function relTime(iso) {
  if (!iso) return "unknown";
  const diff = Date.now() - new Date(iso).getTime();
  if (isNaN(diff)) return "";
  const m = Math.round(diff / 60000);
  if (m < 1) return "just now";
  if (m < 60) return m + "m ago";
  const h = Math.round(m / 60);
  if (h < 24) return h + "h ago";
  return Math.round(h / 24) + "d ago";
}

export function minsLeftLabel(iso) {
  const m = elapsedMinutes(iso);
  if (m === null) return null;
  const left = Math.round(GOLDEN_WINDOW_MIN - m);
  if (left > 0) return left + "m left to hit the golden window";
  return formatDuration(Math.abs(left)) + " past the golden window";
}

function formatDuration(mins) {
  if (mins < 60) return mins + "m";
  const h = Math.round(mins / 60);
  if (h < 24) return h + "h";
  return Math.round(h / 24) + "d";
}

export function formatNumber(n) {
  if (!n) return "Unknown number";
  let digits = n.replace(/[^\d]/g, "");
  if (digits.length === 11 && digits[0] === "1") digits = digits.slice(1);
  if (digits.length === 10) return "(" + digits.slice(0, 3) + ") " + digits.slice(3, 6) + "-" + digits.slice(6);
  return n;
}

export function hourLabel(h) {
  const period = h < 12 ? "a" : "p";
  const h12 = h % 12 || 12;
  return h12 + period;
}

// Short average call length suggests the caller never reached an agent.
export function likelyConnectionFailure(c) {
  return c.avgSec !== null && c.avgSec !== undefined && c.avgSec < 8;
}

// Turns an hour-of-day histogram into 1-3 plain "focus these hours" ranges,
// so the peak-hours data becomes a directive, not just a chart.
export function recommendedWindows(histogram) {
  const max = Math.max(...histogram);
  if (max <= 0) return { ranges: [], peakLabel: null };
  const threshold = max * 0.5;
  const ranges = [];
  let start = null;
  for (let h = 0; h < 24; h++) {
    const above = histogram[h] >= threshold;
    if (above && start === null) start = h;
    if (!above && start !== null) {
      ranges.push([start, h]);
      start = null;
    }
  }
  if (start !== null) ranges.push([start, 24]);
  const peakHour = histogram.indexOf(max);
  return {
    ranges: ranges.map((r) => hourLabel(r[0]) + "\u2013" + hourLabel(r[1] % 24)),
    peakLabel: hourLabel(peakHour) + "\u2013" + hourLabel((peakHour + 1) % 24),
  };
}

// Sort by golden-window status first: protect the callers who are still
// recoverable (inwindow) before spending effort on ones already lost
// (overdue). Within each group, whoever is closest to crossing into the
// next, worse bucket comes first.
export function buildQueue(callers, resolved) {
  return callers
    .filter((c) => !resolved[c.number])
    .slice()
    .sort((a, b) => {
      const ra = STATE_RANK[windowState(a.last)];
      const rb = STATE_RANK[windowState(b.last)];
      if (ra !== rb) return ra - rb;
      const ea = elapsedMinutes(a.last);
      const eb = elapsedMinutes(b.last);
      if (ea === null && eb === null) return 0;
      if (ea === null) return 1;
      if (eb === null) return -1;
      return eb - ea;
    });
}

export function buildDigestText(queue, hourHistogram, accountName) {
  const lines = [];
  const rec = recommendedWindows(hourHistogram);
  const inWindow = queue.filter((c) => windowState(c.last) === "inwindow");
  const rest = queue.filter((c) => windowState(c.last) !== "inwindow");

  lines.push(accountName + " \u2014 Callback brief");
  lines.push(new Date().toLocaleString());
  lines.push("");

  lines.push("1) CALL THESE NOW \u2014 still inside the golden window");
  if (inWindow.length === 0) {
    lines.push("Nobody's inside the golden window right now.");
  } else {
    inWindow.forEach((c, i) => {
      const leftMin = minutesLeftInWindow(c.last);
      lines.push(
        i + 1 + ". " + (c.name || "Unknown name") + " \u2014 " + formatNumber(c.number)
          + (leftMin !== null ? " (" + leftMin + "m left)" : "")
          + (likelyConnectionFailure(c) ? " \u2014 may not have heard an agent, lead with \"following up\"" : "")
      );
    });
  }
  lines.push("");

  lines.push("2) BEST TIMES TO CALL BACK AT THIS STORE");
  if (rec.ranges.length > 0) {
    lines.push("Focus phone coverage: " + rec.ranges.join(" and ") + ", especially around " + rec.peakLabel + ".");
  } else {
    lines.push("Not enough data yet to recommend specific hours.");
  }
  lines.push("(Based on when second calls actually happen at this store, last 7 days.)");
  lines.push("");

  lines.push("3) WHY THIS MATTERS");
  lines.push("Call back within the hour: about 1 in 30 callers ring again.");
  lines.push("Wait past the hour: about 1 in 7 do \u2014 four times worse.");
  lines.push("Without a fast callback, frustration climbs from 15% on the first call to 34% by the fifth.");
  lines.push("");

  if (rest.length > 0) {
    lines.push("Everyone else still waiting (window already passed):");
    rest.forEach((c, i) => {
      const state = windowState(c.last);
      const tag = state === "pastwindow" ? "window's passed" : state === "overdue" ? "long overdue" : "timing unknown";
      lines.push(
        i + 1 + ". " + (c.name || "Unknown name") + " \u2014 " + formatNumber(c.number)
          + " (" + tag + ", called " + c.calls + "x, last try " + relTime(c.last) + ")"
      );
    });
  }
  return lines.join("\n");
}
