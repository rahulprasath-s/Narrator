import { expect, it, vi } from "vite-plus/test";
import { getNewsForDate, saveReadingStatus } from "../src/notion-news.ts";

function page(rank: number) {
	return {
		id: `story-${rank}`,
		properties: {
			Rank: { rich_text: [{ plain_text: `#${rank}` }] },
			Title: { title: [{ plain_text: `Headline ${rank}` }] },
		},
	};
}

it("queries the requested NEWS date and ranks stories across all Notion pages", async () => {
	const day = "2026-12-28";
	const sourceId = "test-source";
	const notion = vi
		.spyOn(globalThis, "fetch")
		.mockResolvedValueOnce(
			Response.json({
				results: Array.from({ length: 10 }, (_, index) => page(index + 2)),
				has_more: true,
				next_cursor: "page-two",
			}),
		)
		.mockResolvedValueOnce(
			Response.json({ results: [page(1)], has_more: false, next_cursor: null }),
		);

	try {
		const stories = await getNewsForDate(day, {
			NOTION_API_KEY: "test-token",
			NOTION_NEWS_DATA_SOURCE_ID: sourceId,
		});
		expect(stories.map(({ rank }) => rank)).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
		expect(stories[0]?.title).toBe("Headline 1");
		expect(notion).toHaveBeenCalledTimes(2);
		const [url, first] = notion.mock.calls[0];
		expect(new Request(url, first).redirect).toBe("manual");
		expect(url).toBe(`https://api.notion.com/v1/data_sources/${sourceId}/query`);
		expect(first?.method).toBe("POST");
		expect(JSON.parse(String(first?.body)).filter.and).toEqual([
			{ property: "Date", date: { equals: day } },
			{ property: "Type", select: { equals: "NEWS" } },
		]);
		expect(JSON.parse(String(notion.mock.calls[1]?.[1]?.body)).start_cursor).toBe("page-two");
	} finally {
		notion.mockRestore();
	}
});

it("constructs the Notion status update in workerd without following redirects", async () => {
	const notion = vi
		.spyOn(globalThis, "fetch")
		.mockResolvedValueOnce(Response.json({ results: [page(1)], has_more: false }))
		.mockResolvedValueOnce(
			Response.json({ id: "story-1", properties: { Status: { status: { name: "READ" } } } }),
		);
	try {
		const result = await saveReadingStatus(
			"2027-01-01",
			{ id: "story-1", status: "READ" },
			{ NOTION_API_KEY: "fake", NOTION_NEWS_DATA_SOURCE_ID: "test" },
		);
		expect(result.status).toBe(200);
		const [url, init] = notion.mock.calls[1];
		const request = new Request(url, init);
		expect(request.method).toBe("PATCH");
		expect(request.redirect).toBe("manual");
	} finally {
		notion.mockRestore();
	}
});
