"""JSON REST API endpoints for offline Receipt Scanning and Merchant Category Rules."""

from typing import Annotated, NoReturn, cast

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    Request,
    Response,
    UploadFile,
    status,
)
from sqlalchemy.orm import Session

from pocketledger.config import Settings
from pocketledger.db.session import get_db
from pocketledger.domain.errors import ConflictError, DomainError, NotFoundError, ValidationError
from pocketledger.ocr import MAX_RECEIPT_IMAGE_BYTES, OcrEngine, get_default_ocr_engine
from pocketledger.schemas.receipts import (
    MerchantRuleCreate,
    MerchantRuleResponse,
    ReceiptConfirmRequest,
    ReceiptScanPreviewResponse,
)
from pocketledger.schemas.transactions import TransactionResponse
from pocketledger.services import receipt_rules as rule_service
from pocketledger.services import receipts as receipt_service

router = APIRouter(tags=["receipts"])


def _get_settings(request: Request) -> Settings:
    return cast(Settings, request.app.state.settings)


def _get_ocr_engine(request: Request) -> OcrEngine:
    custom = getattr(request.app.state, "ocr_engine", None)
    if custom is not None:
        return cast(OcrEngine, custom)
    return get_default_ocr_engine()


def _raise_http_error(exc: DomainError) -> NoReturn:
    if isinstance(exc, NotFoundError):
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail=str(exc)) from exc
    if isinstance(exc, ConflictError):
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail=str(exc)) from exc
    if isinstance(exc, ValidationError):
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc
    raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail=str(exc)) from exc


@router.post(
    "/receipts/scan",
    response_model=ReceiptScanPreviewResponse,
    summary="Scan uploaded receipt image in memory or parse pasted receipt text",
)
async def scan_receipt_endpoint(
    request: Request,
    db: Annotated[Session, Depends(get_db)],
    image: Annotated[UploadFile | None, File()] = None,
    text: Annotated[str | None, Form()] = None,
) -> ReceiptScanPreviewResponse:
    """Run in-memory offline OCR, PII masking, and duplicate fingerprint check."""
    settings = _get_settings(request)
    try:
        if image is not None and image.filename:
            raw_bytes = await image.read(MAX_RECEIPT_IMAGE_BYTES + 1)
            if len(raw_bytes) > MAX_RECEIPT_IMAGE_BYTES:
                raise ValidationError("收據影像檔案過大（上限 10 MB）。")
            engine = _get_ocr_engine(request)
            preview = receipt_service.scan_receipt_image(
                db,
                raw_bytes,
                currency=settings.default_currency,
                base_currency=settings.default_currency,
                ocr_engine=engine,
            )
        elif text is not None and text.strip():
            preview = receipt_service.scan_receipt_text(
                db,
                text,
                currency=settings.default_currency,
                base_currency=settings.default_currency,
            )
        else:
            raise ValidationError("請上傳收據照片或貼上收據文字。")
    except DomainError as exc:
        _raise_http_error(exc)
    return ReceiptScanPreviewResponse.model_validate(preview)


@router.post(
    "/receipts/confirm",
    response_model=TransactionResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Confirm a scanned receipt and record a personal Expense Transaction",
)
def confirm_receipt_endpoint(
    payload: ReceiptConfirmRequest,
    request: Request,
    db: Annotated[Session, Depends(get_db)],
) -> TransactionResponse:
    """Save confirmed receipt Expense with optional Receipt Fingerprint."""
    settings = _get_settings(request)
    try:
        created = receipt_service.confirm_receipt_expense(
            db,
            account_id=payload.account_id,
            category_id=payload.category_id,
            amount=payload.amount,
            occurred_on=payload.occurred_on,
            note=payload.note,
            receipt_fingerprint=payload.receipt_fingerprint,
            receipt_currency=payload.receipt_currency,
            convert_to_account_currency=payload.convert_to_account_currency,
            base_currency=settings.default_currency,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return TransactionResponse.model_validate(created)


@router.get(
    "/merchant-rules",
    response_model=list[MerchantRuleResponse],
    summary="List Merchant Category Rules",
)
def list_merchant_rules_endpoint(
    db: Annotated[Session, Depends(get_db)],
) -> list[MerchantRuleResponse]:
    """List built-in and custom keyword auto-categorization rules."""
    rows = rule_service.list_merchant_rules(db)
    return [MerchantRuleResponse.model_validate(item) for item in rows]


@router.post(
    "/merchant-rules",
    response_model=MerchantRuleResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a custom Merchant Category Rule",
)
def create_merchant_rule_endpoint(
    payload: MerchantRuleCreate,
    db: Annotated[Session, Depends(get_db)],
) -> MerchantRuleResponse:
    """Create a keyword mapping rule for Expense receipt auto-categorization."""
    try:
        created = rule_service.create_merchant_rule(
            db,
            keyword=payload.keyword,
            category_id=payload.category_id,
            priority=payload.priority,
        )
    except DomainError as exc:
        _raise_http_error(exc)
    return MerchantRuleResponse.model_validate(created)


@router.delete(
    "/merchant-rules/{rule_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    summary="Delete a Merchant Category Rule",
)
def delete_merchant_rule_endpoint(
    rule_id: int,
    db: Annotated[Session, Depends(get_db)],
) -> Response:
    """Delete a Merchant Category Rule by ID."""
    try:
        rule_service.delete_merchant_rule(db, rule_id)
    except DomainError as exc:
        _raise_http_error(exc)
    return Response(status_code=status.HTTP_204_NO_CONTENT)
