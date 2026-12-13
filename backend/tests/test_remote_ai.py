import base64
import json

import httpx
import pytest
from fastapi.testclient import TestClient

from app.remote_ai import app

question = dict(kind="Essay", prompt="Explain inertia.", marks=3, answer="Resistance to change in motion",
                rubric=[dict(label="Definition", points=2), dict(label="Example", points=1)])
body = {"question": question, "images": [base64.b64encode(b"\xff\xd8\xffmock").decode()]}


@pytest.fixture
def client(monkeypatch):
    for setting in ("MODEL", "URL", "KEY"):
        monkeypatch.delenv("SMARTGRADE_GRADE_" + setting, raising=False)
    monkeypatch.setenv("SMARTGRADE_TOKEN", "test-token")
    monkeypatch.setenv("SMARTGRADE_AI_KEY", "fake")
    monkeypatch.setenv("SMARTGRADE_AI_URL", "https://example.invalid/chat/completions")
    monkeypatch.setenv("SMARTGRADE_MODEL", "test-model")
    return TestClient(app, headers={"Authorization": "Bearer test-token"})


def mock_reply(monkeypatch, response):
    async def post(self, url, *, headers, json):
        assert headers["Authorization"] == "Bearer fake"
        assert json["model"] == "test-model"
        return httpx.Response(200, request=httpx.Request("POST", url),
                              json={"choices": [{"message": {"content": response}}]})
    monkeypatch.setattr(httpx.AsyncClient, "post", post)


def test_draft(client, monkeypatch):
    mock_reply(monkeypatch, json.dumps(question))
    result = client.post("/draft", json=dict(subject="Physics", instructions="Inertia"))
    assert result.status_code == 200 and result.json()["marks"] == 3


def test_grade_requires_auth_and_rejects_identity(client):
    assert client.post("/grade", json=body, headers={"Authorization": "Bearer bad"}).status_code == 401
    assert client.post("/grade", json=dict(body, student="007")).status_code == 422
    assert client.post("/grade", json=dict(body, question=dict(question, marks=5))).status_code == 422


@pytest.mark.parametrize("points,expected", [([1.5, 1], 200), ([3, 0], 502), ([1], 502), ([-1, 1], 502)])
def test_grade(client, monkeypatch, points, expected):
    mock_reply(monkeypatch, json.dumps(dict(transcript="Hard to read", explanation="Partial definition",
                                            estimated=True, points=points)))
    result = client.post("/grade", json=body)
    assert result.status_code == expected
    if expected == 200:
        assert result.json()["score"] == 2.5
        assert result.json()["estimated"] is True


def test_bad_provider_response_and_missing_config(client, monkeypatch):
    mock_reply(monkeypatch, "invalid")
    assert client.post("/grade", json=body).status_code == 502
    monkeypatch.delenv("SMARTGRADE_AI_KEY")
    assert client.post("/grade", json=body).status_code == 503


def test_separate_grading_adapter(client, monkeypatch):
    monkeypatch.setenv("SMARTGRADE_GRADE_MODEL", "school-v1")
    assert client.post("/grade", json=body).status_code == 503
    monkeypatch.setenv("SMARTGRADE_GRADE_URL", "https://grades.invalid/v1/chat/completions")
    monkeypatch.setenv("SMARTGRADE_GRADE_KEY", "grade-key")

    async def post(self, url, *, headers, json):
        assert url == "https://grades.invalid/v1/chat/completions"
        assert headers["Authorization"] == "Bearer grade-key"
        assert json["model"] == "school-v1"
        return httpx.Response(200, request=httpx.Request("POST", url),
                              json={"choices": [{"message": {"content": reply}}]})

    reply = json.dumps(dict(transcript="Force", points=[0, 0], explanation="Incorrect", estimated=False))
    monkeypatch.setattr(httpx.AsyncClient, "post", post)
    assert client.post("/grade", json=body).json()["model"] == "school-v1"
    mock_reply(monkeypatch, json.dumps(question))
    assert client.post("/draft", json=dict(subject="Physics", instructions="Inertia")).status_code == 200
