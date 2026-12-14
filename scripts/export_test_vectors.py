"""Export golden cross-language test vectors from Python domain modules to shared/test_vectors/."""

from __future__ import annotations

import json
import sys
import tempfile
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
        (
            "japan_jr_and_tax_note",
            [
                "JR SHIKOKU",
                "領収書",
                "2010.-3.11",
                "金额 ￥ 210（消费税等）",
            ],
        ),
        (
            "japan_konbini_yen_and_total",
            [
                "セブン-イレブン 渋谷店",
                "2026/05/03",
                "おにぎり 鮭  ¥160",
                "緑茶 500ml  ¥140",
                "小計  ¥300",
                "合計  ¥300",
            ],
        ),
        (
            "taiwan_uniform_invoice",
            [
                "統一發票 7-ELEVEN",
                "2026-04-10",
                "大冰美式  NT$45",
                "茶葉蛋  NT$13",
                "總計  58",
            ],
        ),
        (
            "mainland_cny_receipt",
            [
                "喜茶 HEYTEA",
                "2026-06-01",
                "多肉葡萄  RMB 29.00",
                "实付  ¥29.00",
            ],
        ),
        (
            "usa_usd_sales_tax",
            [
                "TRADER JOE'S",
                "03/13/2019",
                "BANANAS  $1.99",
                "ORANGE JUICE  $4.49",
                "SUBTOTAL  $6.48",
                "SALES TAX  $0.81",
                "TOTAL  $7.29",
            ],
        ),
        (
            "germany_eur_comma_decimal",
            [
                "FRESSNAPF GMBH",
                "04.12.2020",
                "Katzenspielzeug  14,99",
                "Leckerli  19,10A",
                "SUMME EUR  34,09",
            ],
        ),
        (
            "uk_gbp_vat_receipt",
            [
                "PRET A MANGER LONDON",
                "15/08/2026",
                "Flat White  £3.60",
                "Croissant  £2.40",
                "VAT 20%  £1.00",
                "TOTAL DUE  £6.00",
            ],
        ),
        (
            "korea_krw_won_receipt",
            [
                "GS25 SEOUL",
                "2026-09-12",
                "바나나우유  ₩1700",
                "삼각김밥  ₩1500",
                "합계  3,200원",
            ],
        ),
        (
            "usa_mcdonalds_split_spaces_and_tax",
            [
                "Valid at participating US McDonald's.",
                "McDona ld's Restaurant # 10862",
                "03/13/2019 04:07 PM",
                "1 Ranch Snack Wrap-Gr1  1.89",
                "2 McDoub le  2.78",
                "2 L Coke  2.00",
                "Tax 1 (5.3%)  0.35",
                "Tax 2 (4%)  0.27",
                "Take-Out Total  7.29",
            ],
        ),
        (
            "japan_supermarket_garbled_total_fallback",
            [
                "033102  新生食品心6  -28",
                "054205  掛紙 浅草海苔  ￥210",
                "033102  京都厚揚げ  ￥138",
                "054299  桜えび 冷風乾燥  ￥238",
                "值1  -64",
                "021006 舞茸  ￥150",
                "---",
                "合計  ￥0.402",
            ],
        ),
        (
            "japan_dot_thousands_total",
            [
                "ライフ スーパー",
                "2026-05-03",
                "鮭弁当  ￥500",
                "合計  ￥9.402",
            ],
        ),
        (
            "netherlands_sahan_eur_supermarket",
            [
                "SAHAN Supermarkt",
                "KASSABON",
                "Datum:26/01/2021  Time:11:29",
                "Omschrijving  Bedrag",
                "MIRASOLIJFOLIE(GLAS)1L  3,99",
                "MERAY TRAKYAPOMPOENPIT200  1,99",
                "PINARPOMPOENPITTEN 200G  1,99",
                "ULKER PETIBOR BISKUVI 1KG  2,49",
                "BROOD SIMIT  3,75",
                "5x0.75",
                "TOTAAL Incl:  14,21",
                "PIN Betaling  14,21",
                "Teruggave  0,00",
                "BTW Bedrag:  1,17",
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
                "total_is_estimated": parsed.total_is_estimated,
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


def build_splitting_vectors() -> dict[str, object]:
    """Generate golden test vectors for ADR-0002 splitting and rounding rules."""
    _ensure_src_on_path()
    from pocketledger.db.models import RoundingMode, SplitMode
    from pocketledger.domain.errors import ValidationError
    from pocketledger.domain.splitting import SplitInput, calculate_expense_splits

    scenarios: list[dict[str, object]] = [
        {
            "name": "equal_integer_payer_absorbs",
            "total": "100.00",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "equal_integer_large_payer_fallback_remainder",
            "total": "10.05",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}, {"id": 4}],
        },
        {
            "name": "equal_integer_payer_not_in_participants",
            "total": "100.50",
            "payer_id": 99,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "shares_integer",
            "total": "240.00",
            "payer_id": 3,
            "split_mode": "shares",
            "rounding_mode": "integer",
            "participants": [
                {"id": 1, "shares": "1"},
                {"id": 2, "shares": "1"},
                {"id": 3, "shares": "2"},
            ],
        },
        {
            "name": "equal_exact_cent",
            "total": "100.00",
            "payer_id": 2,
            "split_mode": "equal",
            "rounding_mode": "exact_cent",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "exact_mode",
            "total": "150.25",
            "payer_id": 1,
            "split_mode": "exact",
            "rounding_mode": "integer",
            "participants": [
                {"id": 1, "exact": "50.25"},
                {"id": 2, "exact": "100.00"},
            ],
        },
    ]

    valid_cases: list[dict[str, object]] = []
    for sc in scenarios:
        participants = [
            SplitInput(
                member_id=int(p["id"]),
                exact_amount=Decimal(str(p["exact"])) if "exact" in p else None,
                shares=Decimal(str(p["shares"])) if "shares" in p else None,
            )
            for p in sc["participants"]  # type: ignore[attr-defined]
        ]
        res = calculate_expense_splits(
            total_amount=Decimal(str(sc["total"])),
            payer_member_id=int(sc["payer_id"]),  # type: ignore[arg-type]
            split_mode=SplitMode(str(sc["split_mode"])),
            rounding_mode=RoundingMode(str(sc["rounding_mode"])),
            participants=participants,
        )
        valid_cases.append(
            {
                **sc,
                "expected": {str(k): str(v) for k, v in res.items()},
            }
        )

    invalid_scenarios: list[dict[str, object]] = [
        {
            "name": "zero_total",
            "total": "0.00",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}],
        },
        {
            "name": "exact_mismatch",
            "total": "100.00",
            "payer_id": 1,
            "split_mode": "exact",
            "rounding_mode": "integer",
            "participants": [{"id": 1, "exact": "40.00"}, {"id": 2, "exact": "50.00"}],
        },
        {
            "name": "duplicate_member",
            "total": "100.00",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 1}],
        },
    ]
    invalid_cases: list[dict[str, object]] = []
    for sc in invalid_scenarios:
        participants = [
            SplitInput(
                member_id=int(p["id"]),
                exact_amount=Decimal(str(p["exact"])) if "exact" in p else None,
                shares=Decimal(str(p["shares"])) if "shares" in p else None,
            )
            for p in sc["participants"]  # type: ignore[attr-defined]
        ]
        try:
            calculate_expense_splits(
                total_amount=Decimal(str(sc["total"])),
                payer_member_id=int(sc["payer_id"]),  # type: ignore[arg-type]
                split_mode=SplitMode(str(sc["split_mode"])),
                rounding_mode=RoundingMode(str(sc["rounding_mode"])),
                participants=participants,
            )
        except ValidationError as exc:
            invalid_cases.append({**sc, "error": str(exc)})
        else:
            msg = f"Expected ValidationError for {sc['name']}"
            raise AssertionError(msg)

    return {"schema_version": 1, "valid_cases": valid_cases, "invalid_cases": invalid_cases}


