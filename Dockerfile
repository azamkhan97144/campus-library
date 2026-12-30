FROM python:3.13-slim

WORKDIR /srv
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    APP_ENV=production DATABASE_PATH=/data/library.db PORT=8000

# Dependencies first, so code changes reuse this cached layer.
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && useradd --system --create-home --uid 10001 library \
    && install -d -o library /data

COPY app ./app
COPY wsgi.py .

# Set by the pipelines and shown at /version and in the page footer.
ARG APP_VERSION=dev
ARG BUILT_BY=local
ENV APP_VERSION=$APP_VERSION BUILT_BY=$BUILT_BY

USER library
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
    CMD ["python", "-c", "import os,urllib.request as u; u.urlopen(f'http://127.0.0.1:{os.environ[\"PORT\"]}/health', timeout=4)"]

# --preload builds the app once, so all workers share one SECRET_KEY and one database setup.
CMD ["sh", "-c", "exec gunicorn --preload --workers 2 --bind 0.0.0.0:$PORT --access-logfile - wsgi:app"]
