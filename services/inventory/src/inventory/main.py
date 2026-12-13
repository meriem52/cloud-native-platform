"""Entrypoint: `python -m inventory.main`."""

import uvicorn

from inventory.api import create_app
from inventory.config import Settings


def main() -> None:
    settings = Settings()
    uvicorn.run(
        create_app(settings),
        host="0.0.0.0",  # noqa: S104 - container workload, bound behind a Service
        port=settings.port,
        log_level=settings.log_level,
        timeout_graceful_shutdown=15,
    )


if __name__ == "__main__":
    main()
