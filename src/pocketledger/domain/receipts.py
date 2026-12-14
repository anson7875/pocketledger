"""Pure domain HK receipt parser, PII masking, and SHA-256 Receipt Fingerprint engine."""

import hashlib
import re
import unicodedata
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import date
from decimal import Decimal, InvalidOperation

from pocketledger.domain.money import ZERO, quantize_money

_MERCHANT_ALIASES: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("惠康 Wellcome", ("惠康", "WELLCOME")),
    ("百佳 PARKnSHOP", ("百佳", "PARKNSHOP", "PARK N SHOP", "TASTE", "FUSION", "INTERNATIONAL")),
    ("7-Eleven", ("7-ELEVEN", "7-11", "7仔")),
    ("OK便利店 Circle K", ("CIRCLE K", "OK便利店", "OK 便利店")),
    ("萬寧 Mannings", ("萬寧", "MANNINGS")),
    ("屈臣氏 Watsons", ("屈臣氏", "WATSONS")),
    ("DON DON DONKI", ("DON DON DONKI", "DONKI", "驚安之殿堂")),
    ("AEON", ("AEON", "吉之島", "永旺")),
    ("HKTVmall", ("HKTVMALL", "HKTV MALL")),
    ("麥當勞 McDonald's", ("麥當勞", "MCDONALD")),
    ("大家樂", ("大家樂", "CAFE DE CORAL")),
    ("大快活", ("大快活", "FAIRWOOD")),
    ("美心", ("美心", "MAXIM")),
    ("Starbucks", ("STARBUCKS", "星巴克")),
    ("Pacific Coffee", ("PACIFIC COFFEE",)),
    ("IKEA", ("IKEA", "宜家家居")),
    ("UNIQLO", ("UNIQLO",)),
)

_NET_TOTAL_KEYWORDS: tuple[str, ...] = (
    "GRAND TOTAL",
    "NET TOTAL",
    "TOTAL DUE",
    "AMOUNT DUE",
    "AMOUNT PAYABLE",
    "BALANCE DUE",
    "TO PAY",
    "TOTAL TO PAY",
    "CARD TOTAL",
    "PAYABLE",
    "實際應付金額",
    "实际应付金额",
    "實際應付",
    "实际应付",
    "實付金額",
    "实付金额",
    "應付金額",
    "应付金额",
    "應繳金額",
    "应缴金额",
    "實收金額",
    "实收金额",
    "實付",
    "实付",
    "應付",
    "应付",
    "共付",
    "淨額",
    "净额",
    "付金額",
    "付金额",
    "ご請求額",
    "お買上合計",
    "お会計",
    "税込合計",
    "ZU ZAHLEN",
    "GESAMTBETRAG",
    "NET A PAYER",
    "TOTAL TTC",
    "IMPORTE TOTAL",
    "TE BETALEN",
    "결제금액",
    "총결제금액",
)

_GROSS_TOTAL_KEYWORDS: tuple[str, ...] = (
    "TOTAL AMOUNT",
    "TOTAL-EFT",
    "TOTAAL",
    "TOTAL",
    "總金額",
    "总金额",
    "總額",
    "总额",
    "總計",
    "总计",
    "合計",
    "合计",
    "合 計",
    "合共",
    "SUMME",
    "GESAMT",
    "MONTANT TOTAL",
    "お買上金額",
    "합계",
)

_FALLBACK_AMOUNT_KEYWORDS: tuple[str, ...] = ("金額", "金额")

_TOTAL_KEYWORDS: tuple[str, ...] = (*_NET_TOTAL_KEYWORDS, *_GROSS_TOTAL_KEYWORDS)

_SUBTOTAL_KEYWORDS: tuple[str, ...] = (
    "SUBTOTAL",
    "SUB TOTAL",
    "SUB-TOTAL",
    "SUBTOTAAL",
    "小計",
    "小计",
)

_SUMMARY_ONLY_KEYWORDS: tuple[str, ...] = (
    "促銷優惠",
    "促销优惠",
    "促銷",
    "促销",
    "侵惠",
    "優惠",
    "优惠",
    "折扣",
    "DISCOUNT",
    "SAVED",
    "節省",
    "节省",
    "抹零",
    "林零",
    "ROUNDING",
    "四捨五入",
    "四舍五入",
)

_TAX_ONLY_KEYWORDS: tuple[str, ...] = (
    "TAX",
    "VAT",
    "V.A.T",
    "GST",
    "MWST",
    "UST",
    "TVA",
    "BTW",
    "IVA",
    "消費税",
    "消費稅",
    "内消費税",
    "内消費稅",
    "内税",
    "外税",
    "營業稅",
    "営業税",
    "稅額",
    "부가세",
    "면세",
)

_NON_TOTAL_EXCLUSIONS: tuple[str, ...] = (
    "CHANGE DUE",
    "CHANGE",
    "找續",
    "找续",
    "找零",
    "CASH",
    "現金",
    "现金",
    "OCTOPUS",
    "八達通",
    "八达通",
    "BALANCE",
    "餘額",
    "余额",
    "VISA",
    "MASTERCARD",
    "MASTER",
    "UNIONPAY",
    "銀聯",
    "银联",
    "AMEX",
    "PAYME",
    "ALIPAY",
    "支付寶",
    "支付宝",
    "WECHAT",
    "微信",
    "FPS",
    "轉數快",
    "转数快",
    "TENDERED",
    "TENDER",
    "SAVED",
    "DISCOUNT",
    "節省",
    "节省",
    "折扣",
    "優惠",
    "优惠",
    "促銷",
    "促销",
    "侵惠",
    "POINTS",
    "積分",
    "积分",
    "QTY",
    "數量",
    "数量",
    "ITEMS",
    "件數",
    "件数",
    "AUTH",
    "授權",
    "授权",
    "TEL",
    "PHONE",
    "電話",
    "电话",
    "电話",
    "電话",
    "抹零",
    "林零",
    "ROUNDING",
    "預付",
    "预付",
    "お預り",
    "お預かり",
    "お釣り",
    "おつり",
    "釣銭",
    "ポイント",
    "残高",
    "悠遊卡",
    "一卡通",
    "點數",
    "RUCKGELD",
    "RÜCKGELD",
    "GEGEBEN",
    "RENDU",
    "PIN BETALING",
    "BETALING",
    "TERUGGAVE",
    "거스름돈",
)