def build_multi_currency_splitting_vectors() -> dict[str, object]:
    """Generate golden test vectors for ADR-0008 multi-currency split groups."""
    _ensure_src_on_path()
    from pocketledger.db.models import RoundingMode, SplitMode
    from pocketledger.domain.errors import ValidationError
    from pocketledger.domain.splitting import (
        SplitInput,
        calculate_multi_currency_expense_splits,
    )

    scenarios: list[dict[str, object]] = [
        {
            "name": "same_currency_fast_path",
            "total": "300.00",
            "expense_currency": "HKD",
            "group_currency": "HKD",
            "fx_rate": None,
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "jpy_to_hkd_equal_integer_clean",
            "total": "12000.00",
            "expense_currency": "JPY",
            "group_currency": "HKD",
            "fx_rate": "0.052000",
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "jpy_to_hkd_equal_integer_payer_absorbs",
            "total": "10000.00",
            "expense_currency": "JPY",
            "group_currency": "HKD",
            "fx_rate": "0.052000",
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "usd_to_hkd_equal_exact_cent",
            "total": "100.00",
            "expense_currency": "USD",
            "group_currency": "HKD",
            "fx_rate": "7.780000",
            "group_amount": None,
            "payer_id": 2,
            "split_mode": "equal",
            "rounding_mode": "exact_cent",
            "participants": [{"id": 1}, {"id": 2}, {"id": 3}],
        },
        {
            "name": "jpy_to_hkd_exact_with_zero_share",
            "total": "12000.00",
            "expense_currency": "JPY",
            "group_currency": "HKD",
            "fx_rate": "0.052123",
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "exact",
            "rounding_mode": "integer",
            "participants": [
                {"id": 1, "exact": "7000.00"},
                {"id": 2, "exact": "5000.00"},
                {"id": 3, "exact": "0.00"},
            ],
        },
        {
            "name": "jpy_to_hkd_exact_cent_group_amount_override",
            "total": "12000.00",
            "expense_currency": "JPY",
            "group_currency": "HKD",
            "fx_rate": "0.052000",
            "group_amount": "625.40",
            "payer_id": 1,
            "split_mode": "exact",
            "rounding_mode": "exact_cent",
            "participants": [
                {"id": 1, "exact": "4500.00"},
                {"id": 2, "exact": "7500.00"},
            ],
        },
        {
            "name": "eur_to_hkd_shares_integer_payer_outside",
            "total": "95.50",
            "expense_currency": "EUR",
            "group_currency": "HKD",
            "fx_rate": "8.400000",
            "group_amount": None,
            "payer_id": 99,
            "split_mode": "shares",
            "rounding_mode": "integer",
            "participants": [
                {"id": 1, "shares": "2"},
                {"id": 2, "shares": "1"},
                {"id": 3, "shares": "1"},
            ],
        },
    ]

    valid_cases: list[dict[str, object]] = []
    for sc in scenarios:
        participants = [
            SplitInput(
                member_id=int(p["id"]),
                exact_amount=Decimal(str(p["exact"])) if "exact" in p else None,
                shares=Decimal(str(p["shares"])) if "shares" in p else None,
            )
            for p in sc["participants"]  # type: ignore[attr-defined]
        ]
        res = calculate_multi_currency_expense_splits(
            total_amount=Decimal(str(sc["total"])),
            expense_currency=str(sc["expense_currency"]),
            group_currency=str(sc["group_currency"]),
            payer_member_id=int(sc["payer_id"]),  # type: ignore[arg-type]
            split_mode=SplitMode(str(sc["split_mode"])),
            rounding_mode=RoundingMode(str(sc["rounding_mode"])),
            participants=participants,
            fx_rate=Decimal(str(sc["fx_rate"])) if sc["fx_rate"] is not None else None,
            group_amount=(
                Decimal(str(sc["group_amount"])) if sc["group_amount"] is not None else None
            ),
        )
        valid_cases.append(
            {
                **sc,
                "expected": {
                    "expense_currency": res.expense_currency,
                    "group_currency": res.group_currency,
                    "total_amount": str(res.total_amount),
                    "fx_rate": str(res.fx_rate),
                    "group_amount": str(res.group_amount),
                    "group_splits": {str(k): str(v) for k, v in res.group_splits.items()},
                    "original_splits": (
                        {str(k): str(v) for k, v in res.original_splits.items()}
                        if res.original_splits is not None
                        else None
                    ),
                },
            }
        )

    invalid_scenarios: list[dict[str, object]] = [
        {
            "name": "same_currency_non_unit_fx_rate",
            "total": "100.00",
            "expense_currency": "HKD",
            "group_currency": "HKD",
            "fx_rate": "1.200000",
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}],
        },
        {
            "name": "same_currency_mismatched_group_amount",
            "total": "100.00",
            "expense_currency": "HKD",
            "group_currency": "HKD",
            "fx_rate": None,
            "group_amount": "105.00",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}],
        },
        {
            "name": "cross_currency_missing_rate_and_group_amount",
            "total": "100.00",
            "expense_currency": "USD",
            "group_currency": "HKD",
            "fx_rate": None,
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}],
        },
        {
            "name": "cross_currency_non_positive_group_amount",
            "total": "100.00",
            "expense_currency": "USD",
            "group_currency": "HKD",
            "fx_rate": None,
            "group_amount": "0.00",
            "payer_id": 1,
            "split_mode": "equal",
            "rounding_mode": "integer",
            "participants": [{"id": 1}, {"id": 2}],
        },
        {
            "name": "cross_currency_exact_sum_mismatch_in_original",
            "total": "12000.00",
            "expense_currency": "JPY",
            "group_currency": "HKD",
            "fx_rate": "0.052000",
            "group_amount": None,
            "payer_id": 1,
            "split_mode": "exact",
            "rounding_mode": "integer",
            "participants": [
                {"id": 1, "exact": "5000.00"},
                {"id": 2, "exact": "6000.00"},
            ],
        },
    ]
    invalid_cases: list[dict[str, object]] = []
    for sc in invalid_scenarios:
        participants = [
            SplitInput(
                member_id=int(p["id"]),
                exact_amount=Decimal(str(p["exact"])) if "exact" in p else None,
                shares=Decimal(str(p["shares"])) if "shares" in p else None,
            )
            for p in sc["participants"]  # type: ignore[attr-defined]
        ]
        try:
            calculate_multi_currency_expense_splits(
                total_amount=Decimal(str(sc["total"])),
                expense_currency=str(sc["expense_currency"]),
                group_currency=str(sc["group_currency"]),
                payer_member_id=int(sc["payer_id"]),  # type: ignore[arg-type]
                split_mode=SplitMode(str(sc["split_mode"])),
                rounding_mode=RoundingMode(str(sc["rounding_mode"])),
                participants=participants,
                fx_rate=Decimal(str(sc["fx_rate"])) if sc["fx_rate"] is not None else None,
                group_amount=(
                    Decimal(str(sc["group_amount"])) if sc["group_amount"] is not None else None
                ),
            )
        except ValidationError as exc:
            invalid_cases.append({**sc, "error": str(exc)})
        else:
            msg = f"Expected ValidationError for {sc['name']}"
            raise AssertionError(msg)

    return {"schema_version": 1, "valid_cases": valid_cases, "invalid_cases": invalid_cases}


