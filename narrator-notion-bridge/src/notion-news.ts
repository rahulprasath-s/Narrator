type TextPart = { plain_text: string };

type NotionPage = {
	id: string;
	properties: Record<
		string,
		| {
				title?: Array<TextPart>;
				rich_text?: Array<TextPart>;
				select?: { name: string } | null;
				status?: { name: string } | null;
				date?: { start: string } | null;
				url?: string | null;
		  }
		| undefined
	>;
};

type QueryResponse = {
	results: Array<NotionPage>;
	has_more: boolean;
	next_cursor: string | null;
};

function plainText(parts: Array<TextPart> = []): string {
	return parts.map((part) => part.plain_text).join("");
}

export async function getNewsForDate(
	day: string,
	env: { NOTION_API_KEY: string; NOTION_NEWS_DATA_SOURCE_ID: string },
) {
	const url = `https://api.notion.com/v1/data_sources/${encodeURIComponent(env.NOTION_NEWS_DATA_SOURCE_ID)}/query`;
	const pages: Array<NotionPage> = [];
	let cursor: string | null = null;
	const signal = AbortSignal.timeout(15_000);

	do {
		const response = await fetch(url, {
			method: "POST",
			redirect: "manual",
			headers: {
				Authorization: `Bearer ${env.NOTION_API_KEY}`,
				"Notion-Version": "2026-03-11",
				"Content-Type": "application/json",
			},
			body: JSON.stringify({
				page_size: 100,
				start_cursor: cursor ?? undefined,
				filter: {
					and: [
						{ property: "Date", date: { equals: day } },
						{ property: "Type", select: { equals: "NEWS" } },
					],
				},
			}),
			signal,
		});
		if (!response.ok) {
			throw new Error(`Notion query returned HTTP ${response.status}`);
		}

		const data: QueryResponse = await response.json();
		pages.push(...data.results);
		if (data.has_more && (!data.next_cursor || data.next_cursor === cursor)) {
			throw new Error("Notion query did not advance to the next page");
		}
		cursor = data.has_more ? data.next_cursor : null;
	} while (cursor);

	return pages
		.map(({ id, properties }) => {
			const rank = plainText(properties.Rank?.rich_text).match(/\d+/);
			return {
				id,
				date: day,
				rank: rank ? Number(rank[0]) : 999,
				title: plainText(properties.Title?.title),
				description: plainText(properties.Description?.rich_text),
				url: properties.Link?.url ?? null,
				source: properties.Source?.select?.name ?? "",
				summary: plainText(properties.Summary?.rich_text),
				summary_status: properties["Summary Status"]?.select?.name ?? "Pending",
				summarized_at: properties["Summarized At"]?.date?.start ?? null,
				status: properties.Status?.status?.name ?? "",
			};
		})
		.sort((a, b) => a.rank - b.rank)
		.slice(0, 10);
}

type Connection = Parameters<typeof getNewsForDate>[1];

const reply = (status: number, body: object) =>
	Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

export async function saveReadingStatus(day: string, change: unknown, env: Connection) {
	const { id, status } = (change ?? {}) as { id?: string; status?: string };
	if (
		typeof id !== "string" ||
		typeof status !== "string" ||
		!["READ", "NOT YET", "NOT INTERESTED", "In Progress"].includes(status)
	) {
		return reply(400, { detail: "Invalid story or status." });
	}
	try {
		// Only allow updates to stories listed in this owner's brief.
		const stories = await getNewsForDate(day, env);
		if (!stories.some((story) => story.id === id)) {
			return reply(404, { detail: "Story no longer in this brief. Refresh and retry." });
		}
		const response = await fetch("https://api.notion.com/v1/pages/" + encodeURIComponent(id), {
			method: "PATCH",
			redirect: "manual",
			signal: AbortSignal.timeout(10_000),
			headers: {
				Authorization: "Bearer " + env.NOTION_API_KEY,
				"Notion-Version": "2026-03-11",
				"Content-Type": "application/json",
			},
			body: JSON.stringify({ properties: { Status: { status: { name: status } } } }),
		});
		if (response.status === 403) {
			return reply(403, { detail: "Enable Update content for your Notion integration." });
		}
		if (response.ok) {
			const page: NotionPage = await response.json();
			if (page.id === id && page.properties.Status?.status?.name === status) {
				return reply(200, { id, status });
			}
		}
	} catch {
		// Never forward upstream response bodies or credentials.
	}
	return reply(502, { detail: "Could not confirm the change. Refresh to check the status." });
}
