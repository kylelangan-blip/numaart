import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { handleMissedCallsRequest } from "./server/missedCalls.js";

// Mount the live-refresh API inside the dev server so `npm run dev` is all you need.
const missedCallsApi = {
  name: "missed-calls-api",
  configureServer(server) {
    server.middlewares.use("/api/missed-calls", handleMissedCallsRequest);
  },
};

export default defineConfig({ plugins: [react(), missedCallsApi] });
