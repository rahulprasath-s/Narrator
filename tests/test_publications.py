import unittest
from unittest.mock import patch
from fastapi.testclient import TestClient
from api import create_app
from publications import latest


class EditionTests(unittest.TestCase):
    def test_isolated_failures_and_safe_originals(self):
        for sender in ("The Neuron", "The Rundown AI"):
            issue = latest(sender, lambda _: "<rss><channel><item><link>https://example.org/p/no</link></item></channel></rss>")
            self.assertNotIn("example.org", issue["url"])
            self.assertFalse(issue["body"])

    def test_preview_and_selected_text_only(self):
        issue = latest("The Rundown AI", lambda _: "<rss><channel><item><title>Title</title><link>https://www.therundown.ai/articles/news</link><description>Preview</description></item></channel></rss>")
        self.assertEqual(issue["preview"], "Preview")
        self.assertFalse(issue["body"])
        with TestClient(create_app(),base_url="http://localhost",headers={"X-Narrator-Session":"public-test-session-01"}) as client, patch("api.summarize_newsletters",return_value="Summary") as nim:
            data = {key: issue[key] for key in ("sender","subject","body")}
            route="/api/publications/summary"
            self.assertEqual(client.post(route,json=data).status_code,422)
            nim.assert_not_called()
            data["body"]="A pasted article."
            self.assertEqual(client.post(route,json=data).json(),{"script":"Summary"})
            nim.assert_called_once_with([data])