_HEADER_SKIP_KEYWORDS: tuple[str, ...] = (
    "RECEIPT",
    "INVOICE",
    "TAX INV",
    "KASSABON",
    "OMSCHRIJVING",
    "WELCOME TO",
    "THANK YOU",
    "謝謝",
    "多謝",
    "收據",
    "收据",
    "發票",
    "发票",
    "日期",
    "DATE",
    "TIME",
    "TEL",
    "電話",
    "电话",
    "电話",
    "電话",
    "SHOP",
    "STORE",
    "ADDR",
    "地址",
    "分店",
)

_CARDHOLDER_RE = re.compile(r"(?im)^([^\r\n]*?(?:CARDHOLDER(?:\s*NAME)?|持卡人)\s*[:：]?\s*)(.+)$")
_AUTH_CODE_RE = re.compile(
    r"(?i)\b(AUTH(?:\s*CODE)?|APPROVAL(?:\s*CODE)?|授權碼)\s*[:：#]?\s*[A-Z0-9-]{4,12}\b"
)
_FULL_CARD_RE = re.compile(r"(?<!\d)(?:\d{4}[ -]?){3}\d{1,7}(?!\d)|(?<!\d)\d{13,19}(?!\d)")
_MASKED_CARD_RE = re.compile(
    r"(?i)(?:[*Xx]{4}[ -]?){2,3}\d{4}\b|\b\d{4}[ -](?:[*Xx]{4}[ -]){2}\d{4}\b"
)
_CARD_BRAND_TAIL_RE = re.compile(
    r"(?im)^([^\r\n]*?\b(?:VISA|MASTER(?:CARD)?|UNIONPAY|銀聯|AMEX|JCB|CARD\s*NO|卡號)\b[^\r\n]*?)"
    r"((?:[*Xx]{2,12}[ -]?\d{3,4})|(?:\b\d{4}\s*\*+\s*\d{4}\b))"
)
_OCTOPUS_ID_RE = re.compile(
    r"(?im)^([^\r\n]*?(?:OCTOPUS|八達通)[^\r\n]*?)(?<!\d)(\d{7,10}(?:\s*\(\d\)|-\d)?)(?!\.\d)(?!\d)"
)
_HK_INTL_PHONE_RE = re.compile(r"(?<!\d)\+?852[ -]?\d{4}[ -]?\d{4}(?!\d)")
_PHONE_CONTEXT_LINE_RE = re.compile(
    r"(?im)^([^\r\n]*?(?:TEL|PHONE|MOBILE|CONTACT|[電电][話话]|手[提機机]|[聯联][絡络]|MEMBER|[會会][員员]|YUU|MONEYBACK|易[賞赏][錢钱])[^\r\n]*?)"
    r"(?<!\d)([2356789]\d{3}[ -]?\d{4})(?!\.\d)(?!\d)"
)
_PHONE_NEXT_LINE_RE = re.compile(
    r"(?im)^([^\r\n]*?(?:TEL|PHONE|MOBILE|CONTACT|[電电][話话])[^\r\n]*?[:：]?\s*\n\s*)"
    r"([2356789]\d{3}[ -]?\d{4})(?!\.\d)(?!\d)"
)
_MEMBER_ID_RE = re.compile(
    r"(?im)^([^\r\n]*?(?:MEMBER(?:\s*(?:ID|NO\.?))?|[會会][員员](?:編號|编号|號碼|号码|ID)?)\s*[:：#]\s*)"
    r"([A-Z]{0,4}\d{6,16})(?!\d)"
)

_REF_NO_RE = re.compile(
    r"(?im)(?:RECEIPT\s*NO\.?|INV(?:OICE)?\s*NO\.?|REF(?:ERENCE)?\s*(?:NO\.?)?|"
    r"收據編號|發票編號|交易編號|單號)\s*[:：#]?\s*([A-Z0-9][A-Z0-9-]{2,28})"
)

_DATE_CJK_RE = re.compile(r"(20\d{2})\s*年\s*(0?[1-9]|1[0-2])\s*月\s*(0?[1-9]|[12]\d|3[01])\s*日")
_DATE_YMD_RE = re.compile(
    r"(?<!\d)(20\d{2})[-/.]+(0?[1-9]|1[0-2])[-/.]+([12]\d|3[01]|0?[1-9])(?:(?=\d{2}:\d{2}|T\d{2}:\d{2})|(?!\d))"
)
_DATE_DMY4_RE = re.compile(
    r"(?<!\d)(0?[1-9]|[12]\d|3[01])[-/.](0?[1-9]|[12]\d|3[01])[-/.](20\d{2})(?:(?=\d{2}:\d{2})|(?!\d))"
)
_DATE_DMY2_RE = re.compile(r"(?<!\d)(0?[1-9]|[12]\d|3[01])[-/.](0?[1-9]|1[0-2])[-/.](\d{2})(?!\d)")
_DATE_DMY_COMPACT_RE = re.compile(
    r"(?<!\d)(0[1-9]|[12]\d|3[01])(0[1-9]|1[0-2])(20\d{2})(?=[/\sT]|$)"
)

_CURRENCY_PREFIX_PATTERN = (
    r"(?:HK\$|US\$|NT\$|S\$|SG\$|A\$|AU\$|C\$|CA\$|JP¥|CN¥|"
    r"HKD|USD|JPY|CNY|RMB|TWD|NTD|GBP|EUR|SGD|AUD|CAD|KRW|[$¥€£₩])"
)
_CURRENCY_SUFFIX_PATTERN = r"(?:円|元|원|€|EUR|USD|JPY|HKD|GBP|KRW|TWD|CNY|RMB|SGD|AUD|CAD)"
_NUM_WITH_FRAC_RE = r"-?\d{1,7}(?:[,.]\d{3})*(?:\.\d{1,2}|,\s?\d{2})"
_NUM_ANY_RE = r"-?\d{1,7}(?:[,.]\d{3})*(?:\.\d{1,2}|,\s?\d{1,2})?"