def build_settlements_vectors() -> dict[str, object]:
    """Generate golden test vectors for net balances and minimal transfer plans."""
    _ensure_src_on_path()
    from pocketledger.domain.settlements import (
        calculate_net_balances,
        compute_settlement_plan,
        format_settlement_summary,
    )

    members = [(1, "我", True), (2, "阿明", False), (3, "嘉欣", False), (4, "小傑", False)]
    expenses = [
        (
            1,
            Decimal("900.00"),
            [(1, Decimal("300.00")), (2, Decimal("300.00")), (3, Decimal("300.00"))],
        ),
        (
            2,
            Decimal("180.00"),
            [(1, Decimal("60.00")), (2, Decimal("60.00")), (3, Decimal("60.00"))],
        ),
        (
            3,
            Decimal("240.00"),
            [(1, Decimal("60.00")), (2, Decimal("60.00")), (3, Decimal("120.00"))],
        ),
        (1, Decimal("200.00"), [(2, Decimal("100.00")), (4, Decimal("100.00"))]),
    ]
    settlements = [(2, 1, Decimal("150.00"))]

    balances = calculate_net_balances(members=members, expenses=expenses, settlements=settlements)
    plan = compute_settlement_plan(balances)
    summary = format_settlement_summary(
        group_name="西貢週末聚餐",
        currency="HKD",
        total_spent=Decimal("1520.00"),
        plan=plan,
    )
    settled_summary = format_settlement_summary(
        group_name="已結清測試",
        currency="HKD",
        total_spent=Decimal("100.00"),
        plan=[],
    )

    return {
        "schema_version": 1,
        "members": [{"id": m[0], "name": m[1], "is_self": m[2]} for m in members],
        "expenses": [
            {
                "payer_id": p,
                "total": str(t),
                "splits": [{"member_id": mid, "share": str(sh)} for mid, sh in sp],
            }
            for p, t, sp in expenses
        ],
        "settlements": [{"from_id": f, "to_id": t, "amount": str(a)} for f, t, a in settlements],
        "expected_balances": [
            {
                "member_id": b.member_id,
                "member_name": b.member_name,
                "is_self": b.is_self,
                "net_balance": str(b.net_balance),
            }
            for b in balances
        ],
        "expected_plan": [
            {
                "from_member_id": tr.from_member_id,
                "from_member_name": tr.from_member_name,
                "to_member_id": tr.to_member_id,
                "to_member_name": tr.to_member_name,
                "amount": str(tr.amount),
            }
            for tr in plan
        ],
        "expected_summary": summary,
        "expected_settled_summary": settled_summary,
    }


