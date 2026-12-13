import unittest
from unittest.mock import patch

import httpx
from fastapi.testclient import TestClient
from pydantic import SecretStr

from app.config import settings
from app.main import app
from app.services.nlu import hybrid


class HybridTest(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app)
        self.addCleanup(self.client.close)
        for field, value in (("device_token", "test-only"), ("nvidia_api_key", SecretStr(""))):
            override = patch.object(settings, field, value)
            override.start()
            self.addCleanup(override.stop)

    def ask(self, text):
        response = self.client.post("/v1/assistant/route", json={"text": text},
                                    headers={"Authorization": "Bearer test-only"})
        self.assertEqual(response.status_code, 200)
        return response.json()

    def test_device_commands(self):
        with patch.object(hybrid, "generate") as generate:
            for command in ["open VS Code", "set an alarm for 7", "hello"]:
                self.assertEqual(self.ask(command)["route"], "local")
            generate.assert_not_called()

    def test_missing_key(self):
        self.assertEqual(self.ask("write python code")["reason"], "cloud_unavailable")

    def test_web_extract_and_empty(self):
        article = {"title": "Example", "url": "https://example.org/topic",
                   "excerpt": "An article excerpt with a definition."}
        with patch.object(hybrid.websearch, "retrieve", return_value=[article]) as lookup:
            result = self.ask("search ethical hacking")
            lookup.assert_awaited_once_with("ethical hacking")
            self.assertIn(article["excerpt"], result["speak"])
            self.assertEqual(result["sources"][0]["url"], article["url"])
        with patch.object(hybrid.websearch, "retrieve", return_value=[]), \
                patch.object(hybrid, "generate") as generate:
            self.assertFalse(self.ask("research something")["sources"])
            generate.assert_not_called()

    def test_nim_and_timeout(self):
        response = httpx.Response(200, request=httpx.Request("POST", "https://example.org"),
            json={"choices": [{"message": {"content": "Sample answer"}}]})
        with patch.object(settings, "nvidia_api_key", SecretStr("dummy")), \
                patch.object(httpx.AsyncClient, "post", return_value=response) as post:
            self.assertEqual(self.ask("debug Python code")["route"], "cloud")
            self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], "Bearer dummy")
            article = {"title": "Source", "url": "https://example.org", "excerpt": "Evidence"}
            with patch.object(hybrid.websearch, "retrieve", return_value=[article]):
                self.assertEqual(self.ask("research rain")["provider"], "nvidia")
                self.assertIn("Evidence", post.call_args.kwargs["json"]["messages"][1]["content"])
                post.side_effect = httpx.ReadTimeout("timeout")
                self.assertEqual(self.ask("search rain")["provider"], "extract")