_STRICT_PRICE_RE = re.compile(
    rf"(?:{_CURRENCY_PREFIX_PATTERN}[·•\s]*({_NUM_ANY_RE})|({_NUM_WITH_FRAC_RE})|({_NUM_ANY_RE})\s*{_CURRENCY_SUFFIX_PATTERN})\s*(?:{_CURRENCY_SUFFIX_PATTERN})?\s*$"
)
_LOOSE_TOTAL_PRICE_RE = re.compile(
    rf"(?:{_CURRENCY_PREFIX_PATTERN}[·•\s]*)?({_NUM_ANY_RE})(?:\s*{_CURRENCY_SUFFIX_PATTERN})?\s*$"
)
_TRAILING_TAX_NOTE_RE = re.compile(
    r"(?:\s*\((?:[^)]*(?:消費税|消費稅|消费税|税込|税抜|TAX|VAT|GST|INCL)[^)]*)\)|"
    r"(?<=\d)\s*[A-DT]|(?<=[0-9])\s+[A-DT])\s*$",
    re.IGNORECASE,
)
_QTY_PREFIX_RE = re.compile(r"^\s*(?:(\d{1,2})\s*[xX×*]\s+|[xX×](\d{1,2})\s+)")
_QTY_SUFFIX_RE = re.compile(r"(?:\s+[xX×]\s*|\s*×\s*)(\d{1,2})\s*$")
_QTY_COLUMN_RE = re.compile(r"\s{2,}(\d{1,2})\s*$")
_UNIT_PRICE_SUFFIX_RE = re.compile(
    rf"\s*@\s*(?:{_CURRENCY_PREFIX_PATTERN})?\s*\d{{1,7}}(?:,\d{{3}})*(?:[.,]\d{{1,2}})?\s*$"
)
_STANDALONE_QTY_RE = re.compile(r"^(?:(\d{1,2})|[xX×*]\s*(\d{1,2})|(\d{1,2})\s*[xX×*])$")
_PURE_NUMBER_OR_PUNCT_RE = re.compile(r"^[\d\s\-/:.#*()+=]+$")
_ADDRESS_LINE_RE = re.compile(
    r"(?i)(?:號[舖鋪]|号铺|商[場场]|廣[場场]|广场|大[廈厦]|工業大廈|地下|G/F|\b\d+/F\b|"
    r"\bSHOP\s*[A-Z0-9]|\bUNIT\s*[A-Z0-9]|\bFLOOR\b|\bPLAZA\b|\bMALL\b|\bROAD\b|"
    r"\bSTREET\b|\bESTATE\b|\d+\s*[樓楼]\s*\d+)"
)
_DECORATIVE_LINE_RE = re.compile(r"^[\s\-_=*~·•.+#/\\|]+$")
_INVALID_ZERO_THREE_DEC_RE = re.compile(r"^-?0(?:\.\d{3,})+$")
_DOT_THOUSANDS_RE = re.compile(r"^-?[1-9]\d{0,2}(?:\.\d{3})+$")
_PLU_PREFIX_RE = re.compile(r"^\d{5,}\s+")
_NEGATIVE_DISCOUNT_TAIL_RE = re.compile(
    rf"(?:^|\s)(?:-\s*(?:{_CURRENCY_PREFIX_PATTERN}[·•\s]*)?|(?:{_CURRENCY_PREFIX_PATTERN}[·•\s]*)?-)"
    rf"(\d{{1,5}}(?:,\d{{3}})*(?:[.,]\d{{1,2}})?)(?:\s*{_CURRENCY_SUFFIX_PATTERN})?\s*$"
)
_CJK_CHAR_RE = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]")

_PAYMENT_FOOTER_CJK: tuple[str, ...] = (
    "八達通",
    "現金",
    "找續",
    "找零",
    "餘額",
    "銀聯",
    "支付寶",
    "微信",
    "轉數快",
    "實收",
    "實付",
)
_PAYMENT_FOOTER_ASCII_RE = re.compile(
    r"(?i)(?:\bOCTOPUS\b|\bVISA\b|\bMASTERCARD\b|\bUNIONPAY\b|\bAMEX\b|\bPAYME\b|"
    r"\bALIPAY\b|\bWECHAT\b|\bFPS\b|\bCASH\b|\bCHANGE(?:\s+DUE)?\b|"
    r"\bRECEIVED\b|\bCO-BRAND\b|\bBALANCE\b)"
)


@dataclass(frozen=True, slots=True)
class ReceiptLineItem:
    """Single parsed purchase line item from a receipt."""

    description: str
    amount: Decimal
    quantity: int = 1


@dataclass(frozen=True, slots=True)
class ParsedReceipt:
    """Structured privacy-safe output from an offline receipt text scan."""

    merchant: str | None
    occurred_on: date | None
    total_amount: Decimal | None
    currency: str
    items: tuple[ReceiptLineItem, ...]
    reference_no: str | None
    masked_text: str
    fingerprint: str | None
    suggested_note: str
    total_is_estimated: bool = False


def _normalize_text_preserve_lines(raw_text: str | Sequence[str]) -> str:
    joined = raw_text if isinstance(raw_text, str) else "\n".join(raw_text)
    normalized = unicodedata.normalize("NFKC", joined)
    normalized = normalized.replace("\r\n", "\n").replace("\r", "\n")
    lines = [line.strip() for line in normalized.split("\n")]
    return "\n".join(line for line in lines if line)


def mask_receipt_pii(text: str) -> str:
    """Redact sensitive PII (card numbers, Octopus IDs, phones, auth codes, holder names)."""
    if not text:
        return ""

    masked = text
    masked = _CARDHOLDER_RE.sub(r"\1****", masked)
    masked = _AUTH_CODE_RE.sub(r"\1: ****", masked)
    masked = _CARD_BRAND_TAIL_RE.sub(r"\1****", masked)
    masked = _FULL_CARD_RE.sub("****", masked)
    masked = _MASKED_CARD_RE.sub("****", masked)
    masked = _OCTOPUS_ID_RE.sub(r"\1****", masked)
    masked = _MEMBER_ID_RE.sub(r"\1****", masked)
    masked = _HK_INTL_PHONE_RE.sub("****", masked)
    masked = _PHONE_NEXT_LINE_RE.sub(r"\1****", masked)
    # Apply phone line rule twice in case a single line includes two phone numbers
    for _ in range(2):
        masked = _PHONE_CONTEXT_LINE_RE.sub(r"\1****", masked)
    return masked