def build_budget_vectors() -> dict[str, object]:
    """Generate golden test vectors for Monthly Budget computation."""
    _ensure_src_on_path()
    from pocketledger.domain.budget import compute_budget_summary

    pairs = [
        ("ok_zero", "8000.00", "0.00"),
        ("ok_below_threshold", "8000.00", "6395.99"),
        ("warning_exact_80", "8000.00", "6400.00"),
        ("warning_at_100", "8000.00", "8000.00"),
        ("exceeded_over_100", "8000.00", "9250.50"),
    ]
    cases = []
    for name, b, s in pairs:
        res = compute_budget_summary(Decimal(b), Decimal(s))
        cases.append(
            {
                "name": name,
                "budget": b,
                "spent": s,
                "expected": {
                    "budget_amount": str(res.budget_amount),
                    "spent_amount": str(res.spent_amount),
                    "remaining_amount": str(res.remaining_amount),
                    "usage_percentage": str(res.usage_percentage),
                    "bar_width_percentage": str(res.bar_width_percentage),
                    "status": res.status.value,
                },
            }
        )
    return {"schema_version": 1, "cases": cases}


def build_recurring_vectors() -> dict[str, object]:
    """Generate golden test vectors for Recurring schedule dates and labels."""
    _ensure_src_on_path()
    from datetime import date

    from pocketledger.db.models import RecurringFrequency
    from pocketledger.domain.errors import ValidationError
    from pocketledger.domain.recurring import (
        compute_monthly_day,
        compute_nth_weekday_in_month,
        first_occurrence_on_or_after,
        format_schedule_label,
        next_occurrence_after,
    )

    monthly_day_cases = [
        {"year": y, "month": m, "day": d, "expected": compute_monthly_day(y, m, d).isoformat()}
        for y, m, d in [(2026, 2, 31), (2024, 2, 31), (2026, 12, 15)]
    ]

    nth_weekday_cases = [
        {
            "year": y,
            "month": m,
            "weekday": wd,
            "nth": nth,
            "expected": compute_nth_weekday_in_month(y, m, wd, nth).isoformat(),
        }
        for y, m, wd, nth in [
            (2026, 12, 0, 1),  # 1st Monday of Dec 2026
            (2026, 12, 4, -1),  # Last Friday of Dec 2026
            (2026, 2, 6, 4),  # 4th Sunday of Feb 2026
        ]
    ]

    schedule_cases_raw = [
        ("monthly_day", "2026-01-31", 31, None, None),
        ("monthly_day", "2026-02-15", 10, None, None),
        ("monthly_nth_weekday", "2026-12-08", None, 0, 1),
        ("monthly_nth_weekday", "2026-12-01", None, 4, -1),
        ("weekly", "2026-12-08", None, 4, None),
    ]
    schedule_cases = []
    for freq_str, start_iso, dom, wd, nth in schedule_cases_raw:
        freq = RecurringFrequency(freq_str)
        start = date.fromisoformat(start_iso)
        first_dt = first_occurrence_on_or_after(
            freq, start, day_of_month=dom, weekday=wd, nth_weekday=nth
        )
        next_dt = next_occurrence_after(
            freq, first_dt, day_of_month=dom, weekday=wd, nth_weekday=nth
        )
        label = format_schedule_label(freq, day_of_month=dom, weekday=wd, nth_weekday=nth)
        schedule_cases.append(
            {
                "frequency": freq_str,
                "start_on": start_iso,
                "day_of_month": dom,
                "weekday": wd,
                "nth_weekday": nth,
                "expected_first": first_dt.isoformat(),
                "expected_next": next_dt.isoformat(),
                "expected_label": label,
            }
        )

    invalid_dom_raises = False
    try:
        first_occurrence_on_or_after(
            RecurringFrequency.MONTHLY_DAY, date(2026, 1, 1), day_of_month=32
        )
    except ValidationError:
        invalid_dom_raises = True

    return {
        "schema_version": 1,
        "monthly_day_cases": monthly_day_cases,
        "nth_weekday_cases": nth_weekday_cases,
        "schedule_cases": schedule_cases,
        "invalid_dom_raises": invalid_dom_raises,
    }


