"""Pure domain helpers for multi-currency validation, 6-decimal FX rates, and conversions."""

from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

from pocketledger.domain.errors import ValidationError
from pocketledger.domain.money import quantize_money

RATE_QUANT = Decimal("0.000001")
ONE_RATE = Decimal("1.000000")

SUPPORTED_CURRENCIES: tuple[tuple[str, str], ...] = (
    ("HKD", "港幣 (HKD)"),
    ("USD", "美元 (USD)"),
    ("JPY", "日圓 (JPY)"),
    ("CNY", "人民幣 (CNY)"),
    ("TWD", "新台幣 (TWD)"),
    ("GBP", "英鎊 (GBP)"),
    ("EUR", "歐元 (EUR)"),
    ("SGD", "新加坡元 (SGD)"),
    ("AUD", "澳元 (AUD)"),
    ("CAD", "加元 (CAD)"),
    ("KRW", "韓元 (KRW)"),
)
SUPPORTED_CURRENCY_CODES: frozenset[str] = frozenset(code for code, _ in SUPPORTED_CURRENCIES)

# 1 unit of foreign currency = X HKD (offline fallback seed rates)
DEFAULT_HKD_RATES: dict[str, Decimal] = {
    "HKD": Decimal("1.000000"),
    "USD": Decimal("7.780000"),
    "JPY": Decimal("0.052000"),
    "CNY": Decimal("1.080000"),
    "TWD": Decimal("0.240000"),
    "GBP": Decimal("9.850000"),
    "EUR": Decimal("8.400000"),
    "SGD": Decimal("5.800000"),
    "AUD": Decimal("5.050000"),
    "CAD": Decimal("5.550000"),
    "KRW": Decimal("0.005600"),
}


def normalize_currency(code: str) -> str:
    """Normalize and validate an ISO 4217 3-letter currency code."""
    cleaned = code.strip().upper()
    if len(cleaned) != 3 or not cleaned.isascii() or not cleaned.isalpha():
        raise ValidationError("貨幣代碼必須為 3 位英文字母（例如 HKD、USD、JPY）。")
    return cleaned


def quantize_rate(value: Decimal | str | int) -> Decimal:
    """Convert a non-float FX rate input into a positive 6-decimal-place Decimal."""
    if isinstance(value, float) or isinstance(value, bool):
        raise TypeError("Exchange rates must use Decimal, str, or int; float is forbidden.")
    try:
        dec = value if isinstance(value, Decimal) else Decimal(str(value).strip())
    except InvalidOperation as exc:
        raise ValueError(f"Invalid exchange rate value: {value!r}") from exc
    if not dec.is_finite():
        raise ValueError(f"Exchange rate must be finite: {value!r}")
    quantized = dec.quantize(RATE_QUANT, rounding=ROUND_HALF_UP)
    if quantized <= Decimal("0"):
        raise ValueError(f"Exchange rate must be positive: {value!r}")
    return quantized


def convert_amount(amount: Decimal, rate: Decimal) -> Decimal:
    """Convert an exact Decimal monetary amount using a 6-decimal FX rate."""
    q_amount = quantize_money(amount)
    q_rate = quantize_rate(rate)
    return quantize_money(q_amount * q_rate)


def derive_cross_rate(from_to_base: Decimal, to_to_base: Decimal) -> Decimal:
    """Derive 1 from_currency -> to_currency via rates expressed against a shared base."""
    q_from = quantize_rate(from_to_base)
    q_to = quantize_rate(to_to_base)
    return quantize_rate(q_from / q_to)
