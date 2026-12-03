# Build from the repository root (the image bundles data/):
#   docker build -f backend/Dockerfile -t shams-api .
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    SHAMS_DATA=/app/data \
    SHAMS_DB=/var/lib/shams/shams.sqlite3 \
    TZ=Africa/Khartoum

RUN apt-get update \
 && apt-get install -y --no-install-recommends cron tzdata \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --home /app shams \
 && mkdir -p /var/lib/shams && chown shams /var/lib/shams

WORKDIR /app
COPY backend/requirements.txt backend/requirements.txt
RUN pip install --no-cache-dir -r backend/requirements.txt

COPY data/areas.csv data/areas.csv
COPY data/climatology data/climatology
COPY backend/shams_api backend/shams_api
COPY backend/crontab /etc/cron.d/shams
COPY backend/entrypoint.sh /entrypoint.sh
RUN chmod 0644 /etc/cron.d/shams && chmod +x /entrypoint.sh

EXPOSE 8000
VOLUME ["/var/lib/shams"]
HEALTHCHECK --interval=60s --timeout=5s CMD python -c "import urllib.request,sys; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=4); sys.exit(0)"
ENTRYPOINT ["/entrypoint.sh"]