def _normalize_fingerprint_part(value: str | None) -> str:
    if not value:
        return ""
    nfkc = unicodedata.normalize("NFKC", value).strip().lower()
    return re.sub(r"[\s\-_.,:;/'\"!?@#$%^&*()]+", "", nfkc)


def compute_receipt_fingerprint(
    *,
    merchant: str | None,
    occurred_on: date | None,
    total_amount: Decimal | None,
    reference_no: str | None = None,
) -> str | None:
    """Compute a deterministic SHA-256 Receipt Fingerprint without retaining raw receipt data."""
    if total_amount is None:
        return None
    q_amount = quantize_money(total_amount)
    norm_merchant = _normalize_fingerprint_part(merchant)
    norm_date = occurred_on.isoformat() if occurred_on is not None else ""
    norm_ref = _normalize_fingerprint_part(reference_no)
    canonical = f"v1|{norm_merchant}|{norm_date}|{q_amount}|{norm_ref}"
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def _detect_merchant_with_index(lines: Sequence[str]) -> tuple[str | None, int | None]:
    upper_lines = [line.upper() for line in lines[:8]]
    for canonical, keywords in _MERCHANT_ALIASES:
        for idx, line_upper in enumerate(upper_lines):
            if any(kw in line_upper for kw in keywords):
                return canonical, idx

    for idx, line in enumerate(lines[:5]):
        upper = line.upper()
        if (
            "****" in line
            or _DECORATIVE_LINE_RE.match(line)
            or _PURE_NUMBER_OR_PUNCT_RE.match(line)
            or _PLU_PREFIX_RE.match(line)
            or _NEGATIVE_DISCOUNT_TAIL_RE.search(line)
        ):
            continue
        if _ADDRESS_LINE_RE.search(line):
            continue
        if _contains_any(upper, _HEADER_SKIP_KEYWORDS):
            continue
        if _STRICT_PRICE_RE.search(line):
            continue
        if len(line) >= 2:
            return line[:80], idx
    return None, None


def _detect_merchant(lines: Sequence[str]) -> str | None:
    merchant, _ = _detect_merchant_with_index(lines)
    return merchant


def _extract_date(lines: Sequence[str]) -> date | None:
    for line in lines:
        for match in _DATE_CJK_RE.finditer(line):
            try:
                return date(int(match.group(1)), int(match.group(2)), int(match.group(3)))
            except ValueError:
                continue
        for match in _DATE_YMD_RE.finditer(line):
            try:
                return date(int(match.group(1)), int(match.group(2)), int(match.group(3)))
            except ValueError:
                continue
        for match in _DATE_DMY4_RE.finditer(line):
            first = int(match.group(1))
            second = int(match.group(2))
            year = int(match.group(3))
            if second <= 12:
                try:
                    return date(year, second, first)
                except ValueError:
                    pass
            if first <= 12:
                try:
                    return date(year, first, second)
                except ValueError:
                    pass
        for match in _DATE_DMY2_RE.finditer(line):
            try:
                return date(2000 + int(match.group(3)), int(match.group(2)), int(match.group(1)))
            except ValueError:
                continue
        for match in _DATE_DMY_COMPACT_RE.finditer(line):
            try:
                return date(int(match.group(3)), int(match.group(2)), int(match.group(1)))
            except ValueError:
                continue
    return None


def _extract_reference_no(lines: Sequence[str]) -> str | None:
    for line in lines:
        match = _REF_NO_RE.search(line)
        if match:
            candidate = match.group(1).strip()
            if "****" not in candidate:
                return candidate
    return None


_EU_DECIMAL_COMMA_RE = re.compile(r"^-?\d{1,3}(?:\.\d{3})*,\d{1,2}$|^-?\d+,\d{1,2}$")


def _normalize_decimal_token(raw_num: str) -> str | None:
    compact = re.sub(r"\s+", "", raw_num)
    if _INVALID_ZERO_THREE_DEC_RE.match(compact):
        return None
    if _DOT_THOUSANDS_RE.match(compact):
        return compact.replace(".", "")
    if _EU_DECIMAL_COMMA_RE.match(compact):
        return compact.replace(".", "").replace(",", ".")
    return compact.replace(",", "")


def _strip_trailing_tax_noise(line: str) -> str:
    return _TRAILING_TAX_NOTE_RE.sub("", line).strip()


def _parse_trailing_amount(line: str, *, allow_loose_integer: bool) -> tuple[Decimal, str] | None:
    cleaned = _strip_trailing_tax_noise(line)
    pattern = _LOOSE_TOTAL_PRICE_RE if allow_loose_integer else _STRICT_PRICE_RE
    match = pattern.search(cleaned)
    if match is None:
        return None
    raw_num = next((grp for grp in match.groups() if grp is not None), None)
    if raw_num is None:
        return None
    normalized_num = _normalize_decimal_token(raw_num)
    if normalized_num is None:
        return None
    try:
        dec = quantize_money(Decimal(normalized_num))
    except (InvalidOperation, ValueError):
        return None
    prefix = cleaned[: match.start()].strip()
    return dec, prefix


_CJK_SIMP_TO_TRAD_TABLE = str.maketrans(
    "总额计实应净销优节续现达余银联宝转数积权电话据发预缴舍统机湾圆领书税购买币韩",
    "總額計實應淨銷優節續現達餘銀聯寶轉數積權電話據發預繳捨統機灣圓領書稅購買幣韓",
)


def _contains_any(upper_line: str, keywords: Sequence[str]) -> bool:
    normalized = upper_line.translate(_CJK_SIMP_TO_TRAD_TABLE)
    return any(kw in normalized or kw in upper_line for kw in keywords)


