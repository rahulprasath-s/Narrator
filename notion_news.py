import os
import re
from calendar import monthrange
from collections import defaultdict
from datetime import date
from pathlib import Path

import httpx
from dotenv import load_dotenv

load_dotenv(Path(__file__).parent / ".env")

def plain_text(parts: list[dict]) -> str:
    return "".join(part.get("plain_text", "") for part in parts)

def _news_pages(date_filters, *, fields=()):
    token = os.getenv("NOTION_API_KEY")
    source_id = os.getenv("NOTION_NEWS_DATA_SOURCE_ID")

    if not token or not source_id:
        raise RuntimeError("The Notion settings are missing from .env.")

    payload = {
        "page_size":100,
        "filter": {
            "and": [
                *({"property": "Date", "date": condition} for condition in date_filters),
                {"property": "Type", "select": {"equals": "NEWS"}},
            ],
        },
    }

    with httpx.Client(
        headers={
            "Authorization": f"Bearer {token}",
            "Notion-Version": "2026-03-11",
        },
        timeout=30,
    ) as client:
        while True:
            response = client.post(
                f"https://api.notion.com/v1/data_sources/{source_id}/query",
                json=payload,
                params={"filter_properties": fields} if fields else None,
            )

            response.raise_for_status()
            data = response.json()

            yield from data["results"]

            if not data.get("has_more"):
                break

            payload["start_cursor"] = data["next_cursor"]


def _rank(properties):
    match = re.search(r"\d+", plain_text(properties["Rank"]["rich_text"]))
    return int(match.group()) if match else 999


def _reading_status(properties):
    return (properties.get("Status", {}).get("status") or {}).get("name", "")


def get_news_for_date(day: str) -> list[dict]:
    selected_date = date.fromisoformat(day).isoformat()
    stories = []
    for page in _news_pages(({"equals": selected_date},)):
        properties = page["properties"]
        source = properties["Source"].get("select") or {}
        summary_status = properties.get("Summary Status", {}).get("select") or {}
        summarized_at = properties.get("Summarized At", {}).get("date") or {}
        stories.append({
            "id": page["id"],
            "date": selected_date,
            "rank": _rank(properties),
            "title": plain_text(properties["Title"]["title"]),
            "description": plain_text(properties["Description"]["rich_text"]),
            "url": properties["Link"].get("url"),
            "source": source.get("name", ""),
            "summary": plain_text(properties.get("Summary", {}).get("rich_text", [])),
            "summary_status": summary_status.get("name", "Pending"),
            "summarized_at": summarized_at.get("start"),
            "status": _reading_status(properties),
        })
    return sorted(stories, key=lambda story: story["rank"])[:10]


def get_news_progress(first_day: date) -> dict[str, int]:
    last_day = first_day.replace(day=monthrange(first_day.year, first_day.month)[1])
    lower, upper = first_day.isoformat(), last_day.isoformat()
    ranked_statuses = defaultdict(list)

    for page in _news_pages(
        ({"on_or_after": lower}, {"on_or_before": upper}),
        fields=("Date", "Rank", "Status"),
    ):
        properties = page["properties"]
        day = (properties.get("Date", {}).get("date") or {}).get("start", "")[:10]
        if lower <= day <= upper:
            ranked_statuses[day].append((_rank(properties), _reading_status(properties)))

    return {
        day: sum(
            status.strip().upper() not in ("", "NOT YET")
            for _, status in sorted(entries, key=lambda entry: entry[0])[:10]
        )
        for day, entries in ranked_statuses.items()
    }


def update_reading_status(page_id: str, status: str) -> str:
    token = os.getenv("NOTION_API_KEY")
    if not token:
        raise RuntimeError("The Notion API key is missing from .env.")

    response = httpx.patch(
        f"https://api.notion.com/v1/pages/{page_id}",
        headers={
            "Authorization": f"Bearer {token}",
            "Notion-Version": "2026-03-11",
        },
        json={"properties": {"Status": {"status": {"name": status}}}},
        timeout=15,
    )
    response.raise_for_status()

    return response.json()["properties"]["Status"]["status"]["name"]
