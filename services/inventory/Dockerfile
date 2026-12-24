# syntax=docker/dockerfile:1.7
FROM python:3.12-slim AS build
ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_NO_CACHE_DIR=1
WORKDIR /src
RUN python -m venv /venv
COPY pyproject.toml ./
COPY src ./src
RUN /venv/bin/pip install .

FROM python:3.12-slim
LABEL org.opencontainers.image.source="https://github.com/meriem52/cloud-native-platform" \
      org.opencontainers.image.title="inventory" \
      org.opencontainers.image.licenses="MIT"
ARG VERSION=dev
ENV PATH="/venv/bin:$PATH" PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 INVENTORY_VERSION=${VERSION}
# Conventions sémantiques HTTP stables : http.server.request.duration en secondes, comme les services Go.
ENV OTEL_SEMCONV_STABILITY_OPT_IN=http
RUN groupadd --system --gid 10001 app && useradd --system --uid 10001 --gid app --no-create-home app
COPY --from=build /venv /venv
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["python", "-m", "inventory.main"]
