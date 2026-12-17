# Build from the repository root (the image bundles the allowlist and areas):
#   docker build -f backend/Dockerfile -t shams-api .
# Runs on Render's free web service; DATABASE_URL = Neon Postgres.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    SHAMS_DATA=/app/data \
    PORT=8000

RUN useradd --system --home /app shams
WORKDIR /app
COPY backend/requirements.txt backend/requirements.txt
RUN pip install --no-cache-dir -r backend/requirements.txt

COPY data/areas.csv data/share_allowlist.json data/
COPY backend/shams_api backend/shams_api

USER shams
WORKDIR /app/backend
EXPOSE 8000
# Privacy: no access log (it would record client IPs), no proxy headers.
CMD ["sh", "-c", "exec uvicorn --factory shams_api.main:create_app --host 0.0.0.0 --port ${PORT} --no-access-log"]
