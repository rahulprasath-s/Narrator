"""Fetch one public edition per publisher. No mailbox, cookies or user-supplied URLs."""
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import urlsplit
import re

import httpx
from lxml import etree, html

SOURCES = {
    "TLDR AI": "https://tldr.tech/ai/archives",
    "The Rundown AI": "https://www.therundown.ai/feed",
    "Superhuman AI": "https://www.superhuman.ai/archive",
    "The Neuron": "https://rss.beehiiv.com/feeds/N4eCstxvgX.xml",
}


def download(url):
    with httpx.stream("GET", url, timeout=12, follow_redirects=False) as response:
        response.raise_for_status()
        data = bytearray()
        for chunk in response.iter_bytes():
            data.extend(chunk)
            if len(data) > 3_000_000:
                raise ValueError("Edition too large")
    return data.decode("utf-8", "replace")


def clean(nodes):
    parts = []
    for node in nodes:
        for junk in node.xpath(".//script|.//style|.//noscript"):
            junk.drop_tree()
        parts.append(" ".join(" ".join(node.itertext()).split()))
    return "\n".join(parts).strip()


def latest(sender, fetch=download):
    source = SOURCES[sender]
    rundown = sender == "The Rundown AI"
    archive = {"The Neuron": "https://www.theneurondaily.com/archive",
               "The Rundown AI": "https://www.therundown.ai/articles"}.get(sender, source)
    try:
        raw = fetch(source)
        if source.endswith("/archive") or source.endswith("/archives"):
            tldr = sender == "TLDR AI"
            pattern = r"/ai/\d{4}-\d{2}-\d{2}" if tldr else r"/p/[a-zA-Z0-9_-]+"
            path = next(x for x in html.fromstring(raw).xpath("//a/@href") if re.fullmatch(pattern, x))
            url = "https://" + urlsplit(source).netloc + path
            doc = html.fromstring(fetch(url))
            subject = clean(doc.xpath("(//h2)[1]" if tldr else "(//h1)[1]"))
            body = clean(doc.xpath("//article" if tldr else "//*[@id='content-blocks']"))
            preview = ""
        else:
            root = etree.fromstring(raw.encode(), etree.XMLParser(resolve_entities=False, no_network=True))
            item = root.find("./channel/item")
            url = item.findtext("link", "").strip()
            if not re.fullmatch(re.escape(archive.rsplit("/", 1)[0]) +
                                (r"/articles/" if rundown else r"/p/") + r"[\w-]+/?", url):
                raise ValueError("Invalid issue URL")
            subject = item.findtext("title", "").strip()
            preview = item.findtext("description", "").strip()
            encoded = item.findtext("{http://purl.org/rss/1.0/modules/content/}encoded")
            body = clean([html.fromstring(encoded)]) if encoded and not rundown else ""
        if not subject or (not rundown and len(body) < 150):
            raise ValueError("Incomplete issue")
        return dict(sender=sender, subject=subject[:300], url=url, body=body[:32000], preview=preview[:400])
    except (httpx.HTTPError, etree.LxmlError, ValueError, StopIteration, AttributeError):
        return dict(sender=sender, subject="Latest issue unavailable", url=archive, body="",
                    preview="Open the archive and paste the issue text below.")


def editions():
    with ThreadPoolExecutor(max_workers=4) as pool:
        return list(pool.map(latest, SOURCES))
