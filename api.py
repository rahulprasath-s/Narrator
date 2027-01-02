"""Local Python API for the React listening studio.

Jobs and uploaded content live in memory and disappear when the process stops.
Document rewrites and email briefs use NVIDIA NIM.
"""

from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from datetime import date, datetime, timezone
import hashlib
import imaplib
import json
from pathlib import Path
import re
from threading import RLock
from typing import Literal
import uuid

import httpx
from fastapi import FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.responses import FileResponse, JSONResponse, Response
from pydantic import BaseModel, Field

from publications import editions, SOURCES
from pdf_parser import extract_pdf_text
from notion_news import get_news_for_date, get_news_progress, update_reading_status
from email_news import GmailConfigurationError, fetch_newsletters, summarize_newsletters
from nim_client import NimConfigurationError, NimTimeoutError, nim_settings
from prompts import SCRIPT_INSTRUCTIONS
from translator import STUDIO_MODEL_ENV, generate_script
from kitten_speech import KittenAudioJobs, installed_voices


ROOT = Path(__file__).parent
MAX_FILE_BYTES = 20 * 1024 * 1024


def split_text(text: str, limit: int = 12000) -> list[str]:
    remaining = text.strip()
    sections = []
    while len(remaining) > limit:
        cut = remaining.rfind("\n\n", 0, limit)
        if cut < limit // 2:
            cut = remaining.rfind(" ", 0, limit)
        if cut < limit // 2:
            cut = limit
        sections.append(remaining[:cut].strip())
        remaining = remaining[cut:].lstrip()
    if remaining:
        sections.append(remaining)
    return sections


class JobManager:
    def __init__(self, extractor=extract_pdf_text, translator=generate_script):
        self.extractor = extractor
        self.translator = translator
        self.jobs = {}
        self.lock = RLock()
        self.executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="narrator")

    def snapshot(self, job):
        with self.lock:
            return {
                key: job[key] for key in (
                    "id", "name", "kind", "state", "stage", "progress", "source",
                    "script", "error", "warnings", "removed", "sections_total",
                    "sections_done", "created_at",
                )
            }

    def get(self, identifier, session):
        with self.lock:
            job = self.jobs.get(identifier)
            if not job or job["session"] != session:
                raise HTTPException(404, "This document is no longer available. Upload it again.")
            return job

    def submit(self, session, name, kind, content, settings):
        identity = hashlib.sha256(content)
        identity.update(json.dumps({
            "session": session, "settings": settings, "kind": kind,
            "model": nim_settings(STUDIO_MODEL_ENV)[1],
            "prompt": SCRIPT_INSTRUCTIONS, "version": 1,
        }, sort_keys=True).encode())
        identifier = identity.hexdigest()
        with self.lock:
            if identifier in self.jobs:
                return self.snapshot(self.jobs[identifier])
            if sum(j["state"] in ("queued", "processing") for j in self.jobs.values()) >= 8:
                raise HTTPException(429, "The studio has several documents in progress. Try again shortly.")
            # Keep the local cache bounded. Never evict an active document.
            if len(self.jobs) >= 32:
                finished = [key for key, j in self.jobs.items() if j["state"] in ("ready", "error")]
                if finished:
                    del self.jobs[finished[0]]
            job = {
                "id": identifier, "session": session, "name": name, "kind": kind,
                "content": content, "settings": settings, "state": "queued",
                "stage": "Waiting for the studio", "progress": 0, "source": "",
                "script": "", "error": None, "warnings": [], "removed": [],
                "sections": [], "translations": [], "sections_total": 0,
                "sections_done": 0, "created_at": datetime.now(timezone.utc).isoformat(),
            }
            self.jobs[identifier] = job
            self.executor.submit(self.run, identifier)
            return self.snapshot(job)

    def run(self, identifier):
        with self.lock:
            job = self.jobs[identifier]
            job.update(state="processing", stage="Reading your document", error=None)
        try:
            if not job["source"]:
                if job["kind"] == "pdf":
                    extraction = self.extractor(job["content"], **job["settings"])
                else:
                    extraction = {"text": job["content"].decode(), "removed": [], "warnings": []}
                sections = split_text(extraction["text"])
                if not sections:
                    raise ValueError("There is no readable text in this document.")
                with self.lock:
                    job.update(
                        source=extraction["text"], warnings=extraction["warnings"],
                        removed=extraction["removed"], sections=sections,
                        sections_total=len(sections), progress=12,
                    )
                    if len(sections) > 1:
                        job["warnings"].append(
                            "This document is translated in sections. Review transitions and references across section boundaries."
                        )
            for index in range(len(job["translations"]), len(job["sections"])):
                with self.lock:
                    job["stage"] = f"Finding the meaning · section {index + 1} of {len(job['sections'])}"
                translated = self.translator(job["sections"][index])
                with self.lock:
                    job["translations"].append(translated)
                    job.update(
                        script="\n\n".join(job["translations"]), sections_done=index + 1,
                        progress=12 + round(88 * (index + 1) / len(job["sections"])),
                    )
            with self.lock:
                job.update(state="ready", stage="Ready to listen", progress=100, content=b"")
        except (ValueError, RuntimeError) as error:
            with self.lock:
                job.update(state="error", stage="A little attention needed", error=str(error))
        except Exception:
            with self.lock:
                job.update(
                    state="error", stage="A little attention needed",
                    error="We couldn’t process this document. Try a different PDF or a smaller page range.",
                )

    def retry(self, identifier, session):
        with self.lock:
            job = self.get(identifier, session)
            if job["state"] == "error":
                job.update(state="queued", stage="Picking up where we left off", error=None)
                self.executor.submit(self.run, identifier)
            return self.snapshot(job)


