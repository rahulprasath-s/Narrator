import { publicationResponse } from "./publications.ts";
import { emailResponse } from "./mail.ts";
import { createRemoteJWKSet, jwtVerify } from "jose";
import { getNewsForDate, saveReadingStatus } from "./notion-news.ts";

const keys = createRemoteJWKSet(
	new URL(
		"https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com",
	),
);

export default {
	async fetch(request, env) {
		const project = env.FIREBASE_PROJECT_ID;
		if (!project) {
			return Response.json({ detail: "Missing Firebase project" }, { status: 500 });
		}
		const authorization = request.headers.get("Authorization");
		const token = authorization?.match(/^Bearer (\S+)$/i)?.[1];
		if (!token) {
			return Response.json({ detail: "Sign-in required" }, { status: 401 });
		}

		try {
			const { payload, protectedHeader } = await jwtVerify(token, keys, {
				algorithms: ["RS256"],
				issuer: `https://securetoken.google.com/${project}`,
				audience: project,
				requiredClaims: ["sub", "exp", "iat", "auth_time"],
			});

			const now = Math.floor(Date.now() / 1000);
			if (
				!protectedHeader.kid ||
				typeof payload.iat !== "number" ||
				payload.iat > now ||
				typeof payload.auth_time !== "number" ||
				payload.auth_time > now
			) {
				return Response.json({ detail: "Invalid token" }, { status: 401 });
			}

			if (!env.NARRATOR_OWNER_UID || payload.sub !== env.NARRATOR_OWNER_UID) {
				return Response.json({ detail: "Access denied" }, { status: 403 });
			}
		} catch {
			return Response.json({ detail: "Invalid token" }, { status: 401 });
		}

		const { pathname } = new URL(request.url);
		const headers = { "Cache-Control": "no-store" };
		if (pathname === "/api/publications" || pathname === "/api/publications/summary") {
			return publicationResponse(request, env);
		}
		const mail = /^\/api\/email\/newsletters(?:\/(\d+-\d+)\/summary)?$/.exec(pathname);
		if (mail) {
			if (request.method !== "POST") {
				return Response.json(
					{ detail: "POST required" },
					{ status: 405, headers: { ...headers, Allow: "POST" } },
				);
			}
			return emailResponse(env, mail[1]);
		}
		if (
			request.method !== "GET" &&
			!(request.method === "PATCH" && pathname.startsWith("/api/news/"))
		) {
			return Response.json(
				{ detail: "Method not allowed" },
				{
					status: 405,
					headers: { ...headers, Allow: pathname.startsWith("/api/news/") ? "GET, PATCH" : "GET" },
				},
			);
		}
		if (pathname === "/" || pathname === "/api/session") {
			return Response.json({ ok: true }, { headers });
		}
		if (!pathname.startsWith("/api/news/")) {
			return Response.json({ detail: "Not found" }, { status: 404, headers });
		}

		const day = pathname.slice("/api/news/".length);
		const date = new Date(`${day}T00:00:00Z`);
		if (
			!/^\d{4}-\d{2}-\d{2}$/.test(day) ||
			day.startsWith("0000") ||
			!Number.isFinite(date.getTime()) ||
			date.toISOString().slice(0, 10) !== day
		) {
			return Response.json({ detail: "Use a valid YYYY-MM-DD date" }, { status: 400, headers });
		}
		if (!env.NOTION_API_KEY || !env.NOTION_NEWS_DATA_SOURCE_ID) {
			return Response.json({ detail: "Notion is not configured" }, { status: 500, headers });
		}

		try {
			if (request.method === "PATCH") {
				const data = await request.json().catch(() => null);
				return await saveReadingStatus(day, data, env);
			}
			const stories = await getNewsForDate(day, env);
			return Response.json({ date: day, count: stories.length, stories }, { headers });
		} catch {
			return Response.json(
				{ detail: "Could not load the brief from Notion" },
				{ status: 502, headers },
			);
		}
	},
} satisfies ExportedHandler<Env>;
