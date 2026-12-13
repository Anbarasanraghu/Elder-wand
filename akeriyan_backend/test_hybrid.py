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
        result = self.ask("write python code")
        self.assertEqual(result["reason"], "cloud_unavailable")
        self.assertEqual(result["nvidia_error"], "missing_key")

    def test_provider_status_without_sensitive_details(self):
        with patch.object(settings, "nvidia_api_key", SecretStr("dummy")), \
                patch.object(httpx.AsyncClient, "post") as post:
            for status in (401, 403, 404, 429, 503):
                post.return_value = httpx.Response(status, text="private provider body",
                    request=httpx.Request("POST", "https://example.org"))
                result = self.ask("write python code")
                self.assertEqual(result["nvidia_error"], f"http_{status}")
                self.assertNotIn("dummy", str(result))
                self.assertNotIn("private provider body", str(result))
            settings.nvidia_api_key = SecretStr("dummy" + chr(92))
            self.assertEqual(self.ask("write python code")["nvidia_error"], "invalid_key_format")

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
            with patch.object(settings, "nvidia_model", "meta/llama-3.3-70b-instruct"):
                self.assertEqual(self.ask("debug Python code")["route"], "cloud")
                self.assertEqual(post.call_args.kwargs["json"]["model"],
                                 "nvidia/nemotron-3.5-lightning-30b-a3b")
            with patch.object(settings, "nvidia_model", "vendor/custom"):
                self.ask("debug Python code")
                self.assertEqual(post.call_args.kwargs["json"]["model"], "vendor/custom")
                self.assertNotIn("chat_template_kwargs", post.call_args.kwargs["json"])
            self.assertEqual(post.call_args.kwargs["headers"]["Authorization"], "Bearer dummy")
            article = {"title": "Source", "url": "https://example.org", "excerpt": "Evidence"}
            with patch.object(hybrid.websearch, "retrieve", return_value=[article]):
                self.assertEqual(self.ask("research rain")["provider"], "nvidia")
                self.assertIn("Evidence", post.call_args.kwargs["json"]["messages"][1]["content"])
                post.side_effect = httpx.ReadTimeout("timeout")
                result = self.ask("search rain")
                self.assertEqual(result["provider"], "extract")
                self.assertEqual(result["nvidia_error"], "timeout")
