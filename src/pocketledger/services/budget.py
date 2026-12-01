"""Application service layer for persistent Monthly Budget settings."""

from decimal import Decimal

from sqlalchemy import delete
from sqlalchemy.orm import Session

from pocketledger.db.base import AppSetting
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.money import ZERO, quantize_money

MONTHLY_BUDGET_KEY = "monthly_budget"


def get_monthly_budget(db: Session) -> Decimal | None:
    """Fetch the configured Monthly Budget amount, or None if unset."""
    row = db.get(AppSetting, MONTHLY_BUDGET_KEY)
    if row is None or not row.value.strip():
        return None
    return quantize_money(row.value)


def set_monthly_budget(db: Session, amount: Decimal) -> Decimal:
    """Persist a positive Monthly Budget amount."""
    q_amount = quantize_money(amount)
    if q_amount <= ZERO:
        raise ValidationError("每月預算金額必須大於 0。")

    row = db.get(AppSetting, MONTHLY_BUDGET_KEY)
    if row is None:
        row = AppSetting(key=MONTHLY_BUDGET_KEY, value=str(q_amount))
        db.add(row)
    else:
        row.value = str(q_amount)
    db.commit()
    return q_amount


def clear_monthly_budget(db: Session) -> None:
    """Clear the configured Monthly Budget."""
    db.execute(delete(AppSetting).where(AppSetting.key == MONTHLY_BUDGET_KEY))
    db.commit()