_EU_EUR_CUES: tuple[str, ...] = (
    "MWST",
    "SUMME",
    "GESAMTBETRAG",
    "RUCKGELD",
    "RÜCKGELD",
    "KASSENBON",
    "ZAHLUNG",
    "NETTO",
    "BRUTTO",
    "TVA",
    "TOTAL TTC",
    "NET A PAYER",
    "EURO",
    "KASSABON",
    "BTW",
    "PIN BETALING",
    "TERUGGAVE",
    "REPUBLIC OF IRELAND",
    "DUBLIN",
    "WIEN",
    "BERLIN",
    "PARIS",
    "AMSTERDAM",
    "ROTTERDAM",
)
_JP_CUES: tuple[str, ...] = (
    "円",
    "税込",
    "消費税",
    "消費稅",
    "内税",
    "外税",
    "お預り",
    "お預かり",
    "お釣り",
    "おつり",
    "釣銭",
    "領収書",
    "領収年月日",
    "レシート",
    "株式会社",
)
_TW_CUES: tuple[str, ...] = (
    "統一發票",
    "統一超商",
    "電子發票證明聯",
    "新台幣",
    "新臺幣",
    "載具",
    "悠遊卡",
    "一卡通",
    "台北市",
    "臺北市",
    "新北市",
)
_CN_CUES: tuple[str, ...] = (
    "人民幣",
    "微信支付",
    "電子發票",
    "發票代碼",
    "實付金額",
)
_HK_CUES: tuple[str, ...] = (
    "八達通",
    "OCTOPUS",
    "轉數快",
    "PAYME",
    "香港",
    "HONG KONG",
    "九龍",
    "新界",
)
_KR_CUES: tuple[str, ...] = ("원", "합계", "결제금액", "부가세")
_US_CUES_COMPACT: tuple[str, ...] = (
    "SALESTAX",
    "STATETAX",
    "LOCALTAX",
    "CITYTAX",
    "COUNTYTAX",
    "MEALSTAX",
    "FOODTAX",
    "USMCDONALD",
    "MCDVOICE",
    "UNITEDSTATES",
    "TRADERJOE",
    "WALMART",
    "WHOLEFOODS",
    "WALGREENS",
    "CVSPHARMACY",
    "COSTCOWHOLESALE",
    "CHIPOTLE",
    "IN-N-OUT",
    "CHICK-FIL-A",
    "HOMEDEPOT",
    "DOLLARTREE",
)
_US_TAX_RATE_RE = re.compile(r"\bTAX\s*\d*\s*\(\s*\d+(?:\.\d+)?%\s*\)")
_US_STATE_ZIP_RE = re.compile(
    r"\b(?:AL|AK|AZ|AR|CA|CO|CT|DE|FL|GA|HI|ID|IL|IN|IA|KS|KY|LA|ME|MD|MA|MI|MN|MS|MO|"
    r"MT|NE|NV|NH|NJ|NM|NY|NC|ND|OH|OK|OR|PA|RI|SC|SD|TN|TX|UT|VT|VA|WA|WV|WI|WY|DC)"
    r"\s*,?\s*\d{5}(?:-\d{4})?\b"
)
_NON_US_TAX_MARKER_RE = re.compile(r"\b(?:VAT|GST|HST|PST)\b")
_US_MDY_DATE_RE = re.compile(
    r"(?:^|\D)(?:0?[1-9]|1[0-2])/(?:1[3-9]|2\d|3[01])/(?:19|20)\d{2}(?:\D|$)"
)


def detect_receipt_currency(lines: Sequence[str], *, default_currency: str = "HKD") -> str:
    """Infer ISO 4217 currency code from receipt OCR lines, falling back to `default_currency`."""
    fallback = default_currency.strip().upper() or "HKD"
    if not lines:
        return fallback

    joined = "\n".join(lines)
    upper = joined.upper()
    compact_upper = re.sub(r"\s+", "", upper)

    # 1. Explicit ISO codes & unambiguous prefixed currency symbols
    explicit_checks: tuple[tuple[str, str], ...] = (
        ("HKD", r"HK\$|\bHKD\b"),
        ("USD", r"US\$|USD\$|\bUSD\b"),
        ("TWD", r"NT\$|\bTWD\b|\bNTD\b"),
        ("SGD", r"SG?\$|\bSGD\b"),
        ("AUD", r"AU?\$|\bAUD\b"),
        ("CAD", r"CA?\$|\bCAD\b"),
        ("EUR", r"€|\bEUR\b"),
        ("GBP", r"£|\bGBP\b"),
        ("KRW", r"₩|\bKRW\b"),
        ("JPY", r"JP¥|\bJPY\b"),
        ("CNY", r"CN¥|\bCNY\b|\bRMB\b"),
    )
    for code, pat in explicit_checks:
        if re.search(pat, upper):
            return code

    # 2. Disambiguate ¥ (JPY vs CNY) and strong regional cues
    has_jp = _contains_any(upper, _JP_CUES)
    has_cn = _contains_any(upper, _CN_CUES)
    if "¥" in joined:
        if has_jp:
            return "JPY"
        if has_cn:
            return "CNY"
        if re.search(r"¥\s*\d+(?:,\d{3})*(?:\s|$|[（(])", joined):
            return "JPY"
        return "CNY"

    if has_jp:
        return "JPY"
    if _contains_any(upper, _TW_CUES):
        return "TWD"
    if _contains_any(upper, _KR_CUES):
        return "KRW"
    if _contains_any(upper, _EU_EUR_CUES):
        return "EUR"
    if re.search(r"\bVAT\b", upper) and any(
        kw in upper
        for kw in ("UNITED KINGDOM", "LONDON", "POUND", "TESCO", "SAINSBURY", "WAITROSE")
    ):
        return "GBP"
    if _contains_any(upper, _HK_CUES):
        return "HKD"
    if not _NON_US_TAX_MARKER_RE.search(upper):
        if _US_TAX_RATE_RE.search(upper) or _US_STATE_ZIP_RE.search(upper):
            return "USD"
        if any(kw in compact_upper for kw in _US_CUES_COMPACT):
            return "USD"
        if not _CJK_CHAR_RE.search(joined):
            if re.search(r"\bTAX(?:\s*\d+)?\b", upper) and (
                "SUBTOTAL" in compact_upper or "TOTAL" in compact_upper
            ):
                return "USD"
            if _US_MDY_DATE_RE.search(upper):
                return "USD"
    if has_cn:
        return "CNY"
    return fallback


