"""A small task API. Kept simple on purpose: the DevOps around it is the project."""

import os
from itertools import count

from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, Field

from app.metrics import add_metrics


class TaskIn(BaseModel):
    title: str = Field(min_length=1, max_length=100)


class Task(TaskIn):
    id: int
    done: bool = False


def create_app() -> FastAPI:
    app = FastAPI(title="Task API")
    add_metrics(app)

    # In-memory storage: tasks are lost when the app restarts.
    tasks: dict[int, Task] = {}
    ids = count(1)

    @app.get("/health")
    async def health() -> dict[str, str]:
        return {"status": "ok", "version": os.getenv("APP_VERSION", "dev")}

    @app.get("/tasks")
    async def list_tasks() -> list[Task]:
        return list(tasks.values())

    @app.post("/tasks", status_code=201)
    async def create_task(body: TaskIn) -> Task:
        task = Task(id=next(ids), title=body.title)
        tasks[task.id] = task
        return task

    @app.post("/tasks/{task_id}/complete")
    async def complete_task(task_id: int) -> Task:
        if task_id not in tasks:
            raise HTTPException(status_code=404, detail="Task not found")
        tasks[task_id].done = True
        return tasks[task_id]

    return app


app = create_app()
