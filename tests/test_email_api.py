"""Exercise the Email News API without contacting Gmail or NVIDIA NIM."""

import json
import os
import unittest
from unittest.mock import patch

import httpx
from fastapi.testclient import TestClient

from api import create_app
from email_news import GmailConfigurationError, summarize_newsletters
from nim_client import DEFAULT_NIM_MODEL, NIM_CHAT_URL


class EmailNewsTests(unittest.TestCase):
    headers = {"X-Narrator-Session": "email-test-session-1234"}
    other_headers = {"X-Narrator-Session": "other-test-session-1234"}
    articles = [
        {"sender": "news@example.com", "subject": "First issue", "body": "First private body."},
        {"sender": "ai@example.com", "subject": "Second issue", "body": "Second private body."},
    ]

    def setUp(self):
        client = TestClient(create_app(), base_url="http://127.0.0.1")
        self.client = self.enterContext(client)

    def fetch(self):
        return self.client.post("/api/email/newsletters", headers=self.headers, json={"limit": 2})

    def test_preview_keeps_mail_bodies_server_side_and_summarizes_only_selected_mail(self):
        with patch("api.fetch_newsletters", return_value=self.articles) as fetch, \
             patch("api.summarize_newsletters", return_value="A spoken AI brief.") as summarize:
            preview = self.fetch()
            self.assertEqual(preview.status_code, 200)
            self.assertNotIn("private body", preview.text)
            self.assertEqual(preview.json()["newsletters"][1], {
                "index": 1, "sender": "ai@example.com", "subject": "Second issue",
            })
            fetch.assert_called_once_with(2)
            summarize.assert_not_called()

            path = f"/api/email/newsletters/{preview.json()['id']}/summary"
            response = self.client.post(path, headers=self.headers, json={"selected": [1, 1]})
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response.json(), {"script": "A spoken AI brief."})
            summarize.assert_called_once_with([self.articles[1]])

    def test_other_sessions_stale_batches_and_invalid_indices_cannot_send_mail_to_nim(self):
        with patch("api.fetch_newsletters", return_value=self.articles), \
             patch("api.summarize_newsletters") as summarize:
            batch_id = self.fetch().json()["id"]
            path = f"/api/email/newsletters/{batch_id}/summary"
            self.assertEqual(self.client.post(path, headers=self.other_headers, json={"selected": [0]}).status_code, 404)
            self.assertEqual(self.client.post(path, headers=self.headers, json={"selected": [9]}).status_code, 400)
            self.fetch()
            self.assertEqual(self.client.post(path, headers=self.headers, json={"selected": [0]}).status_code, 404)
            summarize.assert_not_called()

    def test_missing_gmail_credentials_return_an_actionable_error(self):
        with patch("api.fetch_newsletters", side_effect=GmailConfigurationError("Set GMAIL_ADDRESS and GMAIL_APP_PASSWORD in Narrator’s .env.")):
            response = self.fetch()
        self.assertEqual(response.status_code, 503)
        self.assertIn("GMAIL_APP_PASSWORD", response.json()["detail"])

    def test_digest_uses_the_configured_nvidia_key_and_sends_only_selected_content(self):
        response = httpx.Response(200, json={"choices": [{
            "finish_reason": "stop", "message": {"content": "A spoken AI brief."},
        }]})
        with patch("nim_client.dotenv_values", return_value={}), \
             patch.dict(os.environ, {"NVIDIA_API_KEY": "test-nim-key"}, clear=True), \
             patch("nim_client.httpx.post", return_value=response) as post:
            self.assertEqual(summarize_newsletters([self.articles[1]]), "A spoken AI brief.")
        self.assertEqual(post.call_args.args[0], NIM_CHAT_URL)
        self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], "Bearer test-nim-key")
        payload = post.call_args.kwargs["json"]
        self.assertEqual(payload["model"], DEFAULT_NIM_MODEL)
        self.assertEqual(payload["chat_template_kwargs"], {"enable_thinking": False})
        self.assertEqual(json.loads(payload["messages"][1]["content"]), [self.articles[1]])

    def test_nim_failure_is_explained_without_exposing_provider_response_body(self):
        response = httpx.Response(429, text="Private upstream diagnostic")
        with patch("nim_client.dotenv_values", return_value={}), \
             patch.dict(os.environ, {"NVIDIA_API_KEY": "test-nim-key"}, clear=True), \
             patch("nim_client.httpx.post", return_value=response):
            with self.assertRaisesRegex(RuntimeError, r"NVIDIA NIM returned HTTP 429.*rate limit") as result:
                summarize_newsletters(self.articles)
        self.assertNotIn("Private upstream diagnostic", str(result.exception))

    def test_rotated_dotenv_key_wins_over_stale_process_values(self):
        response = httpx.Response(200, json={"choices": [{
            "finish_reason": "stop", "message": {"content": "A spoken AI brief."},
        }]})
        with patch("nim_client.dotenv_values", return_value={"NVIDIA_API_KEY": "rotated-key"}), \
             patch.dict(os.environ, {"NVIDIA_NIM_API_KEY": "stale-alias", "NVIDIA_API_KEY": "stale-key"}, clear=True), \
             patch("nim_client.httpx.post", return_value=response) as post:
            summarize_newsletters(self.articles)
        self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], "Bearer rotated-key")
