"""Entrypoint: `python -m analytics.main`."""

import logging

import uvicorn

from analytics.api import create_app
from analytics.config import Settings
from analytics.telemetry import TraceContextFilter


def main() -> None:
    settings = Settings()
    logging.basicConfig(
        level=settings.log_level.upper(),
        format=(
            '{"time":"%(asctime)s","level":"%(levelname)s","logger":"%(name)s",'
            '"trace_id":"%(trace_id)s","span_id":"%(span_id)s","msg":"%(message)s"}'
        ),
    )
    for handler in logging.getLogger().handlers:
        handler.addFilter(TraceContextFilter())
    uvicorn.run(
        create_app(settings),
        host="0.0.0.0",  # noqa: S104 - container workload, bound behind a Service
        port=settings.port,
        log_level=settings.log_level,
        timeout_graceful_shutdown=15,
    )


if __name__ == "__main__":
    main()
