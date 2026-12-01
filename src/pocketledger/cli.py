"""Command-line utilities for PocketLedger local database administration."""

import argparse
import sys
from collections.abc import Sequence

from pocketledger.config import Settings
from pocketledger.db.migrations import run_migrations
from pocketledger.db.session import create_db_engine, create_session_factory
from pocketledger.services.demo import clear_all_data_to_default, reset_and_load_demo_data


def build_parser() -> argparse.ArgumentParser:
    """Build CLI argument parser for PocketLedger administration commands."""
    parser = argparse.ArgumentParser(
        prog="pocketledger",
        description="PocketLedger local administration CLI.",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    demo_reset = subparsers.add_parser(
        "demo-reset",
        help="Clear local data and load the synthetic HK Traditional Chinese Demo dataset.",
    )
    demo_reset.add_argument(
        "-y",
        "--yes",
        action="store_true",
        help="Skip the interactive confirmation prompt.",
    )
    demo_reset.add_argument(
        "--database-url",
        default=None,
        help="Override SQLite DATABASE_URL.",
    )
    demo_reset.add_argument(
        "--currency",
        default=None,
        help="Override default currency (default from Settings, e.g. HKD).",
    )

    clear_all = subparsers.add_parser(
        "clear-all",
        help="Erase all local ledger data and restore empty factory-default categories.",
    )
    clear_all.add_argument(
        "-y",
        "--yes",
        action="store_true",
        help="Skip the interactive confirmation prompt.",
    )
    clear_all.add_argument(
        "--database-url",
        default=None,
        help="Override SQLite DATABASE_URL.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    """Execute PocketLedger CLI subcommands and return exit code."""
    parser = build_parser()
    args = parser.parse_args(argv)
    settings = Settings()

    if args.command == "demo-reset":
        if not args.yes:
            answer = input(
                "警告：此操作將清空目前所有本地帳本資料並載入香港繁中 Demo 假資料，"
                "確定要繼續嗎？[y/N]: "
            )
            if answer.strip().lower() not in {"y", "yes"}:
                sys.stdout.write("已取消重置操作，未更動任何資料。\n")
                return 0

        db_url = str(args.database_url) if args.database_url else settings.database_url
        currency = str(args.currency) if args.currency else settings.default_currency

        run_migrations(db_url)
        engine = create_db_engine(db_url)
        session_factory = create_session_factory(engine)
        try:
            with session_factory() as db:
                summary = reset_and_load_demo_data(db, currency=currency)
        finally:
            engine.dispose()

        sys.stdout.write(
            f"已成功載入 Demo 假資料（{summary.currency} / {summary.month}）："
            f"{summary.accounts_created} 個帳戶、"
            f"{summary.transactions_created} 筆個人交易、"
            f"{summary.groups_created} 個分帳群組（{summary.group_expenses_created} 筆支出、"
            f"{summary.settlements_created} 筆還款紀錄）。\n"
        )
        return 0

    if args.command == "clear-all":
        if not args.yes:
            answer = input(
                "警告：此操作將永久清空目前所有帳戶、交易、分帳與還款紀錄並恢復初始預設分類，"
                "確定要繼續嗎？[y/N]: "
            )
            if answer.strip().lower() not in {"y", "yes"}:
                sys.stdout.write("已取消清空操作，未更動任何資料。\n")
                return 0

        db_url = str(args.database_url) if args.database_url else settings.database_url
        run_migrations(db_url)
        engine = create_db_engine(db_url)
        session_factory = create_session_factory(engine)
        try:
            with session_factory() as db:
                clear_summary = clear_all_data_to_default(db)
        finally:
            engine.dispose()

        sys.stdout.write(
            f"已清空所有帳本資料並恢復初始預設"
            f"（保留 {clear_summary.categories_seeded} 個預設分類）。\n"
        )
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
