import pytest
from fakeredis import FakeRedis, FakeServer
from fastapi.testclient import TestClient

from app.main import create_app
from app.storage import MemoryTasks, RedisTasks


def redis_tasks(server):
    return RedisTasks(FakeRedis(server=server, decode_responses=True))


# Every test that uses this runs twice, once for each kind of storage.
@pytest.fixture(params=["memory", "redis"])
def tasks(request):
    return MemoryTasks() if request.param == "memory" else redis_tasks(FakeServer())


@pytest.fixture
def client(tasks):
    # A new app per test, so tests never share data.
    return TestClient(create_app(tasks))


def test_health_reports_version(client, monkeypatch):
    monkeypatch.setenv("APP_VERSION", "abc123")
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "version": "abc123"}


def test_create_then_list_task(client):
    created = client.post("/tasks", json={"title": "Learn Docker"})
    assert created.status_code == 201
    assert created.json() == {"id": 1, "title": "Learn Docker", "done": False}
    assert client.get("/tasks").json() == [created.json()]


def test_complete_task(client):
    task_id = client.post("/tasks", json={"title": "Write tests"}).json()["id"]
    response = client.post(f"/tasks/{task_id}/complete")
    assert response.status_code == 200
    assert client.get("/tasks").json()[0]["done"] is True


def test_complete_missing_task_returns_404(client):
    assert client.post("/tasks/999/complete").status_code == 404


def test_empty_title_is_rejected(client):
    assert client.post("/tasks", json={"title": ""}).status_code == 422


def test_long_title_is_rejected(client):
    assert client.post("/tasks", json={"title": "a" * 101}).status_code == 422


def test_metrics_count_requests_by_route(client):
    task_id = client.post("/tasks", json={"title": "Watch metrics"}).json()["id"]
    client.post(f"/tasks/{task_id}/complete")
    client.get("/does-not-exist")

    metrics = client.get("/metrics").text
    route = 'method="POST",path="/tasks/{task_id}/complete"'
    assert f'http_requests_total{{{route},status="200"}} 1.0' in metrics
    assert f"http_request_duration_seconds_count{{{route}}} 1.0" in metrics
    assert 'path="unmatched",status="404"' in metrics


def test_metrics_count_crashes_as_500():
    app = create_app()

    @app.get("/crash")
    async def crash():
        raise RuntimeError("broken on purpose")

    client = TestClient(app, raise_server_exceptions=False)
    assert client.get("/crash").status_code == 500
    assert 'path="/crash",status="500"} 1.0' in client.get("/metrics").text


def test_cleanup_removes_only_completed_tasks(client, tasks):
    for title in ("Finished", "Still open"):
        client.post("/tasks", json={"title": title})
    client.post("/tasks/1/complete")

    assert tasks.remove_done() == 1
    assert tasks.remove_done() == 0
    assert [task["title"] for task in client.get("/tasks").json()] == ["Still open"]


def test_two_copies_of_the_app_share_tasks_in_redis():
    server = FakeServer()
    first, second = (TestClient(create_app(redis_tasks(server))) for _ in range(2))

    first.post("/tasks", json={"title": "From the first"})
    second.post("/tasks", json={"title": "From the second"})
    second.post("/tasks/1/complete")

    assert first.get("/tasks").json() == [
        {"id": 1, "title": "From the first", "done": True},
        {"id": 2, "title": "From the second", "done": False},
    ]


def test_not_ready_but_still_healthy_without_redis():
    server = FakeServer()
    client = TestClient(create_app(redis_tasks(server)))
    assert client.get("/ready").status_code == 200

    server.connected = False
    assert client.get("/ready").status_code == 503
    assert client.get("/health").status_code == 200
