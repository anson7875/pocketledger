"""Pure unit tests for HK Receipt parsing, PII masking, and Receipt Fingerprints."""

from datetime import date
from decimal import Decimal

from pocketledger.domain.receipts import (
    compute_receipt_fingerprint,
    mask_receipt_pii,
    parse_receipt_text,
)


def test_parse_wellcome_supermarket_receipt_masks_pii_and_ignores_payment_lines() -> None:
    sample = """
    惠康超級市場 WELLCOME
    太古城中心分店
    DATE: 02/12/2026 14:25
    RECEIPT NO: WLG-90218
    --------------------------------
    維他檸檬茶 6包裝       HK$ 28.50
    2 x 出前一丁麻油味     HK$ 34.00
    富士蘋果 (袋裝)            45.00
    --------------------------------
    TOTAL                  HK$ 107.50
    OCTOPUS CARD: 12345678(9)
    OCTOPUS PAYMENT        HK$ 107.50
    八達通餘額             HK$ 212.30
    yuu Member Tel: 9123 4567
    謝謝惠顧 THANK YOU
    """
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "惠康 Wellcome"
    assert parsed.occurred_on == date(2026, 12, 2)
    assert parsed.reference_no == "WLG-90218"
    assert parsed.total_amount == Decimal("107.50")
    assert isinstance(parsed.total_amount, Decimal)
    assert parsed.currency == "HKD"

    assert len(parsed.items) == 3
    assert parsed.items[0].description == "維他檸檬茶 6包裝"
    assert parsed.items[0].amount == Decimal("28.50")
    assert parsed.items[1].quantity == 2
    assert parsed.items[1].description == "出前一丁麻油味"
    assert parsed.items[1].amount == Decimal("34.00")
    assert parsed.items[2].amount == Decimal("45.00")

    # PII must never survive into masked_text or suggested_note
    assert "12345678(9)" not in parsed.masked_text
    assert "9123 4567" not in parsed.masked_text
    assert "****" in parsed.masked_text
    assert "107.50" in parsed.masked_text
    assert parsed.suggested_note == "惠康 Wellcome - 維他檸檬茶 6包裝、出前一丁麻油味等 3 項"
    assert parsed.fingerprint is not None
    assert len(parsed.fingerprint) == 64


def test_parse_parknshop_split_total_line_and_credit_card_masking() -> None:
    sample = [
        "PARKnSHOP 百佳超級市場",
        "2026年11月28日 19:10",
        "發票編號: PKS-88310",
        "鮮奶 1公升 $32.80",
        "澳洲牛排 $213.00",
        "會員折扣 -$20.00",
        "合計",
        "HK$ 225.80",
        "VISA 4532-1234-5678-9012",
        "CARDHOLDER: CHAN TAI MAN",
        "AUTH CODE: 883920",
        "CASH $300.00",
        "CHANGE $74.20",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "百佳 PARKnSHOP"
    assert parsed.occurred_on == date(2026, 11, 28)
    assert parsed.reference_no == "PKS-88310"
    assert parsed.total_amount == Decimal("225.80")
    assert [item.description for item in parsed.items] == ["鮮奶 1公升", "澳洲牛排"]

    assert "4532-1234-5678-9012" not in parsed.masked_text
    assert "CHAN TAI MAN" not in parsed.masked_text
    assert "883920" not in parsed.masked_text


def test_parse_cafe_de_coral_and_falls_back_to_item_sum_when_total_missing() -> None:
    sample = """
    大家樂 CAFE DE CORAL
    2026-12-01
    單號: CDC1042
    焗豬扒飯 x2    96.00
    凍檸檬茶       18.00
    Mobile: +852 6234-5678
    """
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "大家樂"
    assert parsed.occurred_on == date(2026, 12, 1)
    assert parsed.reference_no == "CDC1042"
    assert parsed.items[0].quantity == 2
    assert parsed.items[0].description == "焗豬扒飯"
    assert parsed.total_amount == Decimal("114.00")
    assert "6234-5678" not in parsed.masked_text


def test_mask_receipt_pii_preserves_dates_prices_and_receipt_refs() -> None:
    raw = (
        "DATE: 2026-12-02\n"
        "INV NO: INV-20261202-01\n"
        "VISA ****-XXXX-****-9911\n"
        "TEL: 2888 1234 / 69998877\n"
        "TOTAL HK$ 128.50"
    )
    masked = mask_receipt_pii(raw)
    assert "2026-12-02" in masked
    assert "INV-20261202-01" in masked
    assert "128.50" in masked
    assert "9911" not in masked
    assert "2888 1234" not in masked
    assert "69998877" not in masked


def test_receipt_fingerprint_is_deterministic_and_invariant_to_formatting() -> None:
    fp1 = compute_receipt_fingerprint(
        merchant="  惠康   Wellcome ",
        occurred_on=date(2026, 12, 2),
        total_amount=Decimal("107.5"),
        reference_no="wlg-90218",
    )
    fp2 = compute_receipt_fingerprint(
        merchant="惠康 WELLCOME",
        occurred_on=date(2026, 12, 2),
        total_amount=Decimal("107.50"),
        reference_no="WLG90218",
    )
    fp_diff_amount = compute_receipt_fingerprint(
        merchant="惠康 WELLCOME",
        occurred_on=date(2026, 12, 2),
        total_amount=Decimal("108.00"),
        reference_no="WLG90218",
    )
    fp_none = compute_receipt_fingerprint(
        merchant="惠康 WELLCOME",
        occurred_on=date(2026, 12, 2),
        total_amount=None,
    )

    assert fp1 is not None
    assert fp1 == fp2
    assert fp1 != fp_diff_amount
    assert fp_none is None


def test_parse_empty_or_unreadable_receipt_text_returns_safe_defaults() -> None:
    empty = parse_receipt_text("   \n  ")
    assert empty.merchant is None
    assert empty.occurred_on is None
    assert empty.total_amount is None
    assert empty.items == ()
    assert empty.fingerprint is None
    assert empty.suggested_note == "掃描收據支出"


def test_parse_wellcome_gross_discount_and_net_payable_with_divider_and_simplified_cjk() -> None:
    sample = [
        "惠康wellcome",
        "啓鑽苑 電话：23815177",
        "---",
        "MP極尚料理吞拿白飯35GM  2  20.00",
        "極尚料理嚴選吞拿35GM  2  20.00",
        "金裝貓糧角切吞拿魚塊85G  12.00",
        "---",
        "總金额  294.00",
        "促销侵惠金额  -73.00",
        "際付金额  221.00",
        "林零  0.00",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "惠康 Wellcome"
    assert parsed.total_amount == Decimal("221.00")
    assert "23815177" not in parsed.masked_text
    assert len(parsed.items) == 3
    assert parsed.items[0].description == "MP極尚料理吞拿白飯35GM"
    assert parsed.items[0].quantity == 2
    assert parsed.items[0].amount == Decimal("20.00")
    descriptions = " ".join(item.description for item in parsed.items)
    for leaked in ("總金额", "促销", "際付", "林零"):
        assert leaked not in descriptions


def test_parse_gross_minus_discount_reconciliation_when_net_label_missing() -> None:
    sample = [
        "惠康wellcome",
        "鮮奶  40.00",
        "雞肉罐頭  254.00",
        "---",
        "總金額  294.00",
        "-73.00",
        "221.00",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.total_amount == Decimal("221.00")
    assert len(parsed.items) == 2
