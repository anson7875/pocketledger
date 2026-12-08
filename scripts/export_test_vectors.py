"""Export golden cross-language test vectors from Python domain modules to shared/test_vectors/."""

from __future__ import annotations

import json
import sys
from datetime import date
from decimal import Decimal
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
VECTORS_DIR = REPO_ROOT / "shared" / "test_vectors"


def _ensure_src_on_path() -> None:
    src_dir = str(REPO_ROOT / "src")
    if src_dir not in sys.path:
        sys.path.insert(0, src_dir)


def build_money_vectors() -> dict[str, object]:
    """Generate golden test vectors for money quantization and formatting."""
    _ensure_src_on_path()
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


def build_balances_vectors() -> dict[str, object]:
    """Generate golden test vectors for account balance calculation."""
    _ensure_src_on_path()
    from pocketledger.domain.balances import calculate_account_balance

    inputs = [
        ("0", "0", "0"),
        ("1000.00", "500.25", "120.10"),
        ("0.00", "100.005", "50.005"),
        ("-200.00", "50.00", "100.00"),
        ("1234.56", "0", "1234.56"),
    ]

    cases: list[dict[str, str]] = []
    for initial, inflows, outflows in inputs:
        expected = calculate_account_balance(
            Decimal(initial),
            inflows=Decimal(inflows),
            outflows=Decimal(outflows),
        )
        cases.append(
            {
                "initial_balance": initial,
                "inflows": inflows,
                "outflows": outflows,
                "expected": str(expected),
            }
        )

    return {"schema_version": 1, "cases": cases}


def build_overview_vectors() -> dict[str, object]:
    """Generate golden test vectors for calendar-month helpers and category breakdowns."""
    _ensure_src_on_path()
    from pocketledger.domain.errors import ValidationError
    from pocketledger.domain.overview import (
        compute_category_breakdown,
        month_date_range,
        parse_month_param,
        shift_month,
    )

    today_ref = date(2026, 12, 8)
    valid_months: list[dict[str, object]] = []
    for raw in [None, "", "  ", "2024-02", "2026-01", "2026-12"]:
        year, month_num = parse_month_param(raw, today=today_ref)
        start_d, end_d = month_date_range(year, month_num)
        valid_months.append(
            {
                "input": raw,
                "today": today_ref.isoformat(),
                "year": year,
                "month": month_num,
                "start_date": start_d.isoformat(),
                "end_date": end_d.isoformat(),
                "prev_month": shift_month(year, month_num, -1),
                "next_month": shift_month(year, month_num, 1),
            }
        )

    invalid_months: list[str] = ["2026-13", "2026-00", "26-12", "2026/12", "1899-12", "2101-01"]
    for bad in invalid_months:
        try:
            parse_month_param(bad, today=today_ref)
        except ValidationError:
            pass
        else:
            msg = f"Expected ValidationError for {bad!r}"
            raise AssertionError(msg)

    breakdown_scenarios: list[tuple[str, list[tuple[int, str, Decimal]], Decimal]] = [
        ("empty", [], Decimal("0.00")),
        ("zero_total", [(1, "餐飲", Decimal("10.00"))], Decimal("0.00")),
        (
            "equal_three_way_rounding",
            [
                (1, "餐飲", Decimal("100.00")),
                (2, "交通", Decimal("100.00")),
                (3, "購物", Decimal("100.00")),
            ],
            Decimal("300.00"),
        ),
        (
            "tie_sort_and_aggregation",
            [
                (2, "交通", Decimal("25.00")),
                (1, "餐飲", Decimal("30.00")),
                (1, "餐飲", Decimal("20.00")),
                (3, "娛樂", Decimal("50.00")),
                (4, "其他", Decimal("25.00")),
            ],
            Decimal("150.00"),
        ),
    ]

    breakdown_cases: list[dict[str, object]] = []
    for name, rows, total in breakdown_scenarios:
        result = compute_category_breakdown(rows, total)
        breakdown_cases.append(
            {
                "name": name,
                "total_expenses": str(total),
                "expenses": [
                    {"category_id": cid, "category_name": cname, "amount": str(amt)}
                    for cid, cname, amt in rows
                ],
                "expected": [
                    {
                        "category_id": item.category_id,
                        "category_name": item.category_name,
                        "total": str(item.total),
                        "percentage": str(item.percentage),
                        "color": item.color,
                        "dash_length": str(item.dash_length),
                        "dash_gap": str(item.dash_gap),
                        "dash_offset": str(item.dash_offset),
                    }
                    for item in result
                ],
            }
        )

    return {
        "schema_version": 1,
        "valid_months": valid_months,
        "invalid_months": invalid_months,
        "breakdown_cases": breakdown_cases,
    }


