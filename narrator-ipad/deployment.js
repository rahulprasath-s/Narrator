import { readFileSync } from "node:fs";

// Only used by Vite and the local preview server.
export function deployment() {
  const file = new URL(
    "../narrator-notion-bridge/deployment.local.json",
    import.meta.url,
  );
  const settings = JSON.parse(readFileSync(file, "utf8"));
  const origin = new URL(settings.workerOrigin);
  if (origin.protocol !== "https:" || origin.origin !== settings.workerOrigin)
    throw Error("Set workerOrigin to your HTTPS origin without a trailing slash.");
  return settings;
}
