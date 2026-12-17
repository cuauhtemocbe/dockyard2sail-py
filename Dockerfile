FROM python:3.14.10-slim-trixie@sha256:f57c4c23b985d95deea5bc5249e2f9c8a512b4cc9d5d3fd31900cbd2f5f0a604 AS builder

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    POETRY_VERSION=1.8.4 \
    POETRY_HOME=/opt/poetry \
    POETRY_VIRTUALENVS_CREATE=true \
    POETRY_VIRTUALENVS_IN_PROJECT=true

RUN pip install --no-cache-dir --upgrade pip==26.3 && \
    pip install --no-cache-dir poetry==$POETRY_VERSION

WORKDIR /app

COPY pyproject.toml poetry.lock* ./
# pip is not needed at runtime. Its vendored pkg_resources (setuptools 70.3.0,
# listed in pip/_vendor/bom.cdx.json) trips CVE-2025-47273 in Trivy and no pip
# release ships a fixed one (26.3.1 still lists 70.3.0), so drop pip from the
# venv that gets copied into the final image.
RUN poetry install --no-interaction --no-ansi --only main --no-root && \
    /app/.venv/bin/python -m pip uninstall -y pip

FROM python:3.14.10-slim-trixie@sha256:f57c4c23b985d95deea5bc5249e2f9c8a512b4cc9d5d3fd31900cbd2f5f0a604

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONPATH=/app/src \
    PATH=/app/.venv/bin:$PATH

# zlib1g 1.3.1-1+deb13u1 fixes CVE-2026-76844 and CVE-2026-85091; libzstd1
# 1.5.7+dfsg-1+deb13u1 fixes CVE-2026-124851; openssl 3.5.10-1~deb13u1 fixes
# CVE-2026-107494 and CVE-2026-124709; libc6/libc-bin 2.41-12+deb13u6 fix
# CVE-2026-136270; login.defs/passwd (shadow-utils) 1:4.17.5-0+deb13u1 fix
# CVE-2026-150246. The pinned base image predates them; remove this layer once
# the digest above ships the fixes.
RUN apt-get update && \
    apt-get install -y --no-install-recommends --only-upgrade zlib1g libzstd1 libssl3t64 openssl openssl-provider-legacy libc6 libc-bin login.defs passwd && \
    rm -rf /var/lib/apt/lists/*

# Same reason as the builder stage: drop the base image's pip (and its
# vendored setuptools 70.3.0) instead of upgrading it.
RUN python -m pip uninstall -y pip && \
    addgroup --system appgroup && adduser --system --ingroup appgroup appuser

WORKDIR /app

COPY --from=builder /app/.venv /app/.venv
COPY src/ ./src/
RUN chown -R appuser:appgroup /app
USER appuser

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import os, urllib.request; urllib.request.urlopen('http://localhost:' + os.environ.get('PORT', '8000') + '/health')" || exit 1

CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
