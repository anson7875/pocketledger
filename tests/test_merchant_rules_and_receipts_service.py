"""Service-layer integration tests for Merchant Category Rules and Receipt Fingerprints."""

from datetime import date
from decimal import Decimal

import pytest
from sqlalchemy.orm import Session

from pocketledger.db.models import AccountType, CategoryType
from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.domain.errors import ConflictError, NotFoundError, ValidationError
from pocketledger.services import accounts as account_service
from pocketledger.services import backup as backup_service
from pocketledger.services import categories as category_service
from pocketledger.services import demo as demo_service
from pocketledger.services import receipt_rules as rule_service
from pocketledger.services import receipts as receipt_service


def _open_session(test_db_url: str) -> Session:
    engine = create_db_engine(test_db_url)
    factory = create_session_factory(engine)
    return factory()


def test_seed_default_merchant_rules_is_idempotent(test_db_url: str) -> None:
    """Seeding built-in HK merchant rules creates defaults once and skips on repeat."""
    db = _open_session(test_db_url)
    try:
        category_service.seed_default_categories(db)
        first_count = rule_service.seed_default_merchant_rules(db)
        second_count = rule_service.seed_default_merchant_rules(db)
        rules = rule_service.list_merchant_rules(db)
    finally:
        db.close()

    assert first_count == len(rule_service.DEFAULT_MERCHANT_RULES)
    assert second_count == 0
    by_kw = {r.keyword: r.category_name for r in rules}
    assert by_kw["惠康"] == "日用"
    assert by_kw["7-eleven"] == "餐飲"
    assert by_kw["港鐵"] == "交通"


def test_custom_rule_priority_validation_and_other_fallback(test_db_url: str) -> None:
    """Custom rules outrank built-ins, invalid rules raise, and unknown merchants hit 其他."""
    db = _open_session(test_db_url)
    try:
        category_service.seed_default_categories(db)
        rule_service.seed_default_merchant_rules(db)
        expense_cats = {
            c.name: c
            for c in category_service.list_categories(db, category_type=CategoryType.EXPENSE)
        }
        income_cats = category_service.list_categories(db, category_type=CategoryType.INCOME)

        with pytest.raises(ValidationError):
            rule_service.create_merchant_rule(
                db, keyword="   ", category_id=expense_cats["購物"].id
            )
        with pytest.raises(ValidationError):
            rule_service.create_merchant_rule(db, keyword="Custom", category_id=income_cats[0].id)
        with pytest.raises(ConflictError):
            rule_service.create_merchant_rule(
                db, keyword="WELLCOME", category_id=expense_cats["購物"].id
            )

        custom = rule_service.create_merchant_rule(
            db,
            keyword="wellcome express",
            category_id=expense_cats["購物"].id,
            priority=200,
        )
        assert not custom.is_system

        cat_id, cat_name, matched_kw = rule_service.suggest_category_for_receipt(
            db,
            merchant="Wellcome Express Mong Kok",
            text="Wellcome Express Mong Kok\nTOTAL HK$68.00",
        )
        assert cat_id == expense_cats["購物"].id
        assert cat_name == "購物"
        assert matched_kw == "wellcome express"

        fallback_id, fallback_name, fallback_kw = rule_service.suggest_category_for_receipt(
            db,
            merchant="Unknown Indie Bookshop",
            text="Unknown Indie Bookshop\nTOTAL HK$120.00",
        )
        assert fallback_id == expense_cats["其他"].id
        assert fallback_name == "其他"
        assert fallback_kw is None

        rule_service.delete_merchant_rule(db, custom.id)
        with pytest.raises(NotFoundError):
            rule_service.delete_merchant_rule(db, custom.id)
    finally:
        db.close()


def test_duplicate_fingerprint_warns_without_blocking_and_backup_preserves(
    test_db_url: str,
) -> None:
    """Duplicate fingerprint populates duplicate_match warning, still saves, and backs up."""
    db = _open_session(test_db_url)
    try:
        category_service.seed_default_categories(db)
        rule_service.seed_default_merchant_rules(db)
        acc = account_service.create_account(
            db,
            name="Cash Wallet",
            account_type=AccountType.CASH,
            currency="HKD",
            initial_balance=Decimal("500.00"),
            is_default=True,
        )
        shopping_cat = next(
            c
            for c in category_service.list_categories(db, category_type=CategoryType.EXPENSE)
            if c.name == "購物"
        )
        custom_rule = rule_service.create_merchant_rule(
            db, keyword="Sogo", category_id=shopping_cat.id
        )

        raw_receipt = "\n".join(
            [
                "WELLCOME SUPERMARKET",
                "Date: 2026-04-01",
                "VISA 4532 1234 5678 9012",
                "Tel: 2345 6789",
                "Milk 28.00",
                "TOTAL HK$28.00",
            ]
        )
        first_preview = receipt_service.scan_receipt_text(db, raw_receipt)
        assert first_preview.fingerprint is not None
        assert first_preview.duplicate_match is None
        assert first_preview.suggested_category_name == "日用"
        assert first_preview.suggested_account_id == acc.id
        assert "4532 1234" not in first_preview.masked_text
        assert "2345 6789" not in first_preview.masked_text

        assert first_preview.suggested_category_id is not None
        first_tx = receipt_service.confirm_receipt_expense(
            db,
            account_id=acc.id,
            category_id=first_preview.suggested_category_id,
            amount=Decimal("28.00"),
            occurred_on=date(2026, 4, 1),
            note=first_preview.suggested_note,
            receipt_fingerprint=first_preview.fingerprint,
        )
        assert first_tx.receipt_fingerprint == first_preview.fingerprint

        second_preview = receipt_service.scan_receipt_text(db, raw_receipt)
        assert second_preview.duplicate_match is not None
        assert second_preview.duplicate_match.transaction_id == first_tx.id
        assert second_preview.duplicate_match.amount == Decimal("28.00")
        assert second_preview.duplicate_match.account_name == "Cash Wallet"

        # Explicit save after duplicate warning must still succeed (non-blocking)
        second_tx = receipt_service.confirm_receipt_expense(
            db,
            account_id=acc.id,
            category_id=first_preview.suggested_category_id,
            amount=Decimal("28.00"),
            occurred_on=date(2026, 4, 1),
            note="Confirmed duplicate",
            receipt_fingerprint=second_preview.fingerprint,
        )
        assert second_tx.id != first_tx.id

        backup_payload = backup_service.export_backup_payload(db)
        demo_service.clear_all_data_to_default(db)
        summary = backup_service.restore_backup_payload(db, backup_payload)

        assert summary.transactions_restored == 2
        assert summary.merchant_rules_restored >= 1
        restored_rules = {r.keyword: r for r in rule_service.list_merchant_rules(db)}
        assert custom_rule.keyword in restored_rules
        assert restored_rules[custom_rule.keyword].category_name == "購物"
    finally:
        db.close()
