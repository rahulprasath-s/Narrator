import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { verifyOwner } from "./preview-brief.js";

const cwd = fileURLToPath(new URL("../", import.meta.url));
function python(script, input = "") {
  return new Promise((resolve, reject) => {
    const child = execFile(
      cwd + ".venv/bin/python",
      ["-c", script],
      { cwd, timeout: 95000, maxBuffer: 8 * 1024 * 1024 },
      (error, stdout) => {
        if (error) return reject(new Error("Service unavailable"));
        try {
          resolve(JSON.parse(stdout));
        } catch {
          reject(new Error("Invalid response"));
        }
      },
    );
    child.stdin.on("error", reject);
    child.stdin.end(input);
  });
}

export function previewEmail({ verify = verifyOwner, run = python } = {}) {
  const batch = new Map();
  return async (req, res, next) => {
    const match =
      /^\/api\/email\/newsletters(?:\/([a-f0-9-]{36})\/summary)?$/.exec(
        req.url,
      );
    if (!match) return next();
    function reply(code, data) {
      res.writeHead(code, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      });
      res.end(JSON.stringify(data));
    }
    if (req.method !== "POST") return reply(405, { detail: "POST only" });
    const token = req.headers.authorization;
    if (!/^Bearer \S+$/i.test(token || ""))
      return reply(401, { detail: "Sign in first." });
    try {
      const code = await verify(token);
      if (code !== 200)
        return reply(code, { detail: "Could not confirm access." });
    } catch {
      return reply(503, { detail: "Access check unavailable." });
    }
    try {
      if (!match[1]) {
        const items = await run(
          "import email_news,json; print(json.dumps(email_news.fetch_newsletters(10)))",
        );
        batch.clear();
        const newsletters = items.map((item) => {
          const id = randomUUID();
          batch.set(id, item);
          setTimeout(() => batch.delete(id), 15 * 60 * 1000).unref();
          return { id, sender: item.sender, subject: item.subject };
        });
        return reply(200, { newsletters });
      }
      const item = batch.get(match[1]);
      if (!item)
        return reply(404, {
          detail: "Check Gmail again to refresh this newsletter.",
        });
      const input = JSON.stringify([item]);
      if (input.length > 40000)
        return reply(413, {
          detail: "This newsletter is too long to summarize.",
        });
      const script = await run(
        "import email_news,json,sys; print(json.dumps(email_news.summarize_newsletters(json.load(sys.stdin))))",
        input,
      );
      return reply(200, { script });
    } catch {
      return reply(502, {
        detail: match[1]
          ? "NVIDIA could not generate a brief. Try again."
          : "Could not read Gmail. Check your Gmail app password and try again.",
      });
    }
  };
}
