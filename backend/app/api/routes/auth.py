from datetime import timedelta
from typing import Annotated, Literal

from fastapi import APIRouter, Path, Query, Request, Response
from sqlalchemy import String, cast, func, or_, select
from sqlalchemy.exc import IntegrityError

from app.core.config import get_settings
from app.core.envelope import ok
from app.core.errors import BusinessError
from app.core.security import (
    dummy_hash,
    hash_password,
    issue_pair,
    password_hasher,
    token_digest,
    utcnow,
    verify_password,
)
from app.models import AuthSessionFamily, RefreshSession, User
from app.schemas.auth import (
    BrowserSessionRequest,
    LoginRequest,
    ProfileUpdate,
    RefreshRequest,
    RegisterRequest,
    UserStatusUpdate,
)
from app.services.appeal_access import disabled_error
from app.services.auth import (
    Actor,
    Db,
    administrator,
    audit,
    authenticate,
    bearer,
    browser_access,
    browser_origin,
    browser_session,
    cookie_options,
    login_failed,
    new_session,
    rate_limit,
    refresh_window,
    revoke_family,
)
from app.services.business import valid_id
from app.services.governance import read_audit
from app.services.moderation import record_decision, restore_account
from app.services.serializers import private_user, private_users, public_user
from app.services.storage import owned_keys

router = APIRouter(tags=["Auth"])


