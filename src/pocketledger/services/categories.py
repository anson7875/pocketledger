"""Application service layer for Category management and default seeding."""

from sqlalchemy import func, inspect, select
from sqlalchemy.orm import Session

from pocketledger.db.models import Category, CategoryType, RecurringRule, Transaction
from pocketledger.domain.errors import (
    ConflictError,
    NotFoundError,
    ResourceInUseError,
    ValidationError,
)

DEFAULT_EXPENSE_CATEGORIES: tuple[str, ...] = (
    "餐飲",
    "交通",
    "購物",
    "日用",
    "娛樂",
    "居家",
    "醫療",
    "其他",
)

DEFAULT_INCOME_CATEGORIES: tuple[str, ...] = (
    "薪資",
    "獎金",
    "兼職",
    "利息",
    "其他",
)


def seed_default_categories(db: Session) -> int:
    """Idempotently seed Traditional Chinese default Expense and Income Categories."""
    existing = set(db.execute(select(Category.category_type, Category.name)).all())
    added = 0

    for cat_type, names in (
        (CategoryType.EXPENSE.value, DEFAULT_EXPENSE_CATEGORIES),
        (CategoryType.INCOME.value, DEFAULT_INCOME_CATEGORIES),
    ):
        for name in names:
            if (cat_type, name) not in existing:
                db.add(
                    Category(
                        name=name,
                        category_type=cat_type,
                        is_system=True,
                        is_archived=False,
                    )
                )
                added += 1

    if added > 0:
        db.commit()
    return added


def count_category_transactions(db: Session, category_id: int) -> int:
    """Return how many transactions reference this Category."""
    if not inspect(db.get_bind()).has_table("transactions"):
        return 0
    result = db.execute(
        select(func.count()).select_from(Transaction).where(Transaction.category_id == category_id)
    ).scalar_one()
    return int(result)


def _get_category_row(db: Session, category_id: int) -> Category:
    category = db.get(Category, category_id)
    if category is None:
        raise NotFoundError(f"找不到分類（ID: {category_id}）。")
    return category


def _normalize_name(name: str) -> str:
    cleaned = name.strip()
    if not cleaned:
        raise ValidationError("分類名稱不可為空。")
    if len(cleaned) > 60:
        raise ValidationError("分類名稱不可超過 60 個字元。")
    return cleaned


def list_categories(
    db: Session,
    *,
    category_type: CategoryType | None = None,
    include_archived: bool = False,
) -> list[Category]:
    """List Categories filtered optionally by type and archive status."""
    stmt = select(Category).order_by(
        Category.category_type.asc(),
        Category.is_archived.asc(),
        Category.id.asc(),
    )
    if category_type is not None:
        stmt = stmt.where(Category.category_type == category_type.value)
    if not include_archived:
        stmt = stmt.where(Category.is_archived.is_(False))
    return list(db.execute(stmt).scalars().all())


def get_category(db: Session, category_id: int) -> Category:
    """Fetch a single Category by ID."""
    return _get_category_row(db, category_id)


def create_category(
    db: Session,
    *,
    name: str,
    category_type: CategoryType,
    is_system: bool = False,
) -> Category:
    """Create a new Category if its (category_type, name) does not exist."""
    cleaned_name = _normalize_name(name)
    existing = db.execute(
        select(Category).where(
            Category.category_type == category_type.value,
            Category.name == cleaned_name,
        )
    ).scalar_one_or_none()
    if existing is not None:
        raise ConflictError(f"分類「{cleaned_name}」已存在。")

    category = Category(
        name=cleaned_name,
        category_type=category_type.value,
        is_system=is_system,
        is_archived=False,
    )
    db.add(category)
    db.commit()
    db.refresh(category)
    return category


def update_category(
    db: Session,
    category_id: int,
    *,
    name: str | None = None,
    is_archived: bool | None = None,
) -> Category:
    """Rename or archive/unarchive an existing Category."""
    category = _get_category_row(db, category_id)

    if name is not None:
        cleaned_name = _normalize_name(name)
        dup = db.execute(
            select(Category).where(
                Category.category_type == category.category_type,
                Category.name == cleaned_name,
                Category.id != category_id,
            )
        ).scalar_one_or_none()
        if dup is not None:
            raise ConflictError(f"分類「{cleaned_name}」已存在。")
        category.name = cleaned_name

    if is_archived is not None:
        category.is_archived = is_archived

    db.commit()
    db.refresh(category)
    return category


def archive_category(db: Session, category_id: int) -> Category:
    """Archive a Category while preserving historical Transaction references."""
    return update_category(db, category_id, is_archived=True)


def unarchive_category(db: Session, category_id: int) -> Category:
    """Restore an archived Category to active status."""
    return update_category(db, category_id, is_archived=False)


def delete_category(db: Session, category_id: int) -> None:
    """Hard-delete an unused Category; reject if referenced by any Transaction or rule."""
    category = _get_category_row(db, category_id)
    if count_category_transactions(db, category_id) > 0:
        raise ResourceInUseError("此分類已有交易紀錄，無法刪除，請改用封存。")
    recurring_refs = int(
        db.execute(
            select(func.count())
            .select_from(RecurringRule)
            .where(RecurringRule.category_id == category_id)
        ).scalar_one()
    )
    if recurring_refs > 0:
        raise ResourceInUseError("此分類尚有定期收支規則使用中，無法刪除，請改用封存。")

    db.delete(category)
    db.commit()
