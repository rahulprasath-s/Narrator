import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";

it("rejects requests without a Firebase ID token", async () => {
	const response = await exports.default.fetch("https://example.com/api/news/2026-12-28");
	expect(response.status).toBe(401);
	expect(await response.json()).toEqual({ detail: "Sign-in required" });
});

it("rejects malformed Firebase ID tokens", async () => {
	const response = await exports.default.fetch("https://example.com/api/session", {
		headers: { Authorization: "Bearer invalid" },
	});
	expect(response.status).toBe(401);
	expect(await response.json()).toEqual({ detail: "Invalid token" });
});
