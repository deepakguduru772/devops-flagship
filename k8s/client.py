"""Sends requests to the API from inside the cluster. Used by test.sh."""

import json
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPException
from urllib.request import Request, urlopen

URL = "http://task-api"
FAILURES = (OSError, HTTPException)  # Refused, timed out, cut off, or an error status.


def call(method, path, body=None):
    data = json.dumps(body).encode() if body else None
    request = Request(
        URL + path, data, {"content-type": "application/json"}, method=method
    )
    with urlopen(request, timeout=5) as response:
        return json.load(response)


def hosts():
    """How many different copies answered 40 requests?"""
    return len({call("GET", "/ready")["host"] for _ in range(40)})


def add(title):
    return call("POST", "/tasks", {"title": title})["id"]


def complete(task_id):
    return call("POST", f"/tasks/{task_id}/complete")["done"]


def titles():
    return ",".join(task["title"] for task in call("GET", "/tasks"))


def version():
    return call("GET", "/health")["version"]


def watch(seconds):
    """Sends a steady stream of requests and counts the ones that fail."""
    end, sent, failed = time.time() + int(seconds), 0, 0
    while time.time() < end:
        sent += 1
        try:
            call("GET", "/tasks")
        except FAILURES as error:
            failed += 1
            print(f"request failed: {error}", file=sys.stderr)
        time.sleep(0.05)
    return f"{failed} of {sent} failed"


def load(seconds):
    """Keeps the API busy, so the autoscaler has a reason to add copies."""
    end = time.time() + int(seconds)

    def worker(_):
        while time.time() < end:
            try:
                call("GET", "/tasks")
            except FAILURES:
                time.sleep(0.1)

    with ThreadPoolExecutor(16) as pool:
        list(pool.map(worker, range(16)))


if __name__ == "__main__":
    command, *arguments = sys.argv[1:]
    print(globals()[command](*arguments))
