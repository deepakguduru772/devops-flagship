"""Counts and times every request, and shows the results to Prometheus on /metrics."""

from time import perf_counter

from fastapi import FastAPI, Request, Response
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Histogram,
    ProcessCollector,
    generate_latest,
)


def add_metrics(app: FastAPI) -> None:
    # Each app gets its own registry, so tests never share counts.
    registry = CollectorRegistry()
    ProcessCollector(registry=registry)  # Memory and CPU used by the API (Linux only).
    requests = Counter(
        "http_requests_total",
        "Requests handled",
        ["method", "path", "status"],
        registry=registry,
    )
    duration = Histogram(
        "http_request_duration_seconds",
        "Time taken to handle a request",
        ["method", "path"],
        registry=registry,
    )

    @app.middleware("http")
    async def record(request: Request, call_next):
        start = perf_counter()
        status = 500  # Used if the request crashes before there is a response.
        try:
            response = await call_next(request)
            status = response.status_code
            return response
        finally:
            # Use "/tasks/{task_id}/complete", not "/tasks/7/complete". Otherwise
            # every task would create a new set of metrics.
            route = request.scope.get("route")
            path = route.path if route else "unmatched"
            requests.labels(request.method, path, status).inc()
            duration.labels(request.method, path).observe(perf_counter() - start)

    @app.get("/metrics", include_in_schema=False)
    async def metrics() -> Response:
        return Response(generate_latest(registry), media_type=CONTENT_TYPE_LATEST)