def build_quick_entry_vectors() -> dict[str, object]:
    """Generate golden test vectors for Quick Entry shorthand parsing."""
    _ensure_src_on_path()
    from pocketledger.domain.errors import ValidationError
    from pocketledger.domain.quick_entry import parse_quick_entry_text

    valid_inputs = [
        "晚餐 240 #餐飲 @現金",
        "+薪水 18,000 #薪資 @銀行",
        "咖啡 HK$45.5",
        "午餐 +120",
        "計程車 $85.20 @八達通",
        "240",
        "+ 500 獎金",
    ]
    valid_cases: list[dict[str, object]] = []
    for raw in valid_inputs:
        parsed = parse_quick_entry_text(raw)
        valid_cases.append(
            {
                "input": raw,
                "transaction_type": parsed.transaction_type.value,
                "amount": str(parsed.amount),
                "note": parsed.note,
                "category_name": parsed.category_name,
                "account_name": parsed.account_name,
            }
        )

    invalid_inputs = [
        "",
        "   ",
        "+",
        "晚餐",
        "晚餐 -50",
        "晚餐 0",
        "晚餐 10 20",
        "晚餐 50 #餐飲 #其他",
        "晚餐 50 @現金 @銀行",
        "晚餐 50 #",
        "晚餐 50 @",
    ]
    invalid_cases: list[dict[str, str]] = []
    for raw in invalid_inputs:
        try:
            parse_quick_entry_text(raw)
        except ValidationError as exc:
            invalid_cases.append({"input": raw, "error": str(exc)})
        else:
            msg = f"Expected ValidationError for {raw!r}"
            raise AssertionError(msg)

    return {
        "schema_version": 1,
        "valid_cases": valid_cases,
        "invalid_cases": invalid_cases,
    }


def build_fx_vectors() -> dict[str, object]:
    """Generate golden test vectors for FX rates, conversions, and cross-rate math."""
    _ensure_src_on_path()
    from pocketledger.domain.fx import (
        DEFAULT_HKD_RATES,
        convert_amount,
        derive_cross_rate,
        normalize_currency,
        quantize_rate,
    )

    quantize_rate_inputs: list[str | int] = [
        "1",
        "7.78",
        "0.0521235",
        "0.0521234",
        "149.615384615",
        10,
    ]
    quantize_rate_cases = [
        {"input": raw, "expected": str(quantize_rate(raw))} for raw in quantize_rate_inputs
    ]

    convert_inputs: list[tuple[str, str]] = [
        ("100.00", "7.780000"),
        ("1000.00", "0.052000"),
        ("123.45", "0.128535"),
        ("0.00", "9.850000"),
    ]
    convert_cases = [
        {
            "amount": amt,
            "rate": rate,
            "expected": str(convert_amount(Decimal(amt), Decimal(rate))),
        }
        for amt, rate in convert_inputs
    ]

    cross_rate_inputs: list[tuple[str, str]] = [
        ("7.780000", "0.052000"),
        ("0.052000", "7.780000"),
        ("9.850000", "8.400000"),
        ("1.080000", "0.240000"),
    ]
    cross_rate_cases = [
        {
            "from_to_base": f_rate,
            "to_to_base": t_rate,
            "expected": str(derive_cross_rate(Decimal(f_rate), Decimal(t_rate))),
        }
        for f_rate, t_rate in cross_rate_inputs
    ]

    return {
        "schema_version": 1,
        "default_hkd_rates": {k: str(v) for k, v in DEFAULT_HKD_RATES.items()},
        "normalize_valid": [{"input": " hkd ", "expected": normalize_currency(" hkd ")}],
        "normalize_invalid": ["", "HK", "HKDD", "HK1", "港幣A"],
        "quantize_rate_cases": quantize_rate_cases,
        "convert_cases": convert_cases,
        "cross_rate_cases": cross_rate_cases,
    }


