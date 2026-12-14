"""HTML display formatting helpers for the PocketLedger PWA."""

from decimal import Decimal

from markupsafe import Markup

from pocketledger.domain.money import format_money

PRIVACY_MASK_TEXT = "••••"
_MONEY_HTML_TEMPLATE = Markup(
    '<span class="pl-money">'
    '<span class="pl-money-val">{}</span>'
    '<span class="pl-money-mask" aria-hidden="true">{}</span>'
    "</span>"
)


def format_money_html(
    amount: Decimal,
    currency: str = "HKD",
    *,
    prefix: str = "",
) -> Markup:
    """Format a monetary amount wrapped in privacy-maskable HTML spans."""
    rendered = f"{prefix}{format_money(amount, currency)}"
    return _MONEY_HTML_TEMPLATE.format(rendered, PRIVACY_MASK_TEXT)
