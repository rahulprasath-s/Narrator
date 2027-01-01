import { deployment } from "./deployment.js";
import { readFileSync } from "node:fs";
import { parseEnv } from "node:util";
import {
  getNewsForDate,
  saveReadingStatus,
} from "../narrator-notion-bridge/src/notion-news.ts";

// Development only. Check ownership on the remote Worker before using local Notion credentials.
export function previewBrief({
  verify = verifyOwner,
  query = queryLocal,
} = {}) {
  return async (req, res, next) => {
    const match = /^\/api\/news\/(\d{4}-\d{2}-\d{2})$/.exec(req.url);
    if (!match) return next();
    const date = match[1];
    function send(code, body) {
      res.writeHead(code, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      });
      res.end(JSON.stringify(body));
    }
    if (req.method !== "GET" && req.method !== "PATCH")
      return send(405, { detail: "GET or PATCH only" });
    const authorization = req.headers.authorization;
    if (!/^Bearer \S+$/i.test(authorization || ""))
      return send(401, { detail: "Sign-in required" });
    try {
      const code = await verify(authorization);
      if (code !== 200)
        return send(code, { detail: "Could not confirm access" });
    } catch {
      return send(503, { detail: "Access check unavailable" });
    }
    try {
      if (req.method === "PATCH") {
        let raw = "";
        for await (const chunk of req) {
          raw += chunk;
          if (raw.length > 1024)
            return send(413, { detail: "Request too large" });
        }
        let change;
        try {
          change = JSON.parse(raw);
        } catch {
          return send(400, { detail: "Invalid request" });
        }
        const result = await saveReadingStatus(date, change, localSettings());
        return send(result.status, await result.json());
      }
      const stories = await query(date);
      send(200, { date, count: stories.length, stories });
    } catch {
      send(502, { detail: "Could not load the brief from Notion" });
    }
  };
}

export async function verifyOwner(authorization) {
  const response = await fetch(
    new URL("/api/session", deployment().workerOrigin),
    {
      headers: { authorization },
      redirect: "error",
      signal: AbortSignal.timeout(6000),
    },
  );
  if (response.status === 401 || response.status === 403)
    return response.status;
  return response.status === 200 && (await response.json()).ok === true
    ? 200
    : 503;
}

function queryLocal(date) {
  return getNewsForDate(date, localSettings());
}
function localSettings() {
  const { NOTION_API_KEY, NOTION_NEWS_DATA_SOURCE_ID } = parseEnv(
    readFileSync(new URL("../.env", import.meta.url), "utf8"),
  );
  if (!NOTION_API_KEY || !NOTION_NEWS_DATA_SOURCE_ID)
    throw Error("Missing local settings");
  return { NOTION_API_KEY, NOTION_NEWS_DATA_SOURCE_ID };
}
