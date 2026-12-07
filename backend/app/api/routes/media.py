from botocore.exceptions import BotoCoreError, ClientError
from fastapi import APIRouter, Query, Response
from sqlalchemy import select

from app.core.config import get_settings
from app.core.errors import BusinessError
from app.models import ChatMessage, ChatSession, Report, UploadedObject, User
from app.services.auth import Actor, Db, administrator
from app.services.business import valid_id
from app.services.governance import read_audit
from app.services.storage import reference_key, storage_client

router = APIRouter(tags=["Media"])


def image_response(key, content_type="image/jpeg"):
    try:
        stream = storage_client().get_object(Bucket=get_settings().minio_private_bucket, Key=key)[
            "Body"
        ]
        try:
            content = stream.read()
        finally:
            stream.close()
    except (BotoCoreError, ClientError):
        raise BusinessError(
            503, "STORAGE_UNAVAILABLE", "Private image storage unavailable."
        ) from None
    return Response(
        content,
        media_type=content_type,
        headers={"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"},
    )


@router.get("/chat/messages/{messageId}/image", operation_id="getChatMessageImage")
def chat_image(messageId: int, db: Db, actor: Actor):
    if not valid_id(messageId):
        raise BusinessError(404, "NOT_FOUND", "Private image not found.")
    entity = db.scalar(
        select(ChatMessage)
        .join(ChatSession, ChatSession.id == ChatMessage.session_id)
        .where(
            ChatMessage.id == messageId,
            ChatMessage.kind == "IMAGE",
            (ChatSession.buyer_id == actor.id) | (ChatSession.seller_id == actor.id),
        )
    )
    if entity is None:
        raise BusinessError(404, "NOT_FOUND", "Private image not found.")
    try:
        key = reference_key(entity.content or "", "chat", legacy=True)
    except BusinessError:
        raise BusinessError(404, "NOT_FOUND", "Private image not found.") from None
    if not db.scalar(
        select(UploadedObject.id).where(
            UploadedObject.object_key == key,
            UploadedObject.purpose == "chat",
            UploadedObject.owner_id == entity.sender_id,
        )
    ):
        raise BusinessError(404, "NOT_FOUND", "Private image not found.")
    return image_response(key)


@router.get("/avatars/image", operation_id="getAvatarImage")
def avatar_image(db: Db, actor: Actor, reference: str = Query(min_length=1, max_length=512)):
    try:
        key = reference_key(reference, "avatar")
    except BusinessError:
        raise BusinessError(404, "NOT_FOUND", "Avatar not found.") from None
    image = db.scalar(
        select(UploadedObject).where(
            UploadedObject.object_key == key, UploadedObject.purpose == "avatar"
        )
    )
    owner = db.get(User, image.owner_id) if image else None
    if not owner or (
        owner.id != actor.id
        and (owner.avatar_url != reference or (owner.status != "ACTIVE" and actor.role != "ADMIN"))
    ):
        raise BusinessError(404, "NOT_FOUND", "Avatar not found.")
    return image_response(key, image.content_type)


@router.get("/admin/reports/{reportId}/evidence/{imageIndex}", operation_id="getReportEvidence")
def report_evidence(
    reportId: int,
    imageIndex: int,
    db: Db,
    actor: Actor,
    reason: str = Query(
        default="report_evidence_review", min_length=1, max_length=500, pattern=r"\S"
    ),
):
    administrator(actor)
    report = db.get(Report, reportId) if valid_id(reportId) else None
    keys = (report.evidence or {}).get("keys", []) if report else []
    if imageIndex < 0 or imageIndex >= len(keys):
        raise BusinessError(404, "NOT_FOUND", "Evidence not found.")
    response = image_response(keys[imageIndex])
    # Target identifies the reviewed report, not the reported person; no evidence content in audit.
    read_audit(
        db,
        "admin_report_evidence_read",
        actor.id,
        reason=reason,
        snapshot={"reportId": reportId, "imageIndex": imageIndex, "status": report.status},
        reportId=reportId,
        imageIndex=imageIndex,
    )
    db.commit()
    return response
