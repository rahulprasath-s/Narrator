import argparse
import hashlib
import imaplib
import os
import ssl
from datetime import datetime, timedelta, timezone
from email import policy
from email.parser import BytesParser
from getpass import getpass
from pathlib import Path

from dotenv import load_dotenv
from trafilatura import html2txt

SOURCES = [
    ("superhumancode@news.codenewsletter.ai", None),
    ("newsletters-noreply@linkedin.com", None),
    ("algojan@prymallc.com", None),
    ("stayingahead@mail.beehiiv.com", None),
    ("raycfu@mail.beehiiv.com", None),
]

class GmailConfigurationError(RuntimeError):
    pass


def gmail_settings():
    load_dotenv(Path(__file__).with_name(".env"))
    return (
        os.getenv("GMAIL_ADDRESS", "").strip(),
        "".join(os.getenv("GMAIL_APP_PASSWORD", "").split()),
    )


def fetch_newsletters(limit, *, credentials=None):
    account, password = credentials if credentials is not None else gmail_settings()
    if not account or not password:
        raise GmailConfigurationError("Set GMAIL_ADDRESS and GMAIL_APP_PASSWORD in Narrator’s .env.")

    with imaplib.IMAP4_SSL(
        "imap.gmail.com", 993, ssl_context=ssl.create_default_context(), timeout=20,
    ) as mail:
        try:
            mail.login(account, password)
        except imaplib.IMAP4.abort:
            raise
        except imaplib.IMAP4.error as error:
            raise GmailConfigurationError("Gmail sign-in failed. Check the address and Google app password in .env.") from error
        return read_newsletters(mail, limit)


def imap_result(response, action):
    status, data = response
    if status != "OK":
        raise RuntimeError(f"Gmail could not {action}: {status}")
    return data


def fetch_message(mail, uid, section):
    data = imap_result(mail.uid("FETCH", uid, section), "fetch the message")

    for item in data:
        if isinstance(item, tuple) and isinstance(item[1], bytes):
            return BytesParser(policy=policy.default).parsebytes(item[1])

    # The message may have been moved or deleted since the search.
    return None


def read_newsletters(mail, limit):
    imap_result(mail.select("INBOX", readonly=True), "open the inbox")

    since = datetime.now(timezone.utc) - timedelta(days=14)
    months = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()
    search_date = f"{since.day}-{months[since.month - 1]}-{since.year}"

    candidates = set()
    for sender in {address.lower() for address, _ in SOURCES}:
        data = imap_result(
            mail.uid("SEARCH", None, "SINCE", search_date, "FROM", f'"{sender}"'),
            "search the inbox",
        )
        candidates.update((data[0] or b"").split())

    newsletters = []
    seen_ids = set()
    seen_bodies = set()

    for uid in sorted(candidates, key=int, reverse=True):
        headers = fetch_message(
            mail, uid, "(BODY.PEEK[HEADER.FIELDS (FROM SUBJECT MESSAGE-ID)])"
        )
        if headers is None:
            continue

        addresses = getattr(headers.get("From"), "addresses", ())
        if len(addresses) != 1:
            continue

        sender = addresses[0].addr_spec.lower()
        display_name = addresses[0].display_name.strip().casefold()
        subject = str(headers.get("Subject", "(no subject)"))

        # LinkedIn shares this address across newsletters.
        if (
            sender == "newsletters-noreply@linkedin.com"
            and display_name != "genai works via linkedin"
        ):
            continue

        if not any(
            sender == address.lower()
            and (hint is None or hint.casefold() in subject.casefold())
            for address, hint in SOURCES
        ):
            continue

        message_id = str(headers.get("Message-ID", "")).strip()
        if message_id and message_id in seen_ids:
            continue

        message = fetch_message(mail, uid, "(BODY.PEEK[])")
        if message is None:
            continue

        part = message.get_body(preferencelist=("plain", "html"))
        if part is None:
            continue

        body = part.get_content()
        if part.get_content_type() == "text/html":
            body = html2txt(body)

        normalized = " ".join(body.split())
        if not normalized:
            continue

        body_hash = hashlib.sha256(normalized.encode("utf-8")).hexdigest()
        if body_hash in seen_bodies:
            continue

        if message_id:
            seen_ids.add(message_id)
        seen_bodies.add(body_hash)
        newsletters.append({"sender": sender, "subject": subject, "body": body})

        if len(newsletters) == limit:
            break

    return newsletters


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, choices=range(1, 9), default=1)
    args = parser.parse_args()

    account, password = gmail_settings()
    if not account:
        account = input("Gmail address: ").strip()
    if not password:
        password = "".join(getpass("Gmail app password: ").split())

    try:
        newsletters = fetch_newsletters(args.limit, credentials=(account, password))
    except (imaplib.IMAP4.error, OSError, RuntimeError) as error:
        raise SystemExit(f"Gmail check failed: {error}") from None

    print(f"Fetched {len(newsletters)} unique newsletters.")
    for item in newsletters:
        print(f"- {item['subject']} ({item['sender']})")


if __name__ == "__main__":
    main()
