"""Pure unit tests for Recurring Income & Expense schedule computations."""

from datetime import date

import pytest

from pocketledger.db.models import RecurringFrequency
from pocketledger.domain.errors import ValidationError
from pocketledger.domain.recurring import (
    compute_monthly_day,
    compute_nth_weekday_in_month,
    first_occurrence_on_or_after,
    format_schedule_label,
    next_occurrence_after,
    validate_schedule_params,
)


def test_monthly_day_clamps_to_month_end_in_short_months_and_leap_years() -> None:
    assert compute_monthly_day(2025, 2, 31) == date(2025, 2, 28)
    assert compute_monthly_day(2024, 2, 31) == date(2024, 2, 29)
    assert compute_monthly_day(2026, 4, 31) == date(2026, 4, 30)


def test_nth_weekday_in_month_handles_first_monday_and_last_friday() -> None:
    # 2026-12-01 is Tue -> 1st Mon Dec 7; 2026-11-01 is Sun -> Nov 2; 2026-06-01 is Mon
    assert compute_nth_weekday_in_month(2026, 12, weekday=0, nth_weekday=1) == date(2026, 12, 7)
    assert compute_nth_weekday_in_month(2026, 11, weekday=0, nth_weekday=1) == date(2026, 11, 2)
    assert compute_nth_weekday_in_month(2026, 6, weekday=0, nth_weekday=1) == date(2026, 6, 1)

    # Last Friday (-1) of 2026-12 is Dec 25
    assert compute_nth_weekday_in_month(2026, 12, weekday=4, nth_weekday=-1) == date(2026, 12, 25)


def test_first_and_next_occurrence_across_all_frequencies() -> None:
    # Monthly 1st Monday: if starting after Dec 7 (e.g. Dec 10), first is 2027-01-04
    first = first_occurrence_on_or_after(
        RecurringFrequency.MONTHLY_NTH_WEEKDAY,
        date(2026, 12, 10),
        weekday=0,
        nth_weekday=1,
    )
    assert first == date(2027, 1, 4)
    second = next_occurrence_after(
        RecurringFrequency.MONTHLY_NTH_WEEKDAY,
        first,
        weekday=0,
        nth_weekday=1,
    )
    assert second == date(2027, 2, 1)

    # Monthly 31st starting Jan 31 -> Feb 28 (non-leap 2026) -> Mar 31
    m1 = first_occurrence_on_or_after(
        RecurringFrequency.MONTHLY_DAY,
        date(2026, 1, 31),
        day_of_month=31,
    )
    assert m1 == date(2026, 1, 31)
    m2 = next_occurrence_after(RecurringFrequency.MONTHLY_DAY, m1, day_of_month=31)
    assert m2 == date(2026, 2, 28)
    m3 = next_occurrence_after(RecurringFrequency.MONTHLY_DAY, m2, day_of_month=31)
    assert m3 == date(2026, 3, 31)

    # Weekly Friday starting Tue 2026-12-01 -> Fri 2026-12-04 -> Fri 2026-12-11
    w1 = first_occurrence_on_or_after(RecurringFrequency.WEEKLY, date(2026, 12, 1), weekday=4)
    assert w1 == date(2026, 12, 4)
    w2 = next_occurrence_after(RecurringFrequency.WEEKLY, w1, weekday=4)
    assert w2 == date(2026, 12, 11)


def test_schedule_validation_and_labels() -> None:
    assert (
        format_schedule_label(
            RecurringFrequency.MONTHLY_NTH_WEEKDAY,
            day_of_month=None,
            weekday=0,
            nth_weekday=1,
        )
        == "每月第 1 個星期一"
    )
    assert (
        format_schedule_label(
            RecurringFrequency.MONTHLY_DAY,
            day_of_month=31,
            weekday=None,
            nth_weekday=None,
        )
        == "每月 31 號（月底自動調整）"
    )

    with pytest.raises(ValidationError):
        validate_schedule_params(
            RecurringFrequency.MONTHLY_DAY,
            day_of_month=32,
            weekday=None,
            nth_weekday=None,
        )
    with pytest.raises(ValidationError):
        validate_schedule_params(
            RecurringFrequency.MONTHLY_NTH_WEEKDAY,
            day_of_month=None,
            weekday=0,
            nth_weekday=5,
        )
    with pytest.raises(ValidationError):
        validate_schedule_params(
            RecurringFrequency.WEEKLY,
            day_of_month=None,
            weekday=9,
            nth_weekday=None,
        )
