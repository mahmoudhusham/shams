"""HTTP API: /health and /contribute only.

Privacy: no IP address is stored or logged. Run uvicorn with
--no-access-log and without --proxy-headers (see Dockerfile); this app logs
no request data of its own.
"""

from __future__ import annotations

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Response
from pydantic import ValidationError

from .config import Settings
from .db import Store
from .schema import Contribution

log = logging.getLogger("shams.api")


def create_app(settings: Settings | None = None, store: Store | None = None) -> FastAPI:
    s = settings or Settings.from_env()
    st = store or Store(s.database_url)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        st.create_tables()
        yield

    app = FastAPI(
        title="Shams API",
        version="2.0.0",
        description="Opt-in anonymous battery-test summaries. No IP addresses are stored.",
        lifespan=lifespan,
        docs_url=None,
        redoc_url=None,
    )

    @app.get("/health")
    def health(response: Response) -> dict:
        ok = st.ping()
        if not ok:
            response.status_code = 503
        return {"status": "ok" if ok else "database unreachable", "database": ok}

    @app.post("/contribute", status_code=201)
    def contribute(body: dict) -> dict:
        try:
            c = Contribution.model_validate(body)
            c.check_against(s.data_dir)
        except (ValidationError, ValueError) as e:
            # Never echo or log the body.
            raise HTTPException(422, "payload not allowed") from e
        status = st.add(c)
        log.info("contribution stored (%s)", status)
        return {"status": status}

    return app
