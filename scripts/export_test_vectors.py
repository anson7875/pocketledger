"""Export golden cross-language test vectors from Python domain modules to shared/test_vectors/."""

from __future__ import annotations

import json
import sys
from decimal import Decimal
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
VECTORS_DIR = REPO_ROOT / "shared" / "test_vectors"


def build_money_vectors() -> dict[str, object]:
    """Generate golden test vectors for money quantization and formatting."""
    src_dir = str(REPO_ROOT / "src")
    if src_dir not in sys.path:
        sys.path.insert(0, src_dir)

    from pocketledger.domain.money import format_money, quantize_money

    quantize_inputs: list[tuple[str, Decimal | str | int]] = [
        ("0", "0"),
        ("0.005", "0.005"),
        ("-0.005", "-0.005"),
        ("1.005", "1.005"),
        ("-1.005", "-1.005"),
        ("2.345", "2.345"),
        ("-2.345", "-2.345"),
        ("1234567.89", "1234567.89"),
        ("-9876.50", "-9876.50"),
        (" 42 ", " 42 "),
        (100, 100),
    ]

    quantize_cases: list[dict[str, object]] = []
    for raw_label, value in quantize_inputs:
        quantize_cases.append(
            {
                "input": raw_label,
                "input_type": type(value).__name__,
                "expected": str(quantize_money(value)),
            }
        )

    format_inputs: list[tuple[str, str]] = [
        ("0", "HKD"),
        ("1234.56", "HKD"),
        ("-12.34", "HKD"),
        ("1234567.89", "USD"),
        ("-9876.5", "JPY"),
        ("42", "hkd"),
    ]

    format_cases: list[dict[str, str]] = []
    for amount_str, currency in format_inputs:
        format_cases.append(
            {
                "amount": amount_str,
                "currency": currency,
                "expected": format_money(quantize_money(amount_str), currency=currency),
            }
        )

    invalid_inputs: list[str] = ["", "abc", "NaN", "Infinity"]

    return {
        "schema_version": 1,
        "quantize_cases": quantize_cases,
        "format_cases": format_cases,
        "invalid_inputs": invalid_inputs,
    }


def main() -> None:
    """Write all golden test vector JSON files."""
    VECTORS_DIR.mkdir(parents=True, exist_ok=True)
    money_path = VECTORS_DIR / "money.json"
    payload = json.dumps(build_money_vectors(), ensure_ascii=False, indent=2) + "\n"
    money_path.write_text(payload, encoding="utf-8")


if __name__ == "__main__":
    main()
