"""HTTP API: /health, /contribute, and the installer-code purchase
endpoints (/buy, /stripe/webhook; see payments.py).

Privacy: no IP address is stored or logged. Run uvicorn with
--no-access-log and without --proxy-headers (see Dockerfile); this app logs
no request data of its own.
"""

from __future__ import annotations

import hmac
import logging
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI, Header, HTTPException, Request, Response
from pydantic import BaseModel, Field, ValidationError

from .config import Settings
from .db import Store, utcnow
from .payments import Payments, new_order_id, new_token, token_hash, verify_webhook
from .schema import Contribution


class BuyRequest(BaseModel):
    model_config = {"extra": "forbid"}
    plan: str = Field(min_length=1, max_length=20)
    name: str = Field(min_length=1, max_length=60)


log = logging.getLogger("shams.api")


def create_app(
    settings: Settings | None = None, store: Store | None = None, payments: Payments | None = None
) -> FastAPI:
    s = settings or Settings.from_env()
    st = store or Store(s.database_url)
    pay = payments or Payments(s.pay)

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

    # ------------------------------------------------------- installer codes

    def _deliver(order: dict) -> dict:
        if order["code"] is None:
            plan = pay.plan(order["plan_id"])
            if plan is None:  # plan removed after the order: keep the paid duration
                from .payments import Plan

                plan = Plan(order["plan_id"], "", order["plan_days"], order["amount"], order["currency"])
            code, expires = pay.code_for(order["report_name"], plan, utcnow().date())
            order = st.mark_paid(order["id"], code, expires, utcnow())
            log.info("installer code issued")
        return {"status": "paid", "code": order["code"], "expires": order["expires"].isoformat()}

    @app.get("/buy/plans")
    def plans() -> dict:
        reason = pay.closed_reason()
        return {
            "open": reason is None,
            "reason": reason,
            "plans": [p.public() for p in pay.plans] if reason is None else [],
        }

    @app.post("/buy", status_code=201)
    def buy(body: BuyRequest) -> dict:
        reason = pay.closed_reason()
        if reason:
            raise HTTPException(503, reason)
        plan = pay.plan(body.plan)
        name = body.name.strip()
        if plan is None or not name:
            raise HTTPException(422, "unknown plan or empty name")
        order_id, token = new_order_id(), new_token()
        st.create_order(
            {
                "id": order_id,
                "token_sha256": token_hash(token),
                "created_at": utcnow(),
                "plan_id": plan.id,
                "plan_days": plan.days,
                "amount": plan.amount,
                "currency": plan.currency,
                "report_name": name,
                "livemode": pay.live,
            }
        )
        try:
            session = pay.stripe.create_session(order_id, plan, s.pay.site_url)
        except httpx.HTTPError as e:
            log.warning("stripe checkout session failed")
            raise HTTPException(502, "payment provider unavailable") from e
        st.set_session(order_id, session["id"])
        return {"order": order_id, "token": token, "url": session["url"]}

    @app.get("/buy/{order_id}")
    def order_status(order_id: str, x_order_token: str = Header(default="")) -> dict:
        order = st.order(order_id) if len(order_id) <= 40 else None
        if order is None or not hmac.compare_digest(order["token_sha256"], token_hash(x_order_token)):
            raise HTTPException(404, "no such order")
        if order["code"] is not None:
            return _deliver(order)
        # Webhook missed or late: ask Stripe directly.
        if order["stripe_session"] and pay.stripe is not None:
            try:
                session = pay.stripe.get_session(order["stripe_session"])
            except httpx.HTTPError:
                return {"status": "pending"}
            if session.get("payment_status") == "paid":
                return _deliver(order)
        return {"status": "pending"}

    @app.post("/stripe/webhook")
    async def stripe_webhook(request: Request, stripe_signature: str = Header(default="")) -> dict:
        body = await request.body()
        try:
            event = verify_webhook(body, stripe_signature, s.pay.webhook_secret)
        except ValueError as e:
            raise HTTPException(400, "bad signature") from e
        if event.get("type") in ("checkout.session.completed", "checkout.session.async_payment_succeeded"):
            session = event["data"]["object"]
            order_id = (session.get("metadata") or {}).get("order") or session.get("client_reference_id")
            order = st.order(order_id) if order_id else None
            if order and order["stripe_session"] == session.get("id") and session.get("payment_status") == "paid":
                _deliver(order)
        return {"received": True}

    return app
