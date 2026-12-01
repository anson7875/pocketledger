"""Pure domain balance calculation helpers."""

from decimal import Decimal

from pocketledger.domain.money import ZERO, quantize_money


def calculate_account_balance(
    initial_balance: Decimal,
    inflows: Decimal = ZERO,
    outflows: Decimal = ZERO,
) -> Decimal:
    """Compute live Account balance via initial_balance + inflows - outflows."""
    return quantize_money(
        quantize_money(initial_balance) + quantize_money(inflows) - quantize_money(outflows)
    )