@router.post("/auth/register", status_code=201, operation_id="register")
def register(body: RegisterRequest, request: Request, response: Response, db: Db):
    rate_limit(request, "register")
    domain = body.email.rsplit("@", 1)[1]
    if domain not in {
        d.strip().lower() for d in get_settings().auth_registration_domains.split(",")
    }:
        raise BusinessError(422, "VALIDATION_ERROR", "Registration email domain is not allowed.")
    user = User(
        email=body.email,
        password_hash=hash_password(body.password),
        nickname=body.nickname,
        role="USER",
        status="ACTIVE",
        campus_email_verified=False,
        rating_avg=0,
        transaction_count=0,
    )
    try:
        db.add(user)
        db.flush()
        pair = new_session(db, user, request, response)
        audit(db, "registered", user.id)
        result = ok({**pair, "user": private_user(db, user)})
        db.commit()
    except IntegrityError:
        db.rollback()
        raise BusinessError(409, "EMAIL_ALREADY_REGISTERED", "Email already registered.") from None
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/auth/login", operation_id="login")
def login(body: LoginRequest, request: Request, response: Response, db: Db):
    rate_limit(request, "login", body.email)
    user = db.scalar(select(User).where(User.email == body.email).with_for_update())
    valid = verify_password(user.password_hash if user else dummy_hash, body.password)
    if not user or not valid:
        login_failed(body.email)
        raise BusinessError(401, "AUTH_INVALID_CREDENTIALS", "Invalid credentials.")
    if user.status != "ACTIVE":
        raise disabled_error(user)
    if password_hasher.check_needs_rehash(user.password_hash):
        user.password_hash = hash_password(body.password)
    pair = new_session(db, user, request, response)
    audit(db, "logged_in", user.id)
    result = ok({**pair, "user": private_user(db, user)})
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/auth/refresh", operation_id="refreshSession")
def refresh(body: RefreshRequest, response: Response, db: Db):
    row = db.scalar(
        select(RefreshSession).where(RefreshSession.token_hash == token_digest(body.refreshToken))
    )
    if not row or not row.family_id:
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Session unavailable.")
    user = db.scalar(select(User).where(User.id == row.user_id).with_for_update())
    family = db.scalar(
        select(AuthSessionFamily).where(AuthSessionFamily.id == row.family_id).with_for_update()
    )
    row = db.scalar(
        select(RefreshSession)
        .where(RefreshSession.id == row.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    now = utcnow()
    if not user or not family or family.user_id != user.id:
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Session unavailable.")
    if (
        family.expires_at <= now
        or row.expires_at <= now
        or (family.revoked_at and family.revocation_reason != "disabled")
    ):
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Session expired or revoked.")
    if user.status != "ACTIVE":
        if row.consumed_at:
            raise BusinessError(401, "AUTH_UNAUTHORIZED", "Refresh token already consumed.")
        raise disabled_error(user)
    if family.revoked_at or family.expires_at <= now or row.expires_at <= now or row.revoked_at:
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Session expired or revoked.")
    if row.consumed_at:
        revoke_family(db, family, "replay")
        audit(db, "refresh_replay", user.id)
        # Commit revocation before raising; rolling it back would leave stolen tokens valid.
        db.commit()
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Refresh replay detected; sign in again.")
    if (
        family.refresh_window_started_at is None
        or family.refresh_window_started_at + timedelta(seconds=60) <= now
    ):
        family.refresh_window_started_at = now
        family.refresh_window_count = 0
    if family.refresh_window_count >= 30:
        raise BusinessError(
            429, "RATE_LIMITED", "Too many refresh requests.", {"Retry-After": "60"}
        )
    family.refresh_window_count += 1
    row.consumed_at = now
    db.flush()
    pair = issue_pair(user.id, family.id, family.expires_at)
    db.add(
        RefreshSession(
            user_id=user.id,
            family_id=family.id,
            parent_id=row.id,
            token_hash=token_digest(pair["refreshToken"]),
            expires_at=family.expires_at,
        )
    )
    audit(db, "refresh_rotated", user.id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return ok(pair)


@router.post("/auth/browser-session", operation_id="restoreBrowserSession")
def restore_browser(body: BrowserSessionRequest, request: Request, response: Response, db: Db):
    # A supplied credential must be valid even when a browser cookie is valid.
    supplied = None
    if request.headers.get("Authorization") is not None:
        supplied = authenticate(db, bearer(request))
    user, family = browser_session(db, request)
    if supplied is not None and (supplied[0].id != user.id or supplied[1].id != family.id):
        raise BusinessError(401, "AUTH_UNAUTHORIZED", "Session identity mismatch.")
    refresh_window(family)
    result = ok({**browser_access(user, family), "user": private_user(db, user)})
    audit(db, "browser_session_restored", user.id)
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return result


@router.post("/auth/logout", status_code=204, operation_id="logout")
def logout(request: Request, db: Db):
    browser = request.headers.get("X-CampusLoop-Browser") == "1"
    if browser:
        browser_origin(request)
        try:
            user, family = browser_session(db, request, allow_revoked=True)
        except BusinessError as exc:
            if exc.status != 401:
                raise
            # Even an expired/removed cookie must be cleared. No new authorization.
            response = Response(status_code=204, headers={"Cache-Control": "no-store"})
            response.delete_cookie(**cookie_options())
            return response
    else:
        user, family = authenticate(db, bearer(request), allow_logout_replay=True)
    if family.revoked_at is None:
        revoke_family(db, family, "logout")
        audit(db, "logged_out", user.id)
        db.commit()
    response = Response(status_code=204, headers={"Cache-Control": "no-store"})
    if browser:
        response.delete_cookie(**cookie_options())
    return response


@router.get("/users/me", operation_id="getCurrentUser")
def get_current_user(response: Response, db: Db, actor: Actor):
    response.headers["Cache-Control"] = "no-store"
    return ok(private_user(db, actor))


@router.patch("/users/me", operation_id="updateCurrentUser")
def update_current_user(body: ProfileUpdate, response: Response, db: Db, actor: Actor):
    if body.avatar is not None and body.avatar != actor.avatar_url:
        owned_keys(db, actor, [body.avatar], "avatar")
    for key, value in body.model_dump(exclude_unset=True).items():
        setattr(actor, "avatar_url" if key == "avatar" else key, value)
    db.flush()
    result = ok(private_user(db, actor))
    db.commit()
    response.headers["Cache-Control"] = "no-store"
    return result


@router.get("/users/{userId}", operation_id="getPublicUser")
def get_public_user(userId: Annotated[int, Path(gt=0, le=9007199254740991)], db: Db):
    user = db.get(User, userId)
    if not user or user.status != "ACTIVE":
        raise BusinessError(404, "NOT_FOUND", "User not found.")
    return ok(public_user(db, user))


@router.get("/admin/users", operation_id="adminListUsers")
def admin_users(
    db: Db,
    actor: Actor,
    page: Annotated[int, Query(ge=1, le=1_000_000)] = 1,
    pageSize: Annotated[int, Query(ge=1, le=100)] = 20,
    query: Annotated[str, Query(max_length=200)] = "",
    status: Literal["ACTIVE", "DISABLED"] | None = None,
):
    administrator(actor)
    stmt = select(User)
    if term := query.strip():
        stmt = stmt.where(
            or_(
                cast(User.id, String).contains(term, autoescape=True),
                User.nickname.icontains(term, autoescape=True),
                User.email.icontains(term, autoescape=True),
            )
        )
    if status:
        stmt = stmt.where(User.status == status)
    users = db.scalars(stmt.order_by(User.id).offset((page - 1) * pageSize).limit(pageSize)).all()
    result = ok(
        {
            "items": private_users(db, users),
            "pagination": {
                "page": page,
                "pageSize": pageSize,
                "total": db.scalar(select(func.count()).select_from(stmt.subquery())),
            },
        }
    )
    read_audit(
        db,
        "admin_users_read",
        actor.id,
        reason="account_administration",
        snapshot={str(user.id): {"status": user.status, "role": user.role} for user in users},
        page=page,
        pageSize=pageSize,
    )
    db.commit()
    return result


@router.patch("/admin/users/{userId}/status", operation_id="adminUpdateUserStatus")
def admin_status(userId: int, body: UserStatusUpdate, db: Db, actor: Actor):
    administrator(actor)
    if userId == actor.id:
        raise BusinessError(403, "FORBIDDEN", "Self-administration is not permitted.")
    if not valid_id(userId):
        raise BusinessError(404, "NOT_FOUND", "User not found.")
    # Do not acquire another administrator's lock: two admins targeting each other
    # must fail without reversing the authorization lock order.
    user = db.scalar(
        select(User).where(User.id == userId, User.role == "USER").with_for_update(key_share=True)
    )
    if not user:
        raise BusinessError(404, "NOT_FOUND", "User not found.")
    if user.role == "ADMIN":
        raise BusinessError(403, "FORBIDDEN", "Administrator accounts cannot be changed here.")
    before = {"status": user.status}
    if user.status != body.status:
        user.status = body.status
        if body.status == "DISABLED":
            record_decision(
                db,
                user,
                actor,
                action="DISABLE",
                reason=body.reason,
                facts=body.reason,
                basis="管理员人工审核；详细依据见处理说明。",
            )
        else:
            restore_account(db, user, actor, body.reason)
        audit(
            db,
            "admin_user_" + body.status.lower(),
            actor.id,
            user.id,
            context={"reason": body.reason, "before": before, "after": {"status": user.status}},
        )
    else:
        read_audit(
            db,
            "admin_user_status_unchanged",
            actor.id,
            target_id=user.id,
            reason=body.reason,
            snapshot=before,
        )
    db.flush()
    result = ok(private_user(db, user))
    db.commit()
    return result
