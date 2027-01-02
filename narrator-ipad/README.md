# Narrator for iPad

The web app runs in Safari or from the iPad Home Screen. One Cloudflare Worker serves the built interface and private API on the same origin. It checks Firebase ID tokens and accepts exactly one configured UID. Each deployment uses a single set of Notion, Gmail and NVIDIA credentials.

## 1. Prepare your accounts

1. Create a Firebase web app, enable Google sign-in and copy the web configuration. Use the same Firebase project for the client and the Worker.
2. In your own Cloudflare account, create a starter Worker named `narrator-notion-bridge` and note its HTTPS address. Pick a different name in [cloudflare.config.ts](../narrator-notion-bridge/cloudflare.config.ts) if that name is already in use. Deploying replaces the code at that name.
3. In Firebase Authentication settings, authorize the Worker's hostname without the protocol or path. Authorize `localhost` only if you use the development preview.
4. Collect your [Notion, Gmail and NVIDIA settings](../README.md#connections). The Notion integration needs access to the target database. The source ID differs from the integration token.

## 2. Configure a checkout

Use Node.js 24.11 or newer in the 24.x line and npm. Run from the repository root.

```sh
cp -n narrator-ipad/firebase-config.example.txt narrator-ipad/firebase-config.txt
cp -n narrator-notion-bridge/deployment.example.json narrator-notion-bridge/deployment.local.json
npm ci --prefix narrator-ipad
npm ci --prefix narrator-notion-bridge
```

Replace the example fields in the two local files.

| File | Contents |
| --- | --- |
| `narrator-ipad/firebase-config.txt` | Firebase web values for `apiKey`, `authDomain`, `projectId` and `appId`. These are embedded in the browser bundle. Use the default Firebase auth domain. |
| `narrator-notion-bridge/deployment.local.json` | Set `firebaseProject` to the same project ID, `notionSource` to the data source ID and `workerOrigin` to the HTTPS address without a trailing slash. |

Both files are ignored by Git. Keep private tokens and passwords out of these files and the browser bundle.

## 3. Set Worker secrets and deploy

In the Worker's production settings, add the following as **secrets** under **Variables and secrets**. Save the settings.

| Name | Value |
| --- | --- |
| `NARRATOR_OWNER_UID` | Your UID from Firebase Authentication → Users. Verify the account email before copying the UID. |
| `NOTION_API_KEY` | Notion integration token |
| `GMAIL_ADDRESS` | Gmail mailbox address |
| `GMAIL_APP_PASSWORD` | Google app password for that mailbox |
| `NVIDIA_API_KEY` | NVIDIA NIM API key |

If the Firebase user does not exist yet, use an unassigned placeholder UID for the first deployment. Sign in once, expect access to be denied, then replace the placeholder with your verified UID and save the Worker settings. Never grant ownership automatically to the first visitor.

From the repository root, run

```sh
cd narrator-notion-bridge
npx cf login
npm run check
npm test -- --run
npm run deploy
```

The deploy script rebuilds the iPad site before packaging the Worker. Only run it against an account and Worker you intend to update. The Worker serves the site without a local server.

## 4. Verify on iPad

Open your Worker address in Safari. Sign in, choose a date with stories and check that a saved status survives a refresh. In **Email News**, tap **Check Gmail**, then **Generate brief** for one newsletter. Only the selected issue is sent to NVIDIA. The [sender list](../narrator-notion-bridge/src/mail.ts) controls which newsletters appear.

Use **Share → Add to Home Screen**, turn on **Open as Web App**, and tap **Add**. You may need to sign in again on first launch.

**AI Newsletters** fetches public editions independently of Gmail. The Rundown AI offers a preview and an original link. Paste the article text if you want to generate its brief. Selecting a different publisher with a full issue lets you generate a brief directly.

## Local development

Run `node --test narrator-ipad/preview-brief.test.js` from the repository root. For a live preview, set up the [Python environment and local credentials](../docs/mac.md) first, then run `npm --prefix narrator-ipad run dev`. The preview uses port 5173 and verifies ownership through your deployed Worker. AI Newsletters runs on the deployed Worker even in preview. The local Gmail and Notion integrations use local credentials. Changing a reading status updates Notion.

## Troubleshooting

- **Sign-in fails:** Check the authorized hostname and Firebase project IDs.
- **Access denied:** Compare the signed-in Firebase UID with the Worker secret. An email address cannot replace a UID.
- **No stories:** Check the date, the source ID, Notion sharing and the exact database property names.
- **No newsletters:** Check the inbox for an allowed sender within the past 14 days. The Worker shows at most ten issues.
- **Summary fails:** Verify NVIDIA model access and the deployed API key. Keep credentials and email contents out of logs.
