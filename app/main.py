"""A small task API. Kept simple on purpose: the DevOps around it is the project."""

import os
import socket

from fastapi import FastAPI, HTTPException
from redis import RedisError

from app.metrics import add_metrics
from app.storage import Task, TaskIn, Tasks, tasks_from_env


def create_app(tasks: Tasks | None = None) -> FastAPI:
    app = FastAPI(title="Task API")
    add_metrics(app)
    tasks = tasks or tasks_from_env()

    # "Is the app running?" It does not check Redis, because restarting the app
    # would not fix a problem there.
    @app.get("/health")
    async def health() -> dict[str, str]:
        return {"status": "ok", "version": os.getenv("APP_VERSION", "dev")}

    # "Can this copy handle requests right now?"
    @app.get("/ready")
    def ready() -> dict[str, str]:
        try:
            tasks.ping()
        except RedisError as error:
            raise HTTPException(
                status_code=503, detail="Storage is not available"
            ) from error
        return {"status": "ready", "host": socket.gethostname()}

    @app.get("/tasks")
    def list_tasks() -> list[Task]:
        return tasks.list()

    @app.post("/tasks", status_code=201)
    def create_task(body: TaskIn) -> Task:
        return tasks.add(body.title)

    @app.post("/tasks/{task_id}/complete")
    def complete_task(task_id: int) -> Task:
        task = tasks.complete(task_id)
        if task is None:
            raise HTTPException(status_code=404, detail="Task not found")
        return task

    return app


app = create_app()