class TextInput(BaseModel):
    text: str = Field(min_length=1, max_length=40000)
    name: str = Field(default="Untitled thought", max_length=120)


class SpeechInput(BaseModel):
    text: str = Field(min_length=1, max_length=40000)
    voice: Literal["Luna", "Hugo"] = "Luna"


class ReadingStatusInput(BaseModel):
    status: Literal["READ", "NOT YET", "NOT INTERESTED", "In Progress"]


class PublicIssue(BaseModel):
    sender: str
    subject: str = Field(max_length=300)
    body: str = Field(min_length=1, max_length=32000)


class NewsletterFetchInput(BaseModel):
    limit: int = Field(default=3, ge=1, le=8)


class NewsletterSummaryInput(BaseModel):
    selected: list[int] = Field(min_length=1, max_length=8)


def create_app(manager=None, speech_manager=None):
    jobs = manager or JobManager()
    audio_jobs = speech_manager or KittenAudioJobs()
    newsletter_batches = {}
    newsletter_lock = RLock()

    @asynccontextmanager
    async def lifespan(app):
        yield
        jobs.executor.shutdown(wait=False, cancel_futures=True)
        audio_jobs.executor.shutdown(wait=False, cancel_futures=True)

    app = FastAPI(title="Narrator", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.state.jobs = jobs
    app.state.speech_jobs = audio_jobs

    @app.middleware("http")
    async def local_access(request: Request, call_next):
        host = request.headers.get("host", "")
        if not re.fullmatch(r"(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?", host):
            return JSONResponse({"detail": "This studio is available on localhost only."}, status_code=403)
        origin = request.headers.get("origin")
        if origin and not re.fullmatch(r"http://(?:localhost|127\.0\.0\.1|\[::1\])(?::\d+)?", origin):
            return JSONResponse({"detail": "Use your local Narrator studio."}, status_code=403)
        response = await call_next(request)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        if request.url.path.startswith("/api"):
            response.headers["Cache-Control"] = "no-store"
        return response

    def session_id(value):
        if not value or not re.fullmatch(r"[a-zA-Z0-9-]{16,80}", value):
            raise HTTPException(400, "Please refresh the studio to start a session.")
        return value

    @app.get("/api/publications")
    def public_issues(x_narrator_session: str = Header(default="")):
        session_id(x_narrator_session)
        return {"newsletters": editions()}

    @app.post("/api/publications/summary")
    def public_summary(payload: PublicIssue, x_narrator_session: str = Header(default="")):
        session_id(x_narrator_session)
        if payload.sender not in SOURCES or not payload.body.strip():
            raise HTTPException(400, "Choose an issue and provide its text.")
        return generate_newsletter_script([payload.model_dump()])

    @app.post("/api/email/newsletters")
    def email_newsletters(payload: NewsletterFetchInput, x_narrator_session: str = Header(default="")):
        session = session_id(x_narrator_session)
        try:
            newsletters = fetch_newsletters(payload.limit)
        except GmailConfigurationError as error:
            raise HTTPException(503, str(error)) from error
        except TimeoutError as error:
            raise HTTPException(504, "Gmail took too long to respond. Try again.") from error
        except (imaplib.IMAP4.error, OSError, RuntimeError) as error:
            raise HTTPException(502, "Couldn’t fetch newsletters from Gmail. Try again.") from error

        batch_id = uuid.uuid4().hex
        with newsletter_lock:
            newsletter_batches.pop(session, None)
            if len(newsletter_batches) >= 16:
                del newsletter_batches[next(iter(newsletter_batches))]
            newsletter_batches[session] = (batch_id, newsletters)
        return {"id": batch_id, "newsletters": [
            {"index": index, "sender": item["sender"], "subject": item["subject"]}
            for index, item in enumerate(newsletters)
        ]}

    @app.post("/api/email/newsletters/{batch_id}/summary")
    def email_summary(batch_id: str, payload: NewsletterSummaryInput, x_narrator_session: str = Header(default="")):
        session = session_id(x_narrator_session)
        with newsletter_lock:
            batch = newsletter_batches.get(session)
        if not batch or batch[0] != batch_id:
            raise HTTPException(404, "Fetch newsletters again to create a brief.")
        newsletters = batch[1]
        selected = sorted(set(payload.selected))
        if any(index < 0 or index >= len(newsletters) for index in selected):
            raise HTTPException(400, "Select newsletters from the current batch.")
        return generate_newsletter_script([newsletters[index] for index in selected])

    def generate_newsletter_script(items):
        try:
            script = summarize_newsletters(items)
        except NimConfigurationError as error:
            raise HTTPException(503, str(error)) from error
        except NimTimeoutError as error:
            raise HTTPException(504, str(error)) from error
        except ValueError as error:
            raise HTTPException(400, str(error)) from error
        except RuntimeError as error:
            raise HTTPException(502, str(error)) from error
        return {"script": script}

    @app.get("/api/status")
    def status():
        return {"configured": bool(nim_settings(STUDIO_MODEL_ENV)[0])}

    @app.get("/api/documents")
    def documents(x_narrator_session: str = Header(default="")):
        session = session_id(x_narrator_session)
        with jobs.lock:
            return [jobs.snapshot(j) for j in reversed(list(jobs.jobs.values())) if j["session"] == session]

    @app.get("/api/speech/voices")
    def speech_voices():
        try:
            return {"voices": installed_voices()}
        except RuntimeError as error:
            raise HTTPException(503, str(error)) from error

    @app.post("/api/speech", status_code=202)
    def speech(payload: SpeechInput, x_narrator_session: str = Header(default="")):
        session = session_id(x_narrator_session)
        if not payload.text.strip():
            raise HTTPException(400, "There is no text to speak.")
        try:
            return audio_jobs.submit(payload.text, payload.voice, session)
        except ValueError as error:
            raise HTTPException(429, str(error)) from error

    def find_audio(identifier, session):
        try:
            return audio_jobs.get(identifier, session_id(session))
        except KeyError as error:
            raise HTTPException(404, "This recording is no longer cached. Press Listen to prepare it again.") from error

    @app.get("/api/speech/{identifier}")
    def speech_status(identifier: str, x_narrator_session: str = Header(default="")):
        return audio_jobs.snapshot(find_audio(identifier, x_narrator_session))

    @app.get("/api/speech/{identifier}/file")
    def speech_file(identifier: str, x_narrator_session: str = Header(default="")):
        job = find_audio(identifier, x_narrator_session)
        if job["state"] != "ready":
            raise HTTPException(409, "The recording is not ready yet.")
        return Response(job["audio"], media_type="audio/wav")

    def read_notion_news(reader, period):
        try:
            return reader(period)
        except RuntimeError as error:
            raise HTTPException(503, "Configure the Notion connection in .env.") from error
        except httpx.TimeoutException as error:
            raise HTTPException(504, "Notion took too long to respond. Try again.") from error
        except httpx.HTTPStatusError as error:
            raise HTTPException(
                502, "Notion could not load the news. Check the database connection and try again."
            ) from error
        except httpx.RequestError as error:
            raise HTTPException(502, "Could not connect to Notion. Try again.") from error

    @app.get("/api/news/calendar/{month}")
    def news_calendar(month: str, x_narrator_session: str = Header(default="")):
        session_id(x_narrator_session)
        try:
            first_day = date.fromisoformat(f"{month}-01")
        except ValueError as error:
            raise HTTPException(422, "Enter a month in YYYY-MM format.") from error
        return {"month": month, "days": read_notion_news(get_news_progress, first_day)}

    @app.get("/api/news/{day}")
    def daily_news(day: date, x_narrator_session: str = Header(default="")):
        """Read one day's Notion stories without starting a translation job."""
        session_id(x_narrator_session)
        stories = read_notion_news(get_news_for_date, day.isoformat())
        return {"date": day.isoformat(), "count": len(stories), "stories": stories}

    @app.patch("/api/news/{day}/{page_id}/status")
    def change_reading_status(
        day: date,
        page_id: uuid.UUID,
        payload: ReadingStatusInput,
        x_narrator_session: str = Header(default=""),
    ):
        session_id(x_narrator_session)

        try:
            stories = get_news_for_date(day.isoformat())
            if not any(story["id"] == str(page_id) for story in stories):
                raise HTTPException(404, "Story not found in this brief.")

            status = update_reading_status(str(page_id), payload.status)
        except RuntimeError as error:
            raise HTTPException(503, "Configure the Notion connection in .env.") from error
        except httpx.TimeoutException as error:
            raise HTTPException(504, "Notion timed out. Refresh to check the saved status.") from error
        except httpx.HTTPStatusError as error:
            if error.response.status_code == 403:
                detail = "Give the Narrator connection permission to update content in Notion."
            elif error.response.status_code == 400:
                detail = "Check that the status option exists in Notion with the exact same name."
            else:
                detail = "Notion could not save the reading status. Try again."
            raise HTTPException(502, detail) from error
        except httpx.RequestError as error:
            raise HTTPException(502, "Could not reach Notion. Try again.") from error

        return {"id": str(page_id), "status": status}

    @app.post("/api/documents", status_code=202)
    async def upload(
        file: UploadFile = File(...),
        first_page: int = Form(default=1, ge=1),
        last_page: int = Form(default=0, ge=0),
        remove_footnotes: bool = Form(default=True),
        x_narrator_session: str = Header(default=""),
    ):
        session = session_id(x_narrator_session)
        if last_page and last_page < first_page:
            raise HTTPException(400, "The last page must come after the first page.")
        if last_page and last_page - first_page + 1 > 100:
            raise HTTPException(400, "Choose up to one hundred pages per document.")
        content = await file.read(MAX_FILE_BYTES + 1)
        await file.close()
        if len(content) > MAX_FILE_BYTES:
            raise HTTPException(413, "Choose a PDF smaller than twenty megabytes.")
        if not content.startswith(b"%PDF-"):
            raise HTTPException(400, "This file isn’t a readable PDF. Choose a PDF with selectable text.")
        return jobs.submit(session, (file.filename or "Untitled.pdf")[:180], "pdf", content, {
            "start_page": first_page, "end_page": last_page or None,
            "remove_footnotes": remove_footnotes,
        })

    @app.post("/api/text", status_code=202)
    def translate_text(payload: TextInput, x_narrator_session: str = Header(default="")):
        session = session_id(x_narrator_session)
        if not payload.text.strip():
            raise HTTPException(400, "Add a passage first.")
        return jobs.submit(session, payload.name.strip() or "Untitled thought", "text", payload.text.strip().encode(), {})

    @app.get("/api/documents/{identifier}")
    def document(identifier: str, x_narrator_session: str = Header(default="")):
        return jobs.snapshot(jobs.get(identifier, session_id(x_narrator_session)))

    @app.post("/api/documents/{identifier}/retry", status_code=202)
    def retry(identifier: str, x_narrator_session: str = Header(default="")):
        return jobs.retry(identifier, session_id(x_narrator_session))

    @app.get("/{path:path}")
    def frontend(path: str):
        if path == "api" or path.startswith("api/"):
            raise HTTPException(404, "Not found")
        dist = (ROOT / "frontend" / "dist").resolve()
        asset = (dist / path).resolve()
        if not asset.is_relative_to(dist):
            raise HTTPException(404, "Not found")
        if path and asset.is_file():
            return FileResponse(asset)
        index = dist / "index.html"
        if not index.is_file():
            raise HTTPException(503, "The React interface is not built yet. Use npm run dev or npm run build.")
        return FileResponse(index, headers={"Cache-Control": "no-store"})

    return app


app = create_app()
