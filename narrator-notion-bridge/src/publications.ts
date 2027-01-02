import { parseDocument } from "htmlparser2";
import { findOne, findAll, textContent, removeElement } from "domutils";
import { summarize } from "./mail.ts";

const sources = [
	{
		sender: "TLDR AI",
		archive: "https://tldr.tech/ai/archives",
		path: /^\/ai\/\d{4}-\d{2}-\d{2}$/,
	},
	{
		sender: "The Rundown AI",
		archive: "https://www.therundown.ai/articles",
		feed: "https://www.therundown.ai/feed",
		path: /^\/articles\/[\w-]+\/?$/,
	},
	{
		sender: "Superhuman AI",
		archive: "https://www.superhuman.ai/archive",
		path: /^\/p\/[\w-]+\/?$/,
	},
	{
		sender: "The Neuron",
		archive: "https://www.theneurondaily.com/archive",
		feed: "https://rss.beehiiv.com/feeds/N4eCstxvgX.xml",
		path: /^\/p\/[\w-]+\/?$/,
	},
];
async function download(url: string) {
	const response = await fetch(url, { redirect: "manual", signal: AbortSignal.timeout(12_000) });
	if (!response.ok || !response.body) {
		throw Error("Source unavailable");
	}
	const stream = response.body;
	const reader = stream.getReader();
	const decoder = new TextDecoder();
	let size = 0,
		raw = "";
	for (;;) {
		const chunk = await reader.read();
		if (chunk.done) {
			return raw + decoder.decode();
		}
		if (!ArrayBuffer.isView(chunk.value)) {
			throw Error("Unexpected data");
		}
		size += chunk.value.byteLength;
		if (size > 3_000_000) {
			await reader.cancel();
			throw Error("Edition too large");
		}
		raw += decoder.decode(chunk.value, { stream: true });
	}
}

function clean(raw: string, selector: string) {
	const doc = parseDocument(raw);
	for (const junk of findAll(
		(e) => ["style", "script", "noscript"].includes(e.name),
		doc.children,
	)) {
		removeElement(junk);
	}
	const blocks = findAll(
		(e) =>
			e.name === selector || (selector === "#content-blocks" && e.attribs.id === "content-blocks"),
		doc.children,
	);
	return (selector ? blocks.map((e) => textContent(e)).join("\n") : textContent(doc))
		.replaceAll(/\s+/g, " ")
		.trim();
}

export function editions(fetchText = download) {
	return Promise.all(
		sources.map(async ({ sender, archive, feed, path }) => {
			try {
				const raw = await fetchText(feed ?? archive);
				const origin = new URL(archive).origin;
				let subject = "",
					body = "",
					preview = "",
					url = "";
				if (feed) {
					const item = findOne(
						(e) => e.name === "item",
						parseDocument(raw.split("</item>")[0] + "</item>", { xmlMode: true }).children,
					);
					if (!item) {
						throw Error("Missing issue");
					}
					const field = (tag: string) => {
						const node = findOne((e) => e.name === tag, item.children);
						return node ? textContent(node).trim() : "";
					};
					url = field("link");
					if (!url.startsWith(origin + "/") || !path.test(url.slice(origin.length))) {
						throw Error("Unexpected issue URL");
					}
					subject = field("title");
					preview = field("description");
					if (sender === "The Neuron") {
						body = clean(field("content:encoded"), "");
					}
				} else {
					const link = findOne(
						(e) => e.name === "a" && path.test(e.attribs.href ?? ""),
						parseDocument(raw).children,
					);
					if (!link) {
						throw Error("Missing link");
					}
					url = origin + link.attribs.href;
					const html = await fetchText(url);
					const tldr = sender === "TLDR AI";
					subject = clean(html, tldr ? "h2" : "h1");
					body = clean(html, tldr ? "article" : "#content-blocks");
				}
				if (!subject || (sender !== "The Rundown AI" && body.length < 150)) {
					throw Error("Incomplete issue");
				}
				return {
					sender,
					subject: subject.slice(0, 300),
					url,
					body: body.slice(0, 32_000),
					preview: preview.slice(0, 400),
				};
			} catch {
				return {
					sender,
					subject: "Latest issue unavailable",
					url: archive,
					body: "",
					preview: "Open the archive and paste the issue text below.",
				};
			}
		}),
	);
}

export async function publicationResponse(request: Request, env: Env) {
	const headers = { "Cache-Control": "no-store" };
	const path = new URL(request.url).pathname;
	if (path === "/api/publications" && request.method === "GET") {
		return Response.json({ newsletters: await editions() }, { headers });
	}
	if (path === "/api/publications/summary" && request.method === "POST") {
		const data = await request
			.json<{ sender?: unknown; subject?: unknown; body?: unknown }>()
			.catch(() => null);
		if (
			data &&
			typeof data.sender === "string" &&
			sources.some((s) => s.sender === data.sender) &&
			typeof data.subject === "string" &&
			data.subject.length <= 300 &&
			typeof data.body === "string" &&
			data.body.trim() &&
			data.body.length <= 32_000
		) {
			return summarize(
				{ sender: data.sender, subject: data.subject, body: data.body },
				env.NVIDIA_API_KEY,
			);
		}
		return Response.json(
			{ detail: "Choose an issue and provide its text." },
			{ status: 400, headers },
		);
	}
	return Response.json({ detail: "Method not allowed" }, { status: 405, headers });
}
