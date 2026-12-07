"""Deep QA regression suite: BIGINT bounds, LIKE escaping, payload limits, and runtime guards."""

from __future__ import annotations

from contextlib import contextmanager

import pytest

from app.api.routes import system, transactions
from app.models import Notification
from scripts import seed
from tests.conftest import requires_postgres

HUGE_ID = 99_999_999_999_999_999_999_999


def test_notification_link_derives_legacy_targets_without_losing_explicit_link():
    assert (
        transactions._notification_link(
            Notification(type="MATCH_FOUND", payload={"link": "/custom/1", "wantedId": 3001})
        )
        == "/custom/1"
    )
    assert (
        transactions._notification_link(
            Notification(type="MATCH_FOUND", payload={"wantedId": 3001})
        )
        == "/wanted/3001/matches"
    )
    assert (
        transactions._notification_link(
            Notification(type="REVIEW_REQUEST", payload={"orderId": 6001})
        )
        == "/orders/6001/review"
    )
    assert (
        transactions._notification_link(
            Notification(type="ORDER_STATUS_CHANGED", payload={"orderId": 6002})
        )
        == "/orders/6002"
    )
    assert transactions._notification_link(Notification(type="MESSAGE", payload={})) == "/orders"


def test_check_redis_closes_client_context_and_sets_connect_timeout(monkeypatch):
    events = []

    class FakeRedis:
        def __enter__(self):
            events.append("enter")
            return self

        def __exit__(self, *exc):
            events.append("exit")

        def ping(self):
            events.append("ping")
            return True

    def fake_from_url(url, **kwargs):
        assert "socket_connect_timeout" in kwargs and "socket_timeout" in kwargs
        return FakeRedis()

    monkeypatch.setattr(system.Redis, "from_url", staticmethod(fake_from_url))
    assert system.check_redis() is True
    assert events == ["enter", "ping", "exit"]


def test_seed_skip_media_flag_skips_minio_upload(monkeypatch):
    calls = []

    class Session:
        def scalar(self, statement):
            return None

    @contextmanager
    def scope():
        yield Session()

    monkeypatch.setattr(seed, "session_scope", scope)
    monkeypatch.setattr(seed, "run_seed", lambda *args: calls.append("seed"))
    monkeypatch.setattr(seed, "seed_images", lambda *args: calls.append("images"))
    monkeypatch.setattr(seed, "snapshot_counts", lambda *args: {})
    monkeypatch.setattr("sys.argv", ["seed.py", "--if-empty", "--skip-media"])
    assert seed.main() == 0
    assert calls == ["seed"]


@requires_postgres
@pytest.mark.integration
def test_oversized_ids_and_page_offsets_never_return_5xx(client):
    from tests.test_account_appeals import admin
    from tests.test_auth import account, headers
    from tests.test_transaction_api import key_headers, product

    student = account(client)
    other = account(client)
    operator = admin(client)
    item = product(client, student)
    session = client.post(
        "/chat/sessions", headers=headers(other), json={"productId": item["id"]}
    ).json()["data"]

    not_found_calls = [
        client.put(f"/favorites/{HUGE_ID}", headers=headers(student)),
        client.patch(
            f"/admin/users/{HUGE_ID}/status",
            headers=headers(operator),
            json={"status": "DISABLED", "reason": "boundary check"},
        ),
        client.post(f"/notifications/{HUGE_ID}/read", headers=headers(student)),
        client.get(f"/users/{HUGE_ID}/trust"),
        client.get(f"/admin/users/{HUGE_ID}/risk-clues", headers=headers(operator)),
        client.get(f"/chat/messages/{HUGE_ID}/image", headers=headers(student)),
        client.get(f"/admin/reports/{HUGE_ID}/evidence/0", headers=headers(operator)),
        client.get(f"/account/decisions/{HUGE_ID}", headers=headers(student)),
        client.get(f"/account/appeals/{HUGE_ID}/evidence/0", headers=headers(student)),
        client.get(f"/admin/appeals/{HUGE_ID}", headers=headers(operator)),
        client.post(
            f"/admin/users/{HUGE_ID}/decisions",
            headers=key_headers(operator),
            json={
                "action": "WARNING",
                "reason": "boundary check",
                "facts": "boundary facts",
                "basis": "boundary basis",
                "occurredAt": "2026-10-01T00:00:00Z",
            },
        ),
    ]
    for resp in not_found_calls:
        assert resp.status_code == 404, (resp.request.url, resp.status_code, resp.text)

    assert client.delete(f"/favorites/{HUGE_ID}", headers=headers(student)).status_code == 204

    validation_calls = [
        client.get(
            f"/chat/sessions/{session['id']}/messages",
            headers=headers(other),
            params={"afterId": HUGE_ID},
        ),
        client.get(
            f"/chat/sessions/{session['id']}/messages",
            headers=headers(other),
            params={"beforeId": HUGE_ID},
        ),
        client.get("/products", params={"page": HUGE_ID}),
        client.get("/wanted", params={"page": HUGE_ID}),
        client.get("/admin/users", headers=headers(operator), params={"page": HUGE_ID}),
        client.post(
            "/price-advice",
            headers=headers(student),
            json={
                "category": "BOOKS",
                "condition": "GOOD",
                "description": "A" * 3001,
                "originalPrice": 50,
            },
        ),
    ]
    for resp in validation_calls:
        assert resp.status_code == 422, (resp.request.url, resp.status_code, resp.text)


@requires_postgres
@pytest.mark.integration
def test_like_escape_and_case_insensitive_json_content_type(client):
    from tests.test_auth import account
    from tests.test_transaction_api import product

    seller = account(client)
    created = product(client, seller)

    for pattern in (r"\%", "\\", "%", "_"):
        resp = client.get("/products", params={"query": pattern})
        assert resp.status_code == 200, (pattern, resp.text)
        ids = [item["id"] for item in resp.json()["data"]["items"]]
        assert created["id"] not in ids

    login_resp = client.post(
        "/auth/login",
        headers={"Content-Type": "Application/JSON; charset=utf-8"},
        content='{"email":"nonexistent@example.com","password":"wrong"}',
    )
    assert login_resp.status_code == 401
    assert login_resp.json()["code"] == "AUTH_INVALID_CREDENTIALS"
