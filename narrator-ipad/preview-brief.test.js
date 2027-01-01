import test from "node:test";
import assert from "node:assert/strict";
import { Readable } from "node:stream";
import { previewBrief } from "./preview-brief.js";
import { saveReadingStatus } from "../narrator-notion-bridge/src/notion-news.ts";

test("signed-out and non-owner requests cannot edit stories", async () => {
  for (const [authorization, expected] of [
    ["", 401],
    ["Bearer invalid", 403],
  ]) {
    const req = Object.assign(Readable.from([]), {
      url: "/api/news/2027-01-01",
      headers: { authorization },
      method: "PATCH",
    });
    let code;
    await previewBrief({ verify: async () => 403 })(req, {
      writeHead(n) {
        code = n;
      },
      end() {},
    });
    assert.equal(code, expected);
  }
});
test("only allow the four status choices for stories from this brief", async (t) => {
  const env = { NOTION_API_KEY: "fake", NOTION_NEWS_DATA_SOURCE_ID: "fake" };
  const id = "story";
  let updates = 0,
    denied = false;
  t.mock.method(globalThis, "fetch", async (url, init) => {
    if (init.method === "POST")
      return Response.json({
        results: [{ id, properties: {} }],
        has_more: false,
      });
    updates++;
    assert.equal(url, "https://api.notion.com/v1/pages/story");
    assert.equal(init.method, "PATCH");
    const properties = JSON.parse(init.body).properties;
    assert.deepEqual(Object.keys(properties), ["Status"]);
    return denied
      ? new Response(null, { status: 403 })
      : Response.json({ id, properties });
  });
  const change = (status, key = id) =>
    saveReadingStatus("2027-01-01", { id: key, status }, env);
  assert.equal((await change("invalid")).status, 400);
  assert.equal((await change("READ", "other")).status, 404);
  assert.equal(updates, 0);
  for (const status of ["READ", "NOT INTERESTED", "In Progress", "NOT YET"]) {
    assert.deepEqual(await (await change(status)).json(), { id, status });
  }
  assert.equal(updates, 4);
  denied = true;
  assert.equal((await change("READ")).status, 403);
});
