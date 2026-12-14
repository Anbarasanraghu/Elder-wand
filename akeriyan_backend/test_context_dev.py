import unittest
from unittest.mock import patch

import httpx
from app.services import context_dev as ctx


class ContextTest(unittest.IsolatedAsyncioTestCase):
    async def test_unmatched_brand(self):
        body = {"result": {"isError": True, "structuredContent": {"error_code": "NOT_FOUND"}}}
        with patch.object(ctx, "keys", return_value=["a", "b"]), patch.object(
            httpx.AsyncClient, "post", return_value=httpx.Response(
                200, json=body, request=httpx.Request("POST", "https://example.com"))
        ) as post:
            self.assertEqual(await ctx.run("lookup", "Agzus"), {"results": []})
            self.assertEqual(post.await_count, 1)

    def setUp(self):
        ctx._blocked.clear()
        ctx._cache.clear()
        self.addCleanup(ctx._blocked.clear)
        self.addCleanup(ctx._cache.clear)

    async def test_rotation_and_cache(self):
        seen = []
        def handler(request):
            seen.append(request.headers["authorization"])
            if len(seen) == 1:
                return httpx.Response(429, headers={"Retry-After": "90"})
            return httpx.Response(200, json={"result": {"content": [
                {"type": "text", "text": "success"}]}})
        client = httpx.AsyncClient
        with patch.object(ctx, "keys", return_value=["one", "two"]), patch.object(
            httpx, "AsyncClient", side_effect=lambda **kw: client(transport=httpx.MockTransport(handler))
        ):
            for phrase in ("search test", "search test", "news test"):
                self.assertEqual(await ctx.command("context " + phrase), "success")
        self.assertEqual(seen, ["Bearer one", "Bearer two", "Bearer two"])

    async def test_limits_and_auth(self):
        for status, count in ((402, 2), (401, 1), (500, 1)):
            ctx._blocked.clear()
            with patch.object(ctx, "keys", return_value=["a", "b"]), patch.object(
                httpx.AsyncClient, "post", return_value=httpx.Response(
                    status, request=httpx.Request("POST", "https://example.com"))
            ) as post:
                with self.assertRaises(ctx.Unavailable):
                    await ctx.run("news", "test")
                self.assertEqual(post.await_count, count)

    async def test_no_key(self):
        with patch.object(ctx, "keys", return_value=[]):
            self.assertEqual(await ctx.search_rows("hello"), [])
            self.assertIn("key", await ctx.command("context news hello"))
            self.assertIn("confirm", await ctx.command("context crawl example.com"))
            self.assertEqual(await ctx.command("context delete test"), ctx.HELP)
