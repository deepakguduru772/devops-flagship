"""Where tasks are kept: in memory by default, or in Redis so several copies can share them."""

import os
from itertools import count

from pydantic import BaseModel, Field
from redis import Redis


class TaskIn(BaseModel):
    title: str = Field(min_length=1, max_length=100)


class Task(TaskIn):
    id: int
    done: bool = False


class MemoryTasks:
    """Tasks are lost when the app restarts, and each copy of the app has its own."""

    def __init__(self) -> None:
        self._tasks: dict[int, Task] = {}
        self._ids = count(1)

    def ping(self) -> None:
        pass

    def list(self) -> list[Task]:
        return [*self._tasks.values()]

    def add(self, title: str) -> Task:
        task = Task(id=next(self._ids), title=title)
        self._tasks[task.id] = task
        return task

    def complete(self, task_id: int) -> Task | None:
        task = self._tasks.get(task_id)
        if task:
            task.done = True
        return task

    def remove_done(self) -> int:
        done = [task.id for task in self.list() if task.done]
        for task_id in done:
            del self._tasks[task_id]
        return len(done)


class RedisTasks:
    """Titles are in the hash "tasks". The IDs of completed tasks are in the set "tasks:done"."""

    def __init__(self, redis: Redis) -> None:
        self._redis = redis

    def ping(self) -> None:
        self._redis.ping()

    def list(self) -> list[Task]:
        with self._redis.pipeline() as pipe:
            titles, done = pipe.hgetall("tasks").smembers("tasks:done").execute()
        return [
            Task(id=int(task_id), title=titles[task_id], done=task_id in done)
            for task_id in sorted(titles, key=int)
        ]

    def add(self, title: str) -> Task:
        # INCR never gives two copies of the app the same number.
        task = Task(id=self._redis.incr("tasks:last-id"), title=title)
        self._redis.hset("tasks", str(task.id), title)
        return task

    def complete(self, task_id: int) -> Task | None:
        title = self._redis.hget("tasks", str(task_id))
        if title is None:
            return None
        self._redis.sadd("tasks:done", str(task_id))
        return Task(id=task_id, title=title, done=True)

    def remove_done(self) -> int:
        done = self._redis.smembers("tasks:done")
        if not done:
            return 0
        with self._redis.pipeline() as pipe:
            removed, _ = pipe.hdel("tasks", *done).srem("tasks:done", *done).execute()
        return removed


Tasks = MemoryTasks | RedisTasks


def tasks_from_env() -> Tasks:
    url = os.getenv("REDIS_URL")
    if not url:
        return MemoryTasks()
    return RedisTasks(
        Redis.from_url(
            url, decode_responses=True, socket_connect_timeout=2, socket_timeout=2
        )
    )
