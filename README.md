<p align="center"><img src="frontend/public/favicon.svg" width="72" alt="Narrator logo"></p>

# Narrator

Read your daily AI headlines, turn a newsletter into a short briefing, or listen to a paper while following the text. Narrator connects to your own Notion database and Gmail inbox. It uses NVIDIA NIM for rewriting and summarization and runs speech synthesis locally on Mac and Android.

## Choose a version

| Platform | What you can do | Get started |
| --- | --- | --- |
| **Mac** | Read and listen to news, track daily progress, and turn PDFs or pasted text into spoken scripts in Studio. | [Install the Mac app](docs/mac.md) |
| **Android** | Browse stories, update Notion, summarize email, and tap a highlighted word to jump through offline audio. | [Build the standalone APK](mobile/README.md) |
| **iPad** | Read AI Brief and generate Email News summaries in a Home Screen web app. A Cloudflare Worker handles requests while your Mac is off. | [Deploy the iPad web app](narrator-ipad/README.md) |

The iPad web app is text-only. There is also an [unsigned native iPad build](mobile/README.md#native-ipad-build) for developers who want to use Flutter and Apple signing.

## How it works

- **AI Brief** shows ranked stories for a date. Expand a headline to read the saved summary and open the original source. Mark it **Read**, **Not yet**, **In progress**, or **Not interested**. Devices connected to the same Notion data source see the change when they refresh.
- **AI Newsletters** loads the latest public editions from [TLDR AI](https://tldr.tech/ai/archives), [Superhuman AI](https://www.superhuman.ai/archive) and [The Neuron](https://www.theneurondaily.com/archive). [The Rundown AI](https://www.therundown.ai/feed) supplies an RSS preview. Open the original and paste its text to generate a full brief. No Gmail connection or newsletter subscription is needed.
- **Email News** looks for supported newsletters in the last 14 days of your inbox. Choose **Generate brief** to send the selected newsletter to NVIDIA NIM. The inbox is opened read-only.
- **Local speech** uses KittenTTS Nano. Android bundles the model. Mac Studio downloads it on first use. Fetching news and generating AI summaries still require internet access.

## Connections

Bring your own accounts. You can use the native clients without deploying the iPad backend.

| Feature | What to provide |
| --- | --- |
| AI Brief | A Notion integration token and **data source ID**. Share the source with the integration and enable reading and updating content for status sync. |
| Email News | Your Gmail address and a Google app password for IMAP. Use an account that supports app passwords. |
| AI summaries and Studio | An NVIDIA NIM API key with access to the configured model. |
| iPad web sign-in | A Firebase web app with Google sign-in and a Cloudflare Worker configured for one owner's Firebase UID. |

Use [AI-Daily-Brief](https://github.com/rahulprasath-s/AI-Daily-Brief) or populate a compatible Notion data source yourself. Narrator reads existing summaries. For a matching story, set `Type` (select) to `NEWS` and fill in `Date` (date), `Title` (title), `Rank` and `Summary` (rich text), `Source` (select), `Link` (URL), and `Status` (status). Use the exact status names `NOT YET`, `In Progress`, `READ`, and `NOT INTERESTED`. For ready summaries set `Summary Status` (select) to `Ready`.

## Privacy

Mac Studio reads credentials from a local [environment file](.env.example). Flutter stores them in device secure storage. The iPad web app keeps service credentials in Cloudflare Worker secrets and checks Firebase identity before serving private data. Anyone hosting their own instance should configure their own accounts.

PDF extraction runs locally. Rewriting sends extracted text or pasted passages to NVIDIA. Choosing **Generate brief** sends the selected issue or pasted text to NVIDIA. The public reader uses up to 32,000 characters per issue. A publisher layout change or network failure can switch an issue to manual entry. Review generated content against its source. Keep credentials, private messages, and personal documents out of commits and issue reports.

## Development

Clone the project, then follow the platform guide above. Each JavaScript project has its own lockfile.

```sh
git clone https://github.com/rahulprasath-s/Narrator.git
cd Narrator
```

After the Mac setup, run the desktop checks from the repository root.

```sh
.venv/bin/python -m pip install -r requirements-dev.txt
.venv/bin/python -m unittest discover -s tests
npm test
npm run build
```

For contributions, include the platform, reproduction steps and tests you ran. Use synthetic mail and news fixtures. The [Worker tests](narrator-notion-bridge/test) cover authenticated routes, read-only inbox access and request construction.

## License

Copyright © Rahulprasath Selvaraj and Narrator contributors.

Narrator's original code is available under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`), without warranty. Bundled models and third-party components retain their own licenses. See [Third-party notices](THIRD_PARTY.md).