def _is_payment_footer_line(line: str) -> bool:
    return bool(
        _contains_any(line.upper(), _PAYMENT_FOOTER_CJK) or _PAYMENT_FOOTER_ASCII_RE.search(line)
    )


def _find_first_payment_idx(lines: Sequence[str]) -> int | None:
    seen_priced_line = False
    for idx, line in enumerate(lines):
        if seen_priced_line and _is_payment_footer_line(line):
            return idx
        parsed = _parse_trailing_amount(line, allow_loose_integer=False)
        if parsed is not None and parsed[0] > ZERO:
            seen_priced_line = True
    return None


def _extract_payment_amount(lines: Sequence[str], payment_idx: int | None) -> Decimal | None:
    if payment_idx is None:
        return None
    parsed = _parse_trailing_amount(lines[payment_idx], allow_loose_integer=True)
    if parsed is not None and parsed[0] > ZERO:
        return parsed[0]
    if payment_idx + 1 < len(lines):
        next_parsed = _parse_trailing_amount(lines[payment_idx + 1], allow_loose_integer=False)
        if next_parsed is not None and next_parsed[0] > ZERO and not next_parsed[1]:
            return next_parsed[0]
    return None


def _has_total_keyword(upper_line: str) -> bool:
    return _contains_any(upper_line, _TOTAL_KEYWORDS)


def _find_total_by_keywords(
    lines: Sequence[str],
    keywords: Sequence[str],
    *,
    exclude_subtotals: bool,
    allow_tax_note: bool = False,
) -> tuple[Decimal, int] | None:
    """Scan bottom-up for an amount associated with any keyword in `keywords`."""
    for idx in range(len(lines) - 1, -1, -1):
        upper = lines[idx].upper()
        if not _contains_any(upper, keywords):
            continue
        if exclude_subtotals and _contains_any(upper, _SUBTOTAL_KEYWORDS):
            continue
        if _contains_any(upper, _NON_TOTAL_EXCLUSIONS):
            continue
        if (
            not allow_tax_note
            and _contains_any(upper, _TAX_ONLY_KEYWORDS)
            and not _has_total_keyword(upper)
        ):
            continue

        parsed = _parse_trailing_amount(lines[idx], allow_loose_integer=True)
        if parsed is not None and parsed[0] > ZERO:
            return parsed[0], idx

        # Handle OCR splitting keyword and amount across adjacent lines
        if idx + 1 < len(lines):
            next_upper = lines[idx + 1].upper()
            if not _contains_any(next_upper, _NON_TOTAL_EXCLUSIONS) and not (
                _contains_any(next_upper, _TAX_ONLY_KEYWORDS) and not _has_total_keyword(next_upper)
            ):
                next_parsed = _parse_trailing_amount(lines[idx + 1], allow_loose_integer=False)
                if next_parsed is not None and next_parsed[0] > ZERO and not next_parsed[1]:
                    return next_parsed[0], idx
    return None


def _resolve_summary_boundary(lines: Sequence[str], total_idx: int) -> int:
    """Walk up from matched total line to include gross/discount lines before summary divider."""
    boundary = total_idx
    min_idx = max(0, total_idx - 6)
    summary_keywords = (
        *_TOTAL_KEYWORDS,
        *_SUBTOTAL_KEYWORDS,
        *_SUMMARY_ONLY_KEYWORDS,
        *_TAX_ONLY_KEYWORDS,
        *_NON_TOTAL_EXCLUSIONS,
    )
    for idx in range(total_idx - 1, min_idx - 1, -1):
        line = lines[idx]
        if _DECORATIVE_LINE_RE.match(line):
            return idx
        upper = line.upper()
        if _contains_any(upper, summary_keywords):
            boundary = idx
            continue
        trailing = _parse_trailing_amount(line, allow_loose_integer=False)
        if trailing is not None and trailing[0] < ZERO:
            boundary = idx
            continue
        break
    return boundary