def build_analytics_vectors() -> dict[str, object]:
    """Generate golden test vectors for Net Worth trends, monthly bars, annual summary & CSV."""
    _ensure_src_on_path()
    from datetime import date

    from pocketledger.domain.analytics import (
        CurrencyHolding,
        build_annual_summary,
        build_monthly_comparison,
        build_net_worth_trend,
        recent_month_keys,
        render_annual_summary_csv,
    )

    today = date(2026, 12, 8)
    keys6 = [f"{y:04d}-{m:02d}" for y, m in recent_month_keys(6, today=today)]
    keys12 = [f"{y:04d}-{m:02d}" for y, m in recent_month_keys(12, today=today)]

    holdings = [
        CurrencyHolding(
            currency="HKD",
            native_balance=Decimal("30000.00"),
            base_balance=Decimal("30000.00"),
            assets_base=Decimal("30400.00"),
            liabilities_base=Decimal("400.00"),
            account_count=2,
        ),
        CurrencyHolding(
            currency="USD",
            native_balance=Decimal("1000.00"),
            base_balance=Decimal("7780.00"),
            assets_base=Decimal("7780.00"),
            liabilities_base=Decimal("0.00"),
            account_count=1,
        ),
    ]
    raw_nw = [
        ("2026-07", Decimal("25000.00"), Decimal("1000.00")),
        ("2026-08", Decimal("27500.00"), Decimal("800.00")),
        ("2026-09", Decimal("27000.00"), Decimal("1200.00")),
        ("2026-10", Decimal("31000.00"), Decimal("500.00")),
        ("2026-11", Decimal("34000.00"), Decimal("400.00")),
        ("2026-12", Decimal("38180.00"), Decimal("400.00")),
    ]
    trend = build_net_worth_trend("HKD", 6, raw_nw, holdings)
    flat_trend = build_net_worth_trend(
        "HKD", 6, [("2026-12", Decimal("1000.00"), Decimal("0.00"))], []
    )

    raw_comp = [
        ("2026-07", Decimal("26500.00"), Decimal("8200.00")),
        ("2026-08", Decimal("26500.00"), Decimal("0.00")),
        ("2026-09", Decimal("0.00"), Decimal("7500.00")),
        ("2026-10", Decimal("26500.00"), Decimal("6100.00")),
        ("2026-11", Decimal("28000.00"), Decimal("5900.00")),
        ("2026-12", Decimal("26500.00"), Decimal("100.00")),
    ]
    comp = build_monthly_comparison("HKD", 6, raw_comp)

    annual_monthly = [
        (f"2026-{m:02d}", Decimal("20000.00"), Decimal("5000.00")) for m in range(1, 13)
    ]
    annual_cats = [(1, "餐飲", Decimal("36000.00")), (2, "交通", Decimal("24000.00"))]
    annual = build_annual_summary(2026, "HKD", annual_monthly, annual_cats)
    csv_out = render_annual_summary_csv(annual)

    return {
        "schema_version": 1,
        "keys6": keys6,
        "keys12": keys12,
        "raw_nw": [[m, str(a), str(liab)] for m, a, liab in raw_nw],
        "expected_trend": {
            "current_net_worth": str(trend.current_net_worth),
            "change_amount": str(trend.change_amount),
            "change_percentage": str(trend.change_percentage),
            "min_value": str(trend.min_value),
            "max_value": str(trend.max_value),
            "polyline_points": trend.polyline_points,
            "area_points": trend.area_points,
            "points": [
                {
                    "month": p.month,
                    "label": p.label,
                    "net_worth": str(p.net_worth),
                    "svg_x": str(p.svg_x),
                    "svg_y": str(p.svg_y),
                }
                for p in trend.points
            ],
        },
        "expected_single_flat_trend": {
            "svg_x": str(flat_trend.points[0].svg_x),
            "svg_y": str(flat_trend.points[0].svg_y),
            "change_percentage": str(flat_trend.change_percentage)
            if flat_trend.change_percentage is not None
            else None,
        },
        "raw_comp": [[m, str(i), str(e)] for m, i, e in raw_comp],
        "expected_comp": {
            "total_income": str(comp.total_income),
            "total_expenses": str(comp.total_expenses),
            "net_cash_flow": str(comp.net_cash_flow),
            "average_monthly_expense": str(comp.average_monthly_expense),
            "max_monthly_amount": str(comp.max_monthly_amount),
            "points": [
                {
                    "month": p.month,
                    "income_bar_height": str(p.income_bar_height),
                    "expense_bar_height": str(p.expense_bar_height),
                }
                for p in comp.points
            ],
        },
        "annual_input": {
            "year": 2026,
            "monthly": [[m, str(i), str(e)] for m, i, e in annual_monthly],
            "cats": [[cid, cname, str(amt)] for cid, cname, amt in annual_cats],
        },
        "expected_annual": {
            "total_income": str(annual.total_income),
            "total_expenses": str(annual.total_expenses),
            "net_savings": str(annual.net_savings),
            "savings_rate": str(annual.savings_rate),
            "csv": csv_out,
        },
    }


