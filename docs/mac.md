# Narrator for Mac

The desktop Studio runs a local Python API and a React interface. The optional Swift launcher opens both in one window. For a preview of the Android layout, use the [Flutter guide](../mobile/README.md) instead.

## Install

Use macOS 13 or later, Python 3.13, Node.js 24.11 or later in the 24.x line, npm and the Xcode command line tools. From the repository root, run these commands once.

```sh
python3.13 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
npm ci
cp -n .env.example .env
```

Fill in the integrations you want in `.env` using the [connection guide](../README.md#connections). Then run `bash scripts/install-macos-app.sh` and open `~/Applications/Narrator.app`. Keep the checkout and its virtual environment in place. The launcher uses both.

For browser development, run `npm run dev` and open [localhost:5173](http://localhost:5173). The API listens on port 8000. Stop the desktop app before starting development and stop the development server before opening the desktop app.

## Narrator on macOS

**Narrator.app** gives the studio its own Mac window and a Dock icon. Opening it starts the local server. Closing the window or pressing **⌘Q** stops the server and releases port 8000.

- **Desktop** uses Swift and AppKit for the window and app lifecycle, with WebKit’s `WKWebView` to display the studio.
- **Frontend** uses React and Vite. The launcher loads the production build.
- **Backend** uses Python and FastAPI. Uvicorn serves both the built frontend and the API at `127.0.0.1:8000`.

From a working Narrator checkout on macOS 13 or later, run `bash scripts/install-macos-app.sh` to build and install the app in `~/Applications`. Open it from Finder or drag it to the Dock. Stop any development server using port 8000 before launching it. Rerun the installer after frontend or launcher changes.

## From documents to understanding

Upload a text-based PDF to begin translation automatically, or paste a passage directly. PDF extraction happens locally, using layout and font-size rules to identify likely headers, footers, page numbers, and footnotes. The extracted source and removed lines remain available for review.

The React studio brings the original text, spoken translation, and playback controls into one quiet workspace. Longer documents are translated in sections, and failed translation jobs can resume from completed sections. Translations can be copied or downloaded to keep.

Studio rewrites send the extracted PDF text or pasted passage to NVIDIA NIM. Studio and Email News use `NVIDIA_API_KEY` from the local `.env`, or `NVIDIA_NIM_API_KEY` if set. The optional `NVIDIA_STUDIO_MODEL` and `NVIDIA_EMAIL_MODEL` settings override the model for each feature separately.

PDF cleanup is heuristic, and generated explanations can make mistakes. Scanned PDFs require OCR, which this version does not provide. The original source remains the reference for checking an interpretation.

## Your daily AI brief

Narrator connects to the Notion database populated by [AI-Daily-Brief](https://github.com/rahulprasath-s/AI-Daily-Brief). Choose a date to browse its ranked stories in a table, inspect summary and reading statuses, and open the original articles.

Click **Calendar** beside **Refresh** to open the monthly progress view. It shows a ten-segment meter and a count such as **7/10** for each day with a brief. Use the arrows to browse months. Picking a date or selecting **Today** opens that day's brief and closes the calendar.

Among the day's top ten stories, every assigned status beyond **Not yet** counts toward progress, including **Read**, **In progress**, and **Not interested**. Blank statuses and **Not yet** contribute zero. Changes to the selected brief update its meter as Narrator syncs with Notion. Use **Refresh** to reload progress for the displayed month.

Select a story to read its saved summary and listen to it. Article extraction and summarization happen in AI-Daily-Brief. Narrator reads the saved results directly from Notion. Stories with pending, failed, or unavailable summaries retain their status rather than being presented as finished briefings.

Use **Previous story** and **Next story** at the bottom of the story panel to browse every Notion entry for the selected date in table order, including stories without a ready summary. The buttons disable at the start and end of the list. Choosing another story stops the current playback.

Click **Play Today’s Brief** to listen to the day's ready summaries in rank order. Narrator generates one recording at a time with your selected voice and advances when each story ends. The queue controls let you skip between ready summaries or stop the brief. If a recording fails, retry it in the player or skip to the next story.

**Resume brief** continues from the saved story and word in the same browser. Progress is saved separately for each date. To resume an older brief after reloading, select its date first. An edited summary starts at its first word, and finishing a brief clears that day's progress.

Use **Reading status** in the story reader or the news table to mark a story as Read, Not yet, Not interested, or In progress. Narrator saves that choice to Notion. Edits made in Notion appear when you return to Narrator or on its next 30-second check while the tab is visible. The Notion connection needs permission to update content.

## Email News

Open **Email News** to see up to eight matching newsletters from the last 14 days in your Gmail inbox. Narrator checks only the configured senders and filters shared addresses such as LinkedIn by newsletter identity. It reads via IMAP without marking messages as read and skips duplicate messages and identical bodies within each fetch.

Each newsletter has its own **Generate brief** button. NVIDIA NIM receives the text of that newsletter when you click. The brief keeps substantive AI developments, explains their practical implications, and preserves useful details and caveats. It leaves out ads, unrelated stories, and passing AI mentions. Rich issues get a fuller brief, while sparse issues stay short. Use **Generate audio** below the brief to listen locally with Luna or Hugo.

Gmail and NVIDIA credentials stay in the local `.env` file. An opened Email News view keeps its generated briefs available in memory so you can reopen them during that visit without another NVIDIA request.

## Free, local neural speech

Listening uses **Luna** and **Hugo** from [KittenTTS Nano](https://huggingface.co/KittenML/kitten-tts-nano-0.8-int8), a compact fifteen-million-parameter model running on the Python server's CPU. Preview either voice before listening. The browser plays a generated recording, so voice selection works consistently across Chrome and Safari.

Open a spoken script or a saved news summary, choose a voice, and click **Generate audio**. Narrator prepares the recording on demand and starts playback. Switching voices stops playback and keeps your reading position. Click **Generate audio** again to hear the newly selected voice.

- Continuous playback with pause and resume.
- Seven-word highlighting driven by the audio clock and model-predicted phoneme timings mapped to the original words. Highlight groups do not split playback into separate clips.
- A draggable word-position bar and forward/back controls that seek within the same recording.
- A playback speed dropdown with 0.5×, 0.75×, 1.0×, 1.25×, 1.5×, 1.75×, and 2.0×. Speed changes apply immediately without regenerating speech.

The approximately twenty-five-megabyte model is downloaded once and cached locally in an ignored model directory. Speech inference is free and runs offline after that download, without a speech API key, GPU, or PyTorch. Word timings are predictions for listening navigation, not forced alignment.

The downloaded model remains cached between sessions. Uploaded documents, translations, and generated recordings are held temporarily in memory on the Python server, not stored as a permanent library. Download translations you want to retain.