def _extract_total_and_boundary(
    lines: Sequence[str],
) -> tuple[Decimal | None, int]:
    """Return (total_amount, summary_start_index) prioritizing Net Payable over Gross Total."""
    net_match = _find_total_by_keywords(lines, _NET_TOTAL_KEYWORDS, exclude_subtotals=True)
    if net_match is not None:
        return net_match[0], _resolve_summary_boundary(lines, net_match[1])

    gross_match = _find_total_by_keywords(lines, _GROSS_TOTAL_KEYWORDS, exclude_subtotals=True)
    if gross_match is not None:
        gross_amount, gross_idx = gross_match
        tail_amounts: list[Decimal] = []
        for after_line in lines[gross_idx + 1 : min(len(lines), gross_idx + 7)]:
            parsed_tail = _parse_trailing_amount(after_line, allow_loose_integer=False)
            if parsed_tail is not None:
                tail_amounts.append(parsed_tail[0])
        discounts = [amt for amt in tail_amounts if amt < ZERO]
        positives = [amt for amt in tail_amounts if amt > ZERO]
        for disc in discounts:
            reconciled = quantize_money(gross_amount + disc)
            if reconciled > ZERO and reconciled in positives:
                return reconciled, _resolve_summary_boundary(lines, gross_idx)
        return gross_amount, _resolve_summary_boundary(lines, gross_idx)

    sub_match = _find_total_by_keywords(lines, _SUBTOTAL_KEYWORDS, exclude_subtotals=False)
    if sub_match is not None:
        return sub_match[0], _resolve_summary_boundary(lines, sub_match[1])

    fallback_amt_match = _find_total_by_keywords(
        lines,
        _FALLBACK_AMOUNT_KEYWORDS,
        exclude_subtotals=True,
        allow_tax_note=True,
    )
    if fallback_amt_match is not None:
        return fallback_amt_match[0], _resolve_summary_boundary(lines, fallback_amt_match[1])

    first_payment_idx = _find_first_payment_idx(lines)
    search_end = first_payment_idx if first_payment_idx is not None else len(lines)
    pay_amt = _extract_payment_amount(lines, first_payment_idx)

    div_idx: int | None = None
    for idx in range(search_end - 1, 0, -1):
        if _DECORATIVE_LINE_RE.match(lines[idx]):
            div_idx = idx
            break

    if div_idx is not None:
        pre_pos: list[Decimal] = []
        pre_all: list[Decimal] = []
        for pre_line in lines[:div_idx]:
            parsed_pre = _parse_trailing_amount(pre_line, allow_loose_integer=False)
            if parsed_pre is not None:
                pre_all.append(parsed_pre[0])
                if parsed_pre[0] > ZERO:
                    pre_pos.append(parsed_pre[0])

        section = lines[div_idx + 1 : search_end]
        sec_all: list[Decimal] = []
        sec_pos: list[Decimal] = []
        sec_neg: list[Decimal] = []
        for sec_line in section:
            parsed_sec = _parse_trailing_amount(sec_line, allow_loose_integer=False)
            if parsed_sec is not None:
                sec_all.append(parsed_sec[0])
                if parsed_sec[0] > ZERO:
                    sec_pos.append(parsed_sec[0])
                elif parsed_sec[0] < ZERO:
                    sec_neg.append(parsed_sec[0])

        if pre_pos:
            if first_payment_idx is not None and not sec_all:
                return None, div_idx

            pre_sum = quantize_money(sum(pre_pos, start=ZERO))
            pre_net_sum = quantize_money(sum(pre_all, start=ZERO))

            if len(sec_pos) == 1 and len(section) <= 4:
                cand = sec_pos[0]
                if (
                    cand == pre_sum
                    or (pre_net_sum > ZERO and cand == pre_net_sum)
                    or (pay_amt is not None and cand == pay_amt)
                ):
                    return cand, div_idx
            elif len(sec_pos) == 2 and sec_neg and len(section) <= 5:
                gross, net = sec_pos[0], sec_pos[1]
                if any(quantize_money(gross + d) == net for d in sec_neg) and (
                    gross == pre_sum or pay_amt == net
                ):
                    return net, div_idx

    return None, search_end


def _is_non_item_continuation_line(line: str) -> bool:
    if "****" in line:
        return True
    if _PURE_NUMBER_OR_PUNCT_RE.match(line):
        return True
    if _ADDRESS_LINE_RE.search(line):
        return True
    if _REF_NO_RE.search(line):
        return True
    return any(
        pattern.search(line)
        for pattern in (
            _DATE_CJK_RE,
            _DATE_YMD_RE,
            _DATE_DMY4_RE,
            _DATE_DMY2_RE,
            _DATE_DMY_COMPACT_RE,
        )
    )


def _join_wrapped_desc(parts: Sequence[str]) -> str:
    merged = ""
    for raw_part in parts:
        part = raw_part.strip()
        if not part:
            continue
        if not merged:
            merged = part
        elif (
            merged[-1].isascii()
            and merged[-1].isalnum()
            and part[0].isascii()
            and part[0].isalnum()
        ):
            merged = f"{merged} {part}"
        else:
            merged = f"{merged}{part}"
    return merged


def _extract_items(
    lines: Sequence[str],
    boundary_idx: int,
    *,
    merchant_line_idx: int | None = None,
) -> tuple[ReceiptLineItem, ...]:
    items: list[ReceiptLineItem] = []
    pending_desc_parts: list[str] = []
    excluded_keywords = (
        *_NON_TOTAL_EXCLUSIONS,
        *_TAX_ONLY_KEYWORDS,
        *_TOTAL_KEYWORDS,
        *_SUBTOTAL_KEYWORDS,
        *_SUMMARY_ONLY_KEYWORDS,
    )
    for idx, line in enumerate(lines[:boundary_idx]):
        upper = line.upper()
        if (
            idx == merchant_line_idx
            or _DECORATIVE_LINE_RE.match(line)
            or _contains_any(upper, excluded_keywords)
            or _contains_any(upper, _HEADER_SKIP_KEYWORDS)
        ):
            pending_desc_parts.clear()
            continue

        parsed = _parse_trailing_amount(line, allow_loose_integer=False)
        if parsed is None:
            if _is_non_item_continuation_line(line):
                pending_desc_parts.clear()
                continue
            chunk = re.sub(r"\s+", " ", line).strip(" -*·:")
            if chunk:
                pending_desc_parts.append(chunk)
                pending_desc_parts = pending_desc_parts[-2:]
            continue

        prefix_parts = list(pending_desc_parts)
        pending_desc_parts.clear()
        amount, raw_desc = parsed
        if amount <= ZERO or (not raw_desc and not prefix_parts):
            continue

        qty = 1
        desc = _UNIT_PRICE_SUFFIX_RE.sub("", raw_desc).strip()
        sub_qty = _STANDALONE_QTY_RE.match(desc) if (not prefix_parts and desc) else None
        if sub_qty:
            qty_raw = sub_qty.group(1) or sub_qty.group(2) or sub_qty.group(3)
            unit_qty = max(1, int(qty_raw))
            if (
                items
                and items[-1].quantity == 1
                and quantize_money(amount * unit_qty) == items[-1].amount
            ):
                items[-1] = ReceiptLineItem(
                    description=items[-1].description,
                    amount=items[-1].amount,
                    quantity=unit_qty,
                )
            continue
        standalone_qty = _STANDALONE_QTY_RE.match(desc) if (prefix_parts and desc) else None
        if standalone_qty:
            qty_raw = standalone_qty.group(1) or standalone_qty.group(2) or standalone_qty.group(3)
            qty = max(1, int(qty_raw))
            desc = ""
        else:
            prefix_match = _QTY_PREFIX_RE.match(desc)
            if prefix_match:
                qty_raw = prefix_match.group(1) or prefix_match.group(2)
                qty = max(1, int(qty_raw))
                desc = desc[prefix_match.end() :].strip()
            else:
                suffix_match = _QTY_SUFFIX_RE.search(desc)
                if suffix_match:
                    qty = max(1, int(suffix_match.group(1)))
                    desc = desc[: suffix_match.start()].strip()
                else:
                    col_match = _QTY_COLUMN_RE.search(desc)
                    if col_match:
                        qty = max(1, int(col_match.group(1)))
                        desc = desc[: col_match.start()].strip()

        full_desc = _join_wrapped_desc([*prefix_parts, desc])
        full_desc = re.sub(r"\s+", " ", full_desc).strip(" -*·:")
        if not full_desc or full_desc == "****":
            continue
        items.append(ReceiptLineItem(description=full_desc[:100], amount=amount, quantity=qty))
    return tuple(items)