def build_backup_v1_demo_vector() -> dict[str, object]:
    """Generate a real Python v1 JSON backup from HK demo data for cross-language parity."""
    _ensure_src_on_path()
    from sqlalchemy import create_engine
    from sqlalchemy.orm import Session

    from pocketledger.db.migrations import run_migrations
    from pocketledger.services.backup import export_backup_payload
    from pocketledger.services.demo import reset_and_load_demo_data

    with tempfile.TemporaryDirectory() as tmp_dir:
        db_url = f"sqlite:///{(Path(tmp_dir) / 'demo_vector.db').as_posix()}"
        run_migrations(db_url)
        engine = create_engine(db_url)
        try:
            with Session(engine) as session:
                reset_and_load_demo_data(
                    session,
                    currency="HKD",
                    reference_date=date(2026, 12, 8),
                )
                payload = export_backup_payload(session, currency="HKD")
                payload["exported_at"] = "2026-12-08T00:00:00+00:00"
                return payload
        finally:
            engine.dispose()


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
        "splitting.json": build_splitting_vectors(),
        "multi_currency_splitting.json": build_multi_currency_splitting_vectors(),
        "settlements.json": build_settlements_vectors(),
        "budget.json": build_budget_vectors(),
        "recurring.json": build_recurring_vectors(),
        "analytics.json": build_analytics_vectors(),
        "backup_v1_demo.json": build_backup_v1_demo_vector(),
    }
    for filename, data in outputs.items():
        target = VECTORS_DIR / filename
        target.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
