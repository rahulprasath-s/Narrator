import { expect, it, vi } from "vite-plus/test";
import { readInbox, summarize } from "../src/mail.ts";
import { exports } from "cloudflare:workers";

async function inbox(id?: string, sender = "raycfu@mail.beehiiv.com") {
	const commands: Array<string> = [];
	const enc = new TextEncoder();
	const raw =
		"From: " +
		sender +
		"\r\nSubject: Update\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<p>AI news today</p>";
	const transcript = enc.encode(
		"* OK ready\r\nA1 OK login\r\n* OK [UIDVALIDITY 999]\r\nA2 OK examine\r\n* SEARCH 42\r\nA3 OK search\r\n* 1 FETCH (BODY[] {" +
			enc.encode(raw).length +
			"}\r\n" +
			raw +
			" UID 42)\r\nA4 OK fetch\r\n",
	);
	const readable = new ReadableStream<Uint8Array>({
		start(controller) {
			for (let i = 0; i < transcript.length; i += 7) {
				controller.enqueue(transcript.slice(i, i + 7));
			}
			controller.close();
		},
	});
	const writable = new WritableStream<Uint8Array>({
		write(chunk) {
			commands.push(new TextDecoder().decode(chunk));
		},
	});
	const result = await readInbox(
		{ readable, writable },
		{ GMAIL_ADDRESS: "test", GMAIL_APP_PASSWORD: "fake" },
		id,
	);
	return { result, commands };
}
it("lists headers without returning message contents", async () => {
	const { result, commands } = await inbox();
	expect(commands[1]).toContain("EXAMINE INBOX");
	expect(commands[3]).toContain("BODY.PEEK[HEADER.FIELDS");
	expect(result).toEqual([{ id: "999-42", subject: "Update", sender: "raycfu@mail.beehiiv.com" }]);
});
it("reads selected HTML mail and rejects stale IDs and unrelated senders", async () => {
	expect((await inbox("999-42")).result[0].body).toContain("AI news today");
	expect((await inbox("888-42")).commands).toHaveLength(3);
	expect((await inbox("999-42", "other@example.com")).result).toEqual([]);
});
it("protects the inbox and summary routes", async () => {
	for (const suffix of ["", "/999-42/summary"]) {
		const response = await exports.default.fetch(
			"https://example.com/api/email/newsletters" + suffix,
			{ method: "POST" },
		);
		expect(response.status).toBe(401);
	}
});

it("constructs an NVIDIA request in workerd without following redirects", async () => {
	const nim = vi
		.spyOn(globalThis, "fetch")
		.mockResolvedValueOnce(
			Response.json({ choices: [{ message: { content: "Test summary" }, finish_reason: "stop" }] }),
		)
		.mockResolvedValueOnce(new Response(null, { status: 302 }));
	const letter = { sender: "sender@example.com", subject: "Update", body: "Synthetic newsletter" };
	try {
		const result = await summarize(letter, "fake");
		expect(await result.json()).toEqual({ script: "Test summary" });
		const [url, init] = nim.mock.calls[0];
		const request = new Request(url, init);
		expect(request.redirect).toBe("manual");
		expect(request.method).toBe("POST");
		expect((await summarize(letter, "fake")).status).toBe(502);
	} finally {
		nim.mockRestore();
	}
});