def build_ocr_grouping_vectors() -> dict[str, object]:
    """Generate golden test vectors for spatial OCR box line-grouping."""
    _ensure_src_on_path()
    from pocketledger.ocr.base import OcrBox
    from pocketledger.ocr.rapid_engine import group_ocr_boxes_into_lines

    scenarios: list[tuple[str, list[OcrBox]]] = [
        ("empty", []),
        (
            "two_column_with_gap_and_low_score",
            [
                OcrBox("WELLCOME", 40.0, 30.0, 22.0, 0.98, x_right=200.0),
                OcrBox("LOW_NOISE", 40.0, 50.0, 18.0, 0.20, x_right=150.0),
                OcrBox("FUJI APPLE", 40.0, 70.0, 20.0, 0.95, x_right=210.0),
                OcrBox("25.00", 420.0, 72.0, 20.0, 0.97, x_right=500.0),
                OcrBox("FRESH MILK", 40.0, 102.0, 20.0, 0.94, x_right=210.0),
                OcrBox("32.50", 420.0, 101.0, 20.0, 0.96, x_right=500.0),
                OcrBox("TOTAL", 40.0, 180.0, 22.0, 0.99, x_right=160.0),
                OcrBox("57.50", 420.0, 181.0, 22.0, 0.99, x_right=500.0),
            ],
        ),
        (
            "overlapping_columns_do_not_merge",
            [
                OcrBox("ITEM A", 40.0, 100.0, 20.0, 0.95, x_right=240.0),
                OcrBox("ITEM B", 50.0, 108.0, 20.0, 0.95, x_right=250.0),
            ],
        ),
    ]

    cases: list[dict[str, object]] = []
    for name, boxes in scenarios:
        cases.append(
            {
                "name": name,
                "boxes": [
                    {
                        "text": b.text,
                        "x_left": b.x_left,
                        "y_center": b.y_center,
                        "height": b.height,
                        "score": b.score,
                        "x_right": b.x_right,
                    }
                    for b in boxes
                ],
                "expected": group_ocr_boxes_into_lines(boxes),
            }
        )

    return {"schema_version": 1, "cases": cases}


