import unittest
from unittest.mock import patch
from fastapi.testclient import TestClient
from app.main import app
from app.config import settings
from app.services.nlu import work


class WorkTests(unittest.TestCase):
    def setUp(self):
        token = patch.object(settings, 'device_token', 'test')
        token.start()
        self.addCleanup(token.stop)
        self.client = TestClient(app)
        self.addCleanup(self.client.close)
        self.spec = dict(text='Compare storage engines', mode='Auto', depth='Deep', web=True)

    def post(self, path, **extra):
        return self.client.post('/v1/assistant/' + path, json={**self.spec, **extra},
                                headers={'Authorization': 'Bearer test'})

    def test_auth(self):
        self.assertEqual(self.client.post('/v1/assistant/plan', json=self.spec).status_code, 401)

    def test_team(self):
        with patch.object(work, 'model', return_value='{"roles":["Engineering","Security","Send"],"queries":["a","a","b"]}'), patch.object(work.websearch,'retrieve') as search:
            steps = self.post('plan').json()
            search.assert_not_called()
            self.assertEqual([s['role'] for s in steps], ['Search','Search','Engineering','Security','Review','Report'])

    def test_block(self):
        with patch.object(work.websearch,'retrieve') as search:
            for role in ['Send','Search']:
                self.assertEqual(self.post('step', role=role, web=False, query='a').status_code,422)
            search.assert_not_called()

    def test_evidence(self):
        with patch.object(work.websearch,'retrieve',return_value=[]) as search:
            self.assertEqual(self.post('step',role='Search',query='a').status_code,503)
            search.return_value=[dict(title='Source',url='https://example.org',excerpt='Test excerpt')]
            self.assertIn('https://example.org',self.post('step', role='Search',query='a').json()['result'])

    def test_model_failure(self):
        with patch.object(work.hybrid,'generate',return_value=('', 'missing_key')):
            self.assertEqual(self.post('step',role='Report').status_code,503)
