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


def test_parse_multiline_wrapped_items_compact_date_and_member_pii_masking() -> None:
    sample = [
        "萬寧 mannings",
        "九龍某商場1樓108號舖 電話:",
        "23456789",
        "使立消喉糖特強鎮痛殺菌",
        "配方  49.00",
        "DARLIE全亮白星耀日本晚",
        "櫻牙膏  42.90",
        "萬寧GUARDIAN女裝旅行棉",
        "內褲大碼  1  19.50",
        "ACNES樂膚潔抗菌痘痘貼  2  83.60",
        "精選護膚/彩妝產品買2件75",
        "折  -20.90",
        "---",
        "總金額  195.00",
        "促銷優惠總金額  -20.90",
        "實際應付金額  174.10",
        "抹零  0.00",
        "Co-brand  174.10",
        "************0000",
        "06122026/18:36/236/061/0540/100236061",
        "yuu ID:900000000000",
        "萬寧會員:MN0001234567",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "萬寧 Mannings"
    assert parsed.occurred_on == date(2026, 12, 6)
    assert parsed.total_amount == Decimal("174.10")
    assert len(parsed.items) == 4

    assert parsed.items[0].description == "使立消喉糖特強鎮痛殺菌配方"
    assert parsed.items[0].quantity == 1
    assert parsed.items[0].amount == Decimal("49.00")

    assert parsed.items[1].description == "DARLIE全亮白星耀日本晚櫻牙膏"
    assert parsed.items[1].quantity == 1
    assert parsed.items[1].amount == Decimal("42.90")

    assert parsed.items[2].description == "萬寧GUARDIAN女裝旅行棉內褲大碼"
    assert parsed.items[2].quantity == 1
    assert parsed.items[2].amount == Decimal("19.50")

    assert parsed.items[3].description == "ACNES樂膚潔抗菌痘痘貼"
    assert parsed.items[3].quantity == 2
    assert parsed.items[3].amount == Decimal("83.60")

    # Store address, phone, member ID, and negative promo text must never leak
    assert "23456789" not in parsed.masked_text
    assert "MN0001234567" not in parsed.masked_text
    all_desc = " ".join(item.description for item in parsed.items)
    for unwanted in ("商場", "23456789", "護膚", "折"):
        assert unwanted not in all_desc


def test_parse_wrapped_price_or_qty_only_lines_and_english_spacing() -> None:
    sample = [
        "7-ELEVEN",
        "維他檸檬茶六包裝",
        "HK$ 28.50",
        "特濃咖啡大杯裝",
        "x2  48.00",
        "日式飯糰三文魚",
        "1  16.00",
        "COCA COLA ZERO",
        "SUGAR 330ML  15.00",
        "TOTAL  107.50",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "7-Eleven"
    assert parsed.total_amount == Decimal("107.50")
    assert len(parsed.items) == 4
    assert parsed.items[0].description == "維他檸檬茶六包裝"
    assert parsed.items[0].quantity == 1
    assert parsed.items[0].amount == Decimal("28.50")
    assert parsed.items[1].description == "特濃咖啡大杯裝"
    assert parsed.items[1].quantity == 2
    assert parsed.items[1].amount == Decimal("48.00")
    assert parsed.items[2].description == "日式飯糰三文魚"
    assert parsed.items[2].quantity == 1
    assert parsed.items[2].amount == Decimal("16.00")
    assert parsed.items[3].description == "COCA COLA ZERO SUGAR 330ML"
    assert parsed.items[3].quantity == 1
    assert parsed.items[3].amount == Decimal("15.00")


def test_parse_skips_numeric_ticket_merchant_glued_timestamp_and_strips_unit_price() -> None:
    sample = [
        "#00",
        "23456789",
        "茶飲專門店",
        "Opened:  2019-06-1617:37:37",
        "1X  鮮芋牛奶西米露  @26.0  26.0",
        "Sub Total:  $26",
        "Total:  $26",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "茶飲專門店"
    assert parsed.occurred_on == date(2019, 6, 16)
    assert parsed.total_amount == Decimal("26.00")
    assert len(parsed.items) == 1
    assert parsed.items[0].description == "鮮芋牛奶西米露"
    assert parsed.items[0].quantity == 1
    assert parsed.items[0].amount == Decimal("26.00")


def test_parse_divider_garbled_total_with_octopus_footer_excludes_total_from_items() -> None:
    sample = [
        "大快活 Fairwood",
        "送餐編號:023",
        "---",
        "京都肉排飯+灼菜 ×1",
        "58.0",
        "美極野菌雞飯+菜 x 1  60.0",
        "---",
        "然十  118.0",
        "八達通  87654321  118.0",
        "八達通餘額:  18.5",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.merchant == "大快活"
    assert parsed.total_amount == Decimal("118.00")
    assert len(parsed.items) == 2
    assert parsed.items[0].amount == Decimal("58.00")
    assert parsed.items[1].description == "美極野菌雞飯+菜"
    assert parsed.items[1].amount == Decimal("60.00")
    assert "87654321" not in parsed.masked_text
    assert all("然十" not in it.description for it in parsed.items)


def test_parse_cropped_divider_garbled_total_without_payment_line() -> None:
    sample = [
        "大快活 Fairwood",
        "京都肉排飯  58.0",
        "美極野菌雞飯  60.0",
        "---",
        "然十  118.0",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.total_amount == Decimal("118.00")
    assert len(parsed.items) == 2
    assert [it.amount for it in parsed.items] == [Decimal("58.00"), Decimal("60.00")]


def test_parse_divider_between_items_without_summary_divider_keeps_all_items() -> None:
    sample = [
        "大快活",
        "京都肉排飯  58.0",
        "---",
        "美極野菌雞飯  60.0",
        "八達通  12345678  118.0",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.total_amount == Decimal("118.00")
    assert len(parsed.items) == 2
    assert [it.description for it in parsed.items] == ["京都肉排飯", "美極野菌雞飯"]


def test_parse_dividerless_garbled_total_reconciles_with_payment_footer() -> None:
    sample = [
        "茶餐廳",
        "京都肉排飯  58.0",
        "美極野菌雞飯  60.0",
        "然十  118.0",
        "八達通  12345678  118.0",
    ]
    parsed = parse_receipt_text(sample)

    assert parsed.total_amount == Decimal("118.00")
    assert len(parsed.items) == 2
    assert [it.description for it in parsed.items] == ["京都肉排飯", "美極野菌雞飯"]


def test_parse_foreign_receipts_currency_dates_and_formats() -> None:
    jr = parse_receipt_text(
        [
            "JR SHIKOKU",
            "領収書",
            "2010.-3.11",
            "金额 ￥ 210（消费税等）",
        ]
    )
    assert jr.currency == "JPY"
    assert str(jr.occurred_on) == "2010-03-11"
    assert jr.total_amount == Decimal("210.00")

    tw = parse_receipt_text(
        [
            "統一發票",
            "2026-04-10",
            "大冰美式  NT$45",
            "總計  45",
        ]
    )
    assert tw.currency == "TWD"
    assert tw.total_amount == Decimal("45.00")

    de = parse_receipt_text(
        [
            "FRESSNAPF GMBH",
            "04.12.2020",
            "Katzenspielzeug  14,99A",
            "Leckerli  19,10A",
            "SUMME EUR  34,09",
        ]
    )
    assert de.currency == "EUR"
    assert str(de.occurred_on) == "2020-12-04"
    assert de.total_amount == Decimal("34.09")
    assert len(de.items) == 2

    us = parse_receipt_text(
        [
            "TRADER JOE'S",
            "03/13/2019",
            "BANANAS  $1.99",
            "SALES TAX  $0.81",
            "TOTAL  $2.80",
        ]
    )
    assert us.currency == "USD"
    assert str(us.occurred_on) == "2019-03-13"
    assert us.total_amount == Decimal("2.80")
    assert len(us.items) == 1
    assert us.items[0].description == "BANANAS"

    gb = parse_receipt_text(
        [
            "PRET LONDON",
            "15/08/2026",
            "Flat White  £3.60",
            "VAT  £0.60",
            "TOTAL  £3.60",
        ]
    )
    assert gb.currency == "GBP"
    assert gb.total_amount == Decimal("3.60")
    assert len(gb.items) == 1

    kr = parse_receipt_text(
        [
            "GS25 SEOUL",
            "2026-09-12",
            "바나나우유  ₩1700",
            "합계  3,200원",
        ]
    )
    assert kr.currency == "KRW"
    assert kr.total_amount == Decimal("3200.00")


def test_parse_us_split_spaces_and_garbled_japan_supermarket_fallback() -> None:
    us_spaced = parse_receipt_text(
        [
            "Validatparticipating USMcDonald's.",
            "McDona ld's Restaurant # 10862",
            "03/13/2019 04:07 PM",
            "1 Ranch Snack Wrap  1.89",
            "Tax 1 (5.3%)  0.35",
            "Take-Out Total  2.24",
        ]
    )
    assert us_spaced.currency == "USD"
    assert us_spaced.total_amount == Decimal("2.24")

    us_tax_only = parse_receipt_text(
        [
            "CORNER BAKERY CAFE",
            "AUSTIN, TX 78701",
            "Croissant  4.50",
            "Subtotal  4.50",
            "Tax  0.37",
            "Total  4.87",
        ]
    )
    assert us_tax_only.currency == "USD"
    assert us_tax_only.total_amount == Decimal("4.87")

    # Garbled 合計 ￥0.402 is rejected; reconciles item sum minus discounts, skipping PLU merchant
    jp_garbled = parse_receipt_text(
        [
            "033102 新生食品心6 -28",
            "054205 掛紙 浅草海苔 ￥210",
            "054299 桜えび ￥238",
            "値1 -64",
            "021006 舞茸 ￥150",
            "---",
            "合計 ￥0.402",
        ]
    )
    assert jp_garbled.currency == "JPY"
    assert jp_garbled.merchant != "033102 新生食品心6 -28"
    assert jp_garbled.total_amount == Decimal("506.00")
    assert jp_garbled.total_is_estimated is True

    # Dot-thousands JPY total (9.402) is normalized to 9402.00 rather than rounded to 9.40
    jp_dot_thousands = parse_receipt_text(
        [
            "ライフ スーパー",
            "2026-05-03",
            "鮭弁当 ￥500",
            "合計 ￥9.402",
        ]
    )
    assert jp_dot_thousands.currency == "JPY"
    assert jp_dot_thousands.total_amount == Decimal("9402.00")
    assert jp_dot_thousands.total_is_estimated is False

    nl_sahan = parse_receipt_text(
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
        ]
    )
    assert nl_sahan.currency == "EUR"
    assert str(nl_sahan.occurred_on) == "2021-01-26"
    assert nl_sahan.total_amount == Decimal("14.21")
    assert nl_sahan.total_is_estimated is False
    assert len(nl_sahan.items) == 5
    assert nl_sahan.items[-1].description == "BROOD SIMIT"
    assert nl_sahan.items[-1].quantity == 5
    assert nl_sahan.items[-1].amount == Decimal("3.75")
