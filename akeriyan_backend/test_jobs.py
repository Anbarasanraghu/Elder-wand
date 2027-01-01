import asyncio
import tempfile
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient
from app.api import jobs
from app.main import app
from app.config import settings


class JobTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for obj, key, value in [(jobs.projects, "_DB_PATH", tmp.name+"/projects.db"),
                                (jobs.memory, "_DB_PATH", tmp.name+"/memory.db"),
                                (settings, "device_token", "test")]:
            override = patch.object(obj, key, value)
            override.start()
            self.addCleanup(override.stop)
        self.client = TestClient(app)
        self.addCleanup(self.client.close)
        self.spec = dict(text="Research solar energy", mode="Research", depth="Quick")
        self.pass_review = '{"pass":true,"reason":"Matches evidence"}'

    def post(self, path, status=200, **data):
        r = self.client.post("/v1/assistant/jobs/"+path, json=data,
                             headers={"Authorization": "Bearer test"})
        self.assertEqual(r.status_code, status, r.text)
        return r.json()

    def command(self, job, action, status=200):
        return self.post("control", status, id=job["id"], version=job["version"], action=action)

    def tick(self):
        return asyncio.run(jobs.tick())

    def due(self):
        with jobs.db() as c:
            c.execute("UPDATE assistant_jobs SET due=0")

    def test_research_to_storage(self):
        jobs.memory.remember("Prefer solar energy")
        p = jobs.projects.add_project({"name": "Roof"})
        ctx = self.post("context", **self.spec)
        self.assertEqual(ctx["facts"], ["Prefer solar energy"])
        source = dict(url="https://example.org", title="Solar", excerpt="Evidence")
        draft = "Supported https://example.org"
        with patch.object(jobs.work, "model", side_effect=[
                '{"roles":["Research"],"queries":["solar"]}', "Bad https://fake.org",
                draft, self.pass_review]) as model, patch.object(
                jobs.work.websearch, "retrieve", return_value=[source]) as search:
            job = self.post("create", **self.spec, web=True, level=2, context=ctx["facts"][0], project=p["id"])[0]
            self.assertFalse(self.tick())
            self.command(job, "Resume", 409)
            self.command(job, "Approve")
            self.command(job, "Approve", 409)
            for _ in range(5):
                self.assertTrue(self.tick())
            self.assertFalse(self.tick())
            search.assert_awaited_once_with("solar")
            self.assertIn("Prefer solar energy", model.await_args_list[1].args[0])
        job = self.post("list")[0]
        self.assertEqual(job["state"], "Complete")
        self.assertEqual(job["results"][-2], draft)
        self.assertNotIn(draft, jobs.memory.all_facts())
        job = self.command(job, "Remember")[0]
        self.assertIn(draft, jobs.memory.all_facts())
        job = self.command(job, "Append")[0]
        self.command(job, "Append", 409)
        self.assertEqual(jobs.projects.get_project(p["id"])["notes"].strip(), draft)

    def test_schedule(self):
        job = self.post("create", **self.spec, level=3)[0]
        self.command(job, "Approve")
        with patch.object(jobs.work, "model", side_effect=["draft", self.pass_review]*3):
            for _ in range(3):
                self.due()
                self.tick()
                self.tick()
                self.assertFalse(self.tick())
        job = self.post("list")[0]
        self.assertEqual(job["state"], "Complete")
        self.assertEqual(len(job["history"]), 2)
        self.assertIn("unchanged", job["comparison"])

    def test_worker_reclaims_expired_lease_and_rejects_bad_reviews(self):
        self.post("create", **self.spec, level=2)
        jobs.claim()
        self.due()

        async def exercise():
            task = asyncio.create_task(jobs.worker())
            try:
                for _ in range(100):
                    await asyncio.sleep(.01)
                    if jobs.listing()[0]["state"] == "Interrupted":
                        return
                self.fail("Worker did not stop after repeated rejection")
            finally:
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)

        with patch.object(jobs.work, "model", side_effect=[
                "draft", '{"pass":false,"reason":"Incomplete"}',
                "revised", '{"pass":false,"reason":"Still incomplete"}']):
            asyncio.run(exercise())
        job = self.post("list")[0]
        self.assertEqual(job["error"], "Still incomplete")
        self.command(job, "Append", 409)

    def test_lease_pause_cancel(self):
        self.post("create", **self.spec, level=2)
        leased = jobs.claim()
        self.assertIsNone(jobs.claim())
        job = self.command(leased, "Pause")[0]
        with jobs.db() as c, self.assertRaises(jobs.HTTPException):
            jobs.save(c, leased, "Complete")
        job = self.command(job, "Resume")[0]
        job = self.command(job, "Cancel")[0]
        self.assertFalse(self.tick())
        self.assertEqual(self.command(job, "Delete"), [])

    def test_failure(self):
        self.post("create", **self.spec, level=2)
        with patch.object(jobs.work, "model", side_effect=TimeoutError):
            for _ in range(3):
                self.due()
                self.assertTrue(self.tick())
        job = self.post("list")[0]
        self.assertEqual(job["state"], "Interrupted")
        self.command(job, "Remember", 409)

    def test_auth(self):
        self.assertEqual(self.client.post("/v1/assistant/jobs/list").status_code, 401)

    def test_movie_clarification(self):
        with patch.object(jobs.work, "model") as model:
            result = self.post("create", 422, **dict(self.spec, text="I want to watch a movie tonight"))
            self.assertIn("city", result["detail"])
            spec = dict(self.spec, text="Movie tonight in Chennai on 2027-01-01")
            self.assertIn("public web", self.post("create", 422, **spec)["detail"])
            job = self.post("create", **spec, web=True)[0]
            self.assertEqual(job["steps"][0]["query"], "Chennai cinema movie showtimes 2027-01-01")
            self.assertEqual(job["steps"][1]["role"], "Planning")
            model.assert_not_called()

    def test_movie_rejects_vacations_and_wrong_dates(self):
        travel = dict(title="Summer trips", body="Here are our top summer travel destinations around the world.",
                      href="https://travel.example")
        stale = dict(title="Chennai cinema showtimes", body="Example Film at Test Cinema 2026-01-01 19:30",
                     href="https://cinema.example")
        spec = dict(self.spec, text="Movie night; City: Chennai; Date: 2027-01-01", web=True)
        job = self.post("create", **spec)[0]
        self.command(job, "Approve")
        with patch("app.services.context_dev.search_rows", return_value=[travel]), patch.object(
                jobs.work.websearch, "_article", return_value=[]), patch.object(
                jobs.work.websearch, "_results", return_value=[stale]):
            self.tick()
        job = self.post("list")[0]
        self.assertEqual(job["state"], "Interrupted")
        self.assertIn("No dated cinema listings", job["error"])
        self.assertFalse(job["results"])

    def test_movie_times_match_cited_source(self):
        from datetime import date
        evidence = "Chennai cinema showtimes\nhttps://cinema.example\nTest Cinema, 1 Jan 2027 19:30"
        draft = "Chennai Test Cinema 2027-01-01 19:30 https://cinema.example"
        for text, expected in [(draft, True), (draft.replace("19:30", "20:00"), False),
                               ("Check showtimes early https://cinema.example", False)]:
            self.assertEqual(jobs.cinema.supports(text, evidence, "Chennai", date(2027, 1, 1)), expected)
        self.assertFalse(jobs.cinema.requested("Explain the history of cinema"))
        self.assertFalse(jobs.cinema.requested("Watch a movie at home tonight"))

    def test_casual_movie_request_uses_phone_context_and_excludes_elapsed_shows(self):
        spec = dict(self.spec, text="plan to go a movie", mode="Auto", level=2, web=True)
        self.post("create", 422, **spec)
        visit = dict(city="Chennai", day="2027-01-01", localTime="2027-01-01T18:50")
        job = self.post("create", **spec, outing=visit)[0]
        self.assertEqual(job["state"], "Running")
        self.assertEqual(len(job["steps"][0]["query"].splitlines()), 3)
        shows = [dict(title="Chennai cinema showtimes", url="https://example.org/"+hour,
                      excerpt="North Star at Test Cinema on 1 Jan 2027 "+hour+":30") for hour in ("14", "20")]
        with patch.object(jobs.work.websearch, "retrieve", return_value=shows) as lookup:
            self.tick()
            self.assertEqual(lookup.await_count, 3)
        evidence = self.post("list")[0]["results"][0]
        self.assertIn("20:30", evidence)
        self.assertNotIn("14:30", evidence)
        self.assertEqual(self.post("create", **dict(spec, level=1), outing=visit)[0]["state"], "Awaiting approval")

    def test_automatic_discovery_still_requires_public_query_approval(self):
        with patch.object(jobs.work, "model", return_value='{"roles":["Research"],"queries":["latest news"],"needs_web":true}'):
            job = self.post("create", **dict(self.spec, mode="Auto", discover=True, level=2))[0]
            self.assertTrue(job["spec"]["web"])
            self.assertEqual(job["state"], "Awaiting approval")
            self.assertFalse(self.tick())
