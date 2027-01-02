import { previewEmail } from "./preview-email.js";
import { previewBrief } from "./preview-brief.js";
import { readFileSync } from "node:fs";
import { defineConfig } from "vite";

import { deployment } from "./deployment.js";

const raw = readFileSync(
  new URL("./firebase-config.txt", import.meta.url),
  "utf8",
);
const fields = Object.fromEntries(
  [...raw.matchAll(/["']?(\w+)["']?\s*:\s*["']([^"']+)["']/g)].map(
    ([, k, v]) => [k, v],
  ),
);
const { apiKey, authDomain, projectId, appId } = fields;
if (
  !apiKey ||
  !appId ||
  projectId !== deployment().firebaseProject ||
  authDomain !== projectId + ".firebaseapp.com"
)
  throw Error("Check Narrator's Firebase web configuration.");
export default defineConfig({
  define: {
    __FIREBASE_WEB__: JSON.stringify({ apiKey, authDomain, projectId, appId }),
  },
  plugins: [
    {
      name: "local-brief",
      apply: "serve",
      configureServer(server) {
        server.middlewares.use(previewBrief());
        server.middlewares.use(previewEmail());
      },
    },
  ],
  server: {
    host: "localhost",
    port: 5173,
    strictPort: true,
    proxy: {
      "^/api/(session|publications|publications/summary)$": {
        target: deployment().workerOrigin,
        changeOrigin: true,
        proxyTimeout: 15000,
      },
    },
  },
});