def build_receipts_vectors() -> dict[str, object]:
    """Generate golden test vectors for HK receipt parsing, PII masking, and fingerprints."""
    _ensure_src_on_path()
    from pocketledger.domain.receipts import mask_receipt_pii, parse_receipt_text

    pii_samples = [
        "VISA **** **** **** 1234\nAUTH CODE: AB9876\nCARDHOLDER: CHAN TAI MAN",
        "八達通 Octopus: 12345678(9)\n餘額: $125.40",
        "TEL: 2345 6789  MOBILE: 9123-4567\n+852 6123 4567",
        "電話:\n9876 5432\n會員編號: MB12345678",
        "ＷＥＬＬＣＯＭＥ\n電話：２３４５－６７８９\n卡號 4111 2222 3333 4444",
    ]
    pii_cases = [{"input": s, "expected": mask_receipt_pii(s)} for s in pii_samples]

    receipt_samples: list[tuple[str, str | list[str]]] = [
        (
            "wellcome_multiline_and_discount",
            [
                "ＷＥＬＬＣＯＭＥ　ＳＵＰＥＲＭＡＲＫＥＴ",
                "SHOP 12 G/F PLAZA",
                "2026年12月08日",
                "INV NO: W-998812",
                "維他檸檬茶 250ML",
                "6包裝  25.00",
                "JAPANESE",
                "STRAWBERRY  48.50",
                "2x 日清合味道杯麵  24.00",
                "鮮奶 1L  x2  36.00",
                "--------------------------------",
                "TOTAL  133.50",
                "促銷優惠  -13.50",
                "實際應付金額  120.00",
                "八達通 87654321(0)  120.00",
                "TEL: 2123 4567",
            ],
        ),
        (
            "parknshop_dmy4_and_qty_column",
            "\n".join(
                [
                    "PARKnSHOP TASTE",
                    "Date: 08/12/2026",
                    "Receipt No. PNS-4412",
                    "Organic Eggs   2    $34.00",
                    "Sourdough Bread    $28.50",
                    "SUBTOTAL   $62.50",
                    "GRAND TOTAL   $62.50",
                    "VISA **** 5678",
                ]
            ),
        ),
        (
            "seven_eleven_dmy2_and_standalone_qty",
            [
                "7-ELEVEN",
                "08/12/26",
                "REF: 7E-102",
                "熱豆漿",
                "x2  18.00",
                "FISH BALL  14.00",
                "TOTAL  32.00",
            ],
        ),
        (
            "compact_date_fallback_sum",
            [
                "大家樂",
                "08122026",
                "焗豬扒飯  58.00",
                "凍奶茶  6.00",
            ],
        ),
        (
            "ticket_header_glued_timestamp_and_unit_price",
            [
                "#00",
                "23456789",
                "手搖茶飲店",
                "Opened:  2026-06-1617:37:37",
                "1X  鮮芋牛奶西米露  @26.0  26.0",
                "Sub Total:  $26",
                "Total:  $26",
            ],
        ),
        (
            "divider_garbled_total_with_payment_footer",
            [
                "大快活 Fairwood",
                "京都肉排飯+灼菜 ×1",
                "58.0",
                "美極野菌雞飯+菜 x 1  60.0",
                "---",
                "然十  118.0",
                "八達通  87654321  118.0",
                "八達通餘額:  18.5",
            ],
        ),
        ("empty_text", "   \n  "),
    ]

    receipt_cases: list[dict[str, object]] = []
    for name, raw in receipt_samples:
        parsed = parse_receipt_text(raw, currency="HKD")
        receipt_cases.append(
            {
                "name": name,
                "raw": raw,
                "merchant": parsed.merchant,
                "occurred_on": parsed.occurred_on.isoformat() if parsed.occurred_on else None,
                "total_amount": str(parsed.total_amount)
                if parsed.total_amount is not None
                else None,
                "currency": parsed.currency,
                "reference_no": parsed.reference_no,
                "masked_text": parsed.masked_text,
                "fingerprint": parsed.fingerprint,
                "suggested_note": parsed.suggested_note,
                "items": [
                    {
                        "description": item.description,
                        "amount": str(item.amount),
                        "quantity": item.quantity,
                    }
                    for item in parsed.items
                ],
            }
        )

    return {
        "schema_version": 1,
        "pii_cases": pii_cases,
        "receipt_cases": receipt_cases,
    }


def main() -> None:
    """Write all golden test vector JSON files."""
    VECTORS_DIR.mkdir(parents=True, exist_ok=True)
    outputs: dict[str, dict[str, object]] = {
        "money.json": build_money_vectors(),
        "balances.json": build_balances_vectors(),
        "overview.json": build_overview_vectors(),
        "quick_entry.json": build_quick_entry_vectors(),
        "fx.json": build_fx_vectors(),
        "ocr_grouping.json": build_ocr_grouping_vectors(),
        "receipts.json": build_receipts_vectors(),
    }
    for filename, data in outputs.items():
        target = VECTORS_DIR / filename
        target.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