def _build_suggested_note(
    merchant: str | None,
    items: Sequence[ReceiptLineItem],
) -> str:
    if not items:
        return (merchant or "掃描收據支出")[:200]
    preview_names = "、".join(item.description for item in items[:2])
    suffix = f"等 {len(items)} 項" if len(items) > 2 else ""
    if merchant:
        note = f"{merchant} - {preview_names}{suffix}"
    else:
        note = f"{preview_names}{suffix}"
    return note[:200]


_DATE_PATTERNS = (
    _DATE_CJK_RE,
    _DATE_YMD_RE,
    _DATE_DMY4_RE,
    _DATE_DMY2_RE,
    _DATE_DMY_COMPACT_RE,
)
_DISCOUNT_SKIP_KEYWORDS: tuple[str, ...] = (
    *_HEADER_SKIP_KEYWORDS,
    *_TAX_ONLY_KEYWORDS,
    "BALANCE",
    "餘額",
    "余额",
    "CHANGE",
    "找續",
    "找零",
    "RUCKGELD",
    "RÜCKGELD",
    "お釣り",
    "おつり",
    "釣銭",
    "TENDER",
)


def _sum_pre_boundary_discounts(lines: Sequence[str], boundary_idx: int) -> Decimal:
    """Sum negative item-level discount lines (e.g. `-28`, `-64`) before the summary section."""
    total_disc = ZERO
    for line in lines[:boundary_idx]:
        if "****" in line or _DECORATIVE_LINE_RE.match(line):
            continue
        if _ADDRESS_LINE_RE.search(line) or _REF_NO_RE.search(line):
            continue
        if any(pattern.search(line) for pattern in _DATE_PATTERNS):
            continue
        if _contains_any(line.upper(), _DISCOUNT_SKIP_KEYWORDS):
            continue
        match = _NEGATIVE_DISCOUNT_TAIL_RE.search(line)
        if match is None:
            continue
        normalized_num = _normalize_decimal_token(match.group(1))
        if normalized_num is None:
            continue
        try:
            amt = quantize_money(Decimal(normalized_num))
        except (InvalidOperation, ValueError):
            continue
        if ZERO < amt < Decimal("100000"):
            total_disc -= amt
    return quantize_money(total_disc)


def parse_receipt_text(
    raw_text: str | Sequence[str],
    *,
    currency: str = "HKD",
) -> ParsedReceipt:
    """Parse OCR lines or pasted receipt text into a PII-masked, Decimal-exact ParsedReceipt."""
    cleaned_currency = currency.strip().upper() or "HKD"
    normalized = _normalize_text_preserve_lines(raw_text)
    masked_text = mask_receipt_pii(normalized)

    lines = [line.strip() for line in masked_text.split("\n") if line.strip()]
    if not lines:
        return ParsedReceipt(
            merchant=None,
            occurred_on=None,
            total_amount=None,
            currency=cleaned_currency,
            items=(),
            reference_no=None,
            masked_text="",
            fingerprint=None,
            suggested_note="掃描收據支出",
        )

    detected_currency = detect_receipt_currency(lines, default_currency=cleaned_currency)
    merchant, merchant_line_idx = _detect_merchant_with_index(lines)
    occurred_on = _extract_date(lines)
    reference_no = _extract_reference_no(lines)
    total_amount, boundary_idx = _extract_total_and_boundary(lines)
    items = _extract_items(lines, boundary_idx, merchant_line_idx=merchant_line_idx)

    discount_sum = _sum_pre_boundary_discounts(lines, boundary_idx)
    items_gross_sum = (
        quantize_money(sum((item.amount for item in items), start=ZERO)) if items else ZERO
    )
    items_net_sum = (
        quantize_money(items_gross_sum + discount_sum)
        if quantize_money(items_gross_sum + discount_sum) > ZERO
        else items_gross_sum
    )

    if total_amount is not None:
        if detected_currency in ("JPY", "KRW") and total_amount < Decimal("1.00"):
            total_amount = None
        elif len(items) >= 2 and items_net_sum > ZERO:
            max_item = max(item.amount for item in items)
            if total_amount < max_item and total_amount < quantize_money(
                items_net_sum * Decimal("0.50")
            ):
                total_amount = None

    if total_amount is None and len(items) >= 2:
        prev_sum = quantize_money(sum((item.amount for item in items[:-1]), start=ZERO))
        last_item = items[-1]
        first_payment_idx = _find_first_payment_idx(lines)
        pay_amt = _extract_payment_amount(lines, first_payment_idx)
        if last_item.amount == prev_sum and (
            (pay_amt is not None and pay_amt == last_item.amount)
            or (len(items) >= 3 and len(last_item.description) <= 4)
        ):
            total_amount = last_item.amount
            items = items[:-1]

    total_is_estimated = False
    if total_amount is None and items:
        updated_gross = quantize_money(sum((item.amount for item in items), start=ZERO))
        candidate_net = quantize_money(updated_gross + discount_sum)
        total_amount = candidate_net if candidate_net > ZERO else updated_gross
        total_is_estimated = True

    fingerprint = compute_receipt_fingerprint(
        merchant=merchant,
        occurred_on=occurred_on,
        total_amount=total_amount,
        reference_no=reference_no,
    )
    suggested_note = _build_suggested_note(merchant, items)

    return ParsedReceipt(
        merchant=merchant,
        occurred_on=occurred_on,
        total_amount=total_amount,
        currency=detected_currency,
        items=items,
        reference_no=reference_no,
        masked_text=masked_text,
        fingerprint=fingerprint,
        suggested_note=suggested_note,
        total_is_estimated=total_is_estimated,
    )
