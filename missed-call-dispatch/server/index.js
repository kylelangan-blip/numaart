// Production server: serves the built app from dist/ and the live-refresh API.
import http from "node:http";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { handleMissedCallsRequest } from "./missedCalls.js";

const DIST = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../dist");
const PORT = Number(process.env.PORT) || 3000;
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".json": "application/json" };

http
  .createServer(async (req, res) => {
    const url = new URL(req.url, "http://localhost");
    if (url.pathname === "/api/missed-calls") return handleMissedCallsRequest(req, res);
    const rel = path.normalize(url.pathname === "/" ? "/index.html" : url.pathname);
    const file = path.join(DIST, rel);
    if (!file.startsWith(DIST)) {
      res.statusCode = 403;
      return res.end();
    }
    try {
      const data = await readFile(file);
      res.setHeader("Content-Type", TYPES[path.extname(file)] || "application/octet-stream");
      res.end(data);
    } catch {
      res.setHeader("Content-Type", "text/html");
      res.end(await readFile(path.join(DIST, "index.html")));
    }
  })
  .listen(PORT, () => console.log(`Missed-call dispatch on http://localhost:${PORT}`));
