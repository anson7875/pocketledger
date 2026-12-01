"""Monetary precision and formatting helpers using decimal.Decimal."""

from decimal import ROUND_HALF_UP, Decimal, InvalidOperation

CENT = Decimal("0.01")
ZERO = Decimal("0.00")


def quantize_money(value: Decimal | str | int) -> Decimal:
    """Convert a non-float monetary input to a 2-decimal-place Decimal."""
    if isinstance(value, float) or isinstance(value, bool):
        raise TypeError("Monetary values must use Decimal, str, or int; float is forbidden.")
    try:
        dec = value if isinstance(value, Decimal) else Decimal(str(value).strip())
    except InvalidOperation as exc:
        raise ValueError(f"Invalid monetary value: {value!r}") from exc
    if not dec.is_finite():
        raise ValueError(f"Monetary value must be finite: {value!r}")
    return dec.quantize(CENT, rounding=ROUND_HALF_UP)


def format_money(amount: Decimal, currency: str = "HKD") -> str:
    """Format a quantized Decimal amount with currency prefix."""
    quantized = quantize_money(amount)
    prefix = "HK$" if currency.upper() == "HKD" else currency.upper()
    sign = "-" if quantized < ZERO else ""
    abs_val = abs(quantized)
    return f"{sign}{prefix} {abs_val:,.2f}"
