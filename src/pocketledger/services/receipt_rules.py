"""Application service layer for Merchant Category Rules and auto-categorization."""

from dataclasses import dataclass
from datetime import datetime

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from pocketledger.db.models import Category, CategoryType, MerchantCategoryRule
from pocketledger.domain.errors import ConflictError, NotFoundError, ValidationError

DEFAULT_MERCHANT_RULES: tuple[tuple[str, str], ...] = (
    ("惠康", "日用"),
    ("wellcome", "日用"),
    ("百佳", "日用"),
    ("parknshop", "日用"),
    ("taste", "日用"),
    ("fusion", "日用"),
    ("aeon", "日用"),
    ("donki", "日用"),
    ("hktvmall", "日用"),
    ("萬寧", "日用"),
    ("mannings", "日用"),
    ("屈臣氏", "日用"),
    ("watsons", "日用"),
    ("7-eleven", "餐飲"),
    ("7-11", "餐飲"),
    ("ok便利店", "餐飲"),
    ("circle k", "餐飲"),
    ("麥當勞", "餐飲"),
    ("mcdonald", "餐飲"),
    ("大家樂", "餐飲"),
    ("大快活", "餐飲"),
    ("美心", "餐飲"),
    ("starbucks", "餐飲"),
    ("星巴克", "餐飲"),
    ("pacific coffee", "餐飲"),
    ("港鐵", "交通"),
    ("mtr", "交通"),
    ("九巴", "交通"),
    ("uber", "交通"),
    ("ikea", "居家"),
    ("宜家", "居家"),
    ("uniqlo", "購物"),
    ("decathlon", "購物"),
)


@dataclass(frozen=True, slots=True)
class MerchantRuleView:
    """Merchant keyword auto-categorization rule enriched with Category name."""

    id: int
    keyword: str
    category_id: int
    category_name: str
    priority: int
    is_system: bool
    created_at: datetime
    updated_at: datetime


def _hydrate_rules(db: Session, rows: list[MerchantCategoryRule]) -> list[MerchantRuleView]:
    if not rows:
        return []
    cat_ids = {r.category_id for r in rows}
    cat_names = dict(
        db.execute(select(Category.id, Category.name).where(Category.id.in_(cat_ids))).all()
    )
    return [
        MerchantRuleView(
            id=r.id,
            keyword=r.keyword,
            category_id=r.category_id,
            category_name=cat_names.get(r.category_id, ""),
            priority=r.priority,
            is_system=r.is_system,
            created_at=r.created_at,
            updated_at=r.updated_at,
        )
        for r in rows
    ]


def seed_default_merchant_rules(db: Session) -> int:
    """Idempotently seed built-in HK merchant keyword rules without touching custom rules."""
    expense_cats = (
        db.execute(
            select(Category).where(
                Category.category_type == CategoryType.EXPENSE.value,
                Category.is_archived.is_(False),
            )
        )
        .scalars()
        .all()
    )
    cat_id_by_name = {cat.name: cat.id for cat in expense_cats}
    if not cat_id_by_name:
        return 0

    existing_keywords = {
        str(kw).strip().lower() for kw in db.execute(select(MerchantCategoryRule.keyword)).scalars()
    }
    created = 0
    for keyword, cat_name in DEFAULT_MERCHANT_RULES:
        cat_id = cat_id_by_name.get(cat_name)
        if cat_id is None:
            continue
        norm_kw = keyword.strip().lower()
        if norm_kw in existing_keywords:
            continue
        db.add(
            MerchantCategoryRule(
                keyword=keyword,
                category_id=cat_id,
                priority=100,
                is_system=True,
            )
        )
        existing_keywords.add(norm_kw)
        created += 1

    if created > 0:
        db.commit()
    return created


def list_merchant_rules(db: Session) -> list[MerchantRuleView]:
    """List Merchant Category Rules ordered by priority desc and keyword asc."""
    rows = list(
        db.execute(
            select(MerchantCategoryRule).order_by(
                MerchantCategoryRule.priority.desc(),
                MerchantCategoryRule.is_system.asc(),
                MerchantCategoryRule.keyword.asc(),
            )
        )
        .scalars()
        .all()
    )
    return _hydrate_rules(db, rows)


def create_merchant_rule(
    db: Session,
    *,
    keyword: str,
    category_id: int,
    priority: int = 200,
) -> MerchantRuleView:
    """Create a user-defined Merchant Category Rule targeting an active Expense Category."""
    cleaned = keyword.strip()
    if not cleaned:
        raise ValidationError("商戶關鍵字不可為空。")
    if len(cleaned) > 80:
        raise ValidationError("商戶關鍵字不可超過 80 個字元。")

    category = db.get(Category, category_id)
    if category is None:
        raise NotFoundError(f"找不到分類（ID: {category_id}）。")
    if category.is_archived:
        raise ValidationError("已封存的分類無法用於自動分類規則。")
    if category.category_type != CategoryType.EXPENSE.value:
        raise ValidationError("收據自動分類規則僅支援支出分類。")

    dup = db.execute(
        select(MerchantCategoryRule).where(
            func.lower(MerchantCategoryRule.keyword) == cleaned.lower()
        )
    ).scalar_one_or_none()
    if dup is not None:
        raise ConflictError(f"關鍵字「{cleaned}」的分類規則已存在。")

    rule = MerchantCategoryRule(
        keyword=cleaned,
        category_id=category.id,
        priority=priority,
        is_system=False,
    )
    db.add(rule)
    db.commit()
    db.refresh(rule)
    return _hydrate_rules(db, [rule])[0]


def delete_merchant_rule(db: Session, rule_id: int) -> None:
    """Delete a Merchant Category Rule by ID."""
    rule = db.get(MerchantCategoryRule, rule_id)
    if rule is None:
        raise NotFoundError(f"找不到商戶分類規則（ID: {rule_id}）。")
    db.delete(rule)
    db.commit()


def suggest_category_for_receipt(
    db: Session,
    *,
    merchant: str | None,
    text: str,
) -> tuple[int | None, str | None, str | None]:
    """Resolve best matching active Expense Category for a scanned receipt."""
    active_cats = {
        cat.id: cat
        for cat in db.execute(
            select(Category).where(
                Category.category_type == CategoryType.EXPENSE.value,
                Category.is_archived.is_(False),
            )
        )
        .scalars()
        .all()
    }
    if not active_cats:
        return None, None, None

    rules = list(
        db.execute(
            select(MerchantCategoryRule).order_by(
                MerchantCategoryRule.priority.desc(),
                MerchantCategoryRule.id.asc(),
            )
        )
        .scalars()
        .all()
    )
    rules.sort(key=lambda r: (-r.priority, -len(r.keyword), r.id))

    merchant_lower = (merchant or "").lower()
    text_lower = text.lower()

    for rule in rules:
        if rule.category_id not in active_cats:
            continue
        kw_lower = rule.keyword.strip().lower()
        if kw_lower and kw_lower in merchant_lower:
            cat = active_cats[rule.category_id]
            return cat.id, cat.name, rule.keyword

    for rule in rules:
        if rule.category_id not in active_cats:
            continue
        kw_lower = rule.keyword.strip().lower()
        if kw_lower and kw_lower in text_lower:
            cat = active_cats[rule.category_id]
            return cat.id, cat.name, rule.keyword

    fallback = next((c for c in active_cats.values() if c.name == "其他"), None) or next(
        iter(active_cats.values())
    )
    return fallback.id, fallback.name, None
