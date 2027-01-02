import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import { editions } from "../src/publications.ts";

it("requires owner authentication before fetching or summarizing", async () => {
	for (const path of ["", "/summary"]) {
		const res = await exports.default.fetch("https://example.com/api/publications" + path, {
			method: path ? "POST" : "GET",
		});
		expect(res.status).toBe(401);
	}
});

it("keeps issue links on trusted hosts and isolates failures", async () => {
	const story = "Test story. ".repeat(24);
	const result = await editions(async (url) => {
		if (url.endsWith("archives")) {
			return '<a href="/ai/2027-01-01">First</a>';
		}
		if (url.endsWith("01-01")) {
			return "<h2>Title</h2><article>" + story + "</article>";
		}
		if (url.endsWith("/feed")) {
			return "<rss><channel><item><title>News</title><link>https://www.therundown.ai/articles/news</link><description>Preview</description></item></channel></rss>";
		}
		if (url.endsWith(".xml")) {
			return "<item><link>https://evil.example/p/post</link></item>";
		}
		throw Error("offline");
	});
	expect(result[0].body).toBe(story.trim());
	expect(result[1].preview).toBe("Preview");
	expect(result[1].body).toBe("");
	expect(result[2].subject).toBe("Latest issue unavailable");
	expect(result[3].url).toBe("https://www.theneurondaily.com/archive");
});
it("extracts a Superhuman issue and the HTML body of a Neuron RSS item", async () => {
	const story = "Test article. ".repeat(20);
	const result = await editions(async (url) => {
		if (url.endsWith(".xml")) {
			return (
				"<rss><channel><item><title>News</title><link>https://www.theneurondaily.com/p/news</link><content:encoded><![CDATA[<p>" +
				story +
				"</p>]]></content:encoded></item></channel></rss>"
			);
		}
		if (url.endsWith("/archive")) {
			return '<a href="/p/example">First</a>';
		}
		if (url.endsWith("/example")) {
			return (
				'<h1>Title</h1><div id="content-blocks"><script>ignore()</script><p>' + story + "</p></div>"
			);
		}
		throw Error("offline");
	});
	expect(result[2].body).toBe(story.trim());
	expect(result[3].body).toBe(story.trim());
});
