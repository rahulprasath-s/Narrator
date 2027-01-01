import deployment from "./deployment.local.json" with { type: "json" };
import { bindings, defineConfig } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	worker: {
		name: "narrator-notion-bridge",
		compatibilityDate: "2026-12-17",
		entrypoint,
		observability: { enabled: false },
		assets: { runWorkerFirst: ["/api/*"] },
		env: {
			FIREBASE_PROJECT_ID: bindings.text(deployment.firebaseProject),
			NARRATOR_OWNER_UID: bindings.secret(),
			GMAIL_ADDRESS: bindings.secret(),
			GMAIL_APP_PASSWORD: bindings.secret(),
			NVIDIA_API_KEY: bindings.secret(),
			NOTION_API_KEY: bindings.secret(),
			NOTION_NEWS_DATA_SOURCE_ID: bindings.text(deployment.notionSource),
		},
	},
});
