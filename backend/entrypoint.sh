#!/bin/sh
set -e
# cron runs as root and drops to the `shams` user per the crontab line.
cron
# First fill of the cache, in the background so /health answers at once.
su shams -s /bin/sh -c "cd /app/backend && SHAMS_DATA=$SHAMS_DATA SHAMS_DB=$SHAMS_DB python -m shams_api.refresh" &
cd /app/backend
exec su shams -s /bin/sh -c "exec uvicorn --factory shams_api.main:create_app --host 0.0.0.0 --port 8000 --proxy-headers"
