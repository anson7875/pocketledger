"""Custom SQLAlchemy column types."""

from decimal import Decimal

from sqlalchemy import String
from sqlalchemy.engine import Dialect
from sqlalchemy.types import TypeDecorator

from pocketledger.domain.fx import RATE_QUANT, quantize_rate
from pocketledger.domain.money import CENT, quantize_money


class DecimalString(TypeDecorator[Decimal]):
    """Persist Decimal amounts as exact quantized strings without float conversion."""

    impl = String(32)
    cache_ok = True

    def process_bind_param(self, value: Decimal | None, dialect: Dialect) -> str | None:
        if value is None:
            return None
        return str(quantize_money(value))

    def process_result_value(self, value: str | None, dialect: Dialect) -> Decimal | None:
        if value is None:
            return None
        return Decimal(value).quantize(CENT)


class RateDecimalString(TypeDecorator[Decimal]):
    """Persist 6-decimal FX rate Decimals as exact strings without float conversion."""

    impl = String(32)
    cache_ok = True

    def process_bind_param(self, value: Decimal | None, dialect: Dialect) -> str | None:
        if value is None:
            return None
        return str(quantize_rate(value))

    def process_result_value(self, value: str | None, dialect: Dialect) -> Decimal | None:
        if value is None:
            return None
        return Decimal(value).quantize(RATE_QUANT)
