"""Pure domain schedule computation for recurring Income and Expense rules."""

import calendar
from datetime import date, timedelta

from pocketledger.db.models import RecurringFrequency
from pocketledger.domain.errors import ValidationError

WEEKDAY_LABELS: dict[int, str] = {
    0: "星期一",
    1: "星期二",
    2: "星期三",
    3: "星期四",
    4: "星期五",
    5: "星期六",
    6: "星期日",
}

NTH_LABELS: dict[int, str] = {
    1: "第 1 個",
    2: "第 2 個",
    3: "第 3 個",
    4: "第 4 個",
    -1: "最後一個",
}

VALID_NTH_VALUES: tuple[int, ...] = (1, 2, 3, 4, -1)


def validate_schedule_params(
    frequency: RecurringFrequency,
    *,
    day_of_month: int | None,
    weekday: int | None,
    nth_weekday: int | None,
) -> tuple[int | None, int | None, int | None]:
    """Validate and normalize schedule parameters for the requested recurrence frequency."""
    if frequency == RecurringFrequency.MONTHLY_DAY:
        if day_of_month is None or day_of_month < 1 or day_of_month > 31:
            raise ValidationError("每月固定日期必須為 1 至 31 之間。")
        return day_of_month, None, None

    if frequency == RecurringFrequency.MONTHLY_NTH_WEEKDAY:
        if weekday is None or weekday not in WEEKDAY_LABELS:
            raise ValidationError("請選擇有效的星期幾（0-6）。")
        if nth_weekday is None or nth_weekday not in NTH_LABELS:
            raise ValidationError("每月第幾個星期幾僅支援第 1-4 個或最後一個（-1）。")
        return None, weekday, nth_weekday

    if weekday is None or weekday not in WEEKDAY_LABELS:
        raise ValidationError("請選擇有效的星期幾（0-6）。")
    return None, weekday, None


def compute_monthly_day(year: int, month: int, day_of_month: int) -> date:
    """Return the calendar date in (year, month), clamping 29-31 to month-end if shorter."""
    last_day = calendar.monthrange(year, month)[1]
    return date(year, month, min(day_of_month, last_day))


def compute_nth_weekday_in_month(
    year: int,
    month: int,
    weekday: int,
    nth_weekday: int,
) -> date:
    """Compute the 1st-4th or last (-1) target weekday inside the specified month."""
    first_wd, days_in_month = calendar.monthrange(year, month)
    if nth_weekday == -1:
        last_day = date(year, month, days_in_month)
        offset = (last_day.weekday() - weekday) % 7
        return last_day - timedelta(days=offset)

    offset_from_first = (weekday - first_wd) % 7
    day_num = 1 + offset_from_first + (nth_weekday - 1) * 7
    if day_num > days_in_month:
        raise ValidationError(f"{year}-{month:02d} 沒有{NTH_LABELS[nth_weekday]}個該星期。")
    return date(year, month, day_num)


def _advance_year_month(year: int, month: int) -> tuple[int, int]:
    return (year + 1, 1) if month == 12 else (year, month + 1)


def _occurrence_in_month(
    frequency: RecurringFrequency,
    year: int,
    month: int,
    *,
    day_of_month: int | None,
    weekday: int | None,
    nth_weekday: int | None,
) -> date:
    if frequency == RecurringFrequency.MONTHLY_DAY:
        if day_of_month is None:
            raise ValidationError("缺少每月固定日期。")
        return compute_monthly_day(year, month, day_of_month)
    if frequency == RecurringFrequency.MONTHLY_NTH_WEEKDAY:
        if weekday is None or nth_weekday is None:
            raise ValidationError("缺少每月第幾個星期幾設定。")
        return compute_nth_weekday_in_month(year, month, weekday, nth_weekday)
    raise ValidationError("此輔助函式僅適用按月重複規則。")


def first_occurrence_on_or_after(
    frequency: RecurringFrequency,
    start_on: date,
    *,
    day_of_month: int | None = None,
    weekday: int | None = None,
    nth_weekday: int | None = None,
) -> date:
    """Return the earliest scheduled occurrence date on or after start_on."""
    norm_dom, norm_wd, norm_nth = validate_schedule_params(
        frequency,
        day_of_month=day_of_month,
        weekday=weekday,
        nth_weekday=nth_weekday,
    )
    if frequency == RecurringFrequency.WEEKLY:
        if norm_wd is None:
            raise ValidationError("缺少每週固定星期幾設定。")
        delta = (norm_wd - start_on.weekday()) % 7
        return start_on + timedelta(days=delta)

    candidate = _occurrence_in_month(
        frequency,
        start_on.year,
        start_on.month,
        day_of_month=norm_dom,
        weekday=norm_wd,
        nth_weekday=norm_nth,
    )
    if candidate >= start_on:
        return candidate
    next_y, next_m = _advance_year_month(start_on.year, start_on.month)
    return _occurrence_in_month(
        frequency,
        next_y,
        next_m,
        day_of_month=norm_dom,
        weekday=norm_wd,
        nth_weekday=norm_nth,
    )


def next_occurrence_after(
    frequency: RecurringFrequency,
    current: date,
    *,
    day_of_month: int | None = None,
    weekday: int | None = None,
    nth_weekday: int | None = None,
) -> date:
    """Compute the strictly next occurrence date following current."""
    norm_dom, norm_wd, norm_nth = validate_schedule_params(
        frequency,
        day_of_month=day_of_month,
        weekday=weekday,
        nth_weekday=nth_weekday,
    )
    if frequency == RecurringFrequency.WEEKLY:
        return current + timedelta(days=7)

    next_y, next_m = _advance_year_month(current.year, current.month)
    return _occurrence_in_month(
        frequency,
        next_y,
        next_m,
        day_of_month=norm_dom,
        weekday=norm_wd,
        nth_weekday=norm_nth,
    )


def format_schedule_label(
    frequency: RecurringFrequency,
    *,
    day_of_month: int | None,
    weekday: int | None,
    nth_weekday: int | None,
) -> str:
    """Format a human-readable Traditional Chinese label describing the recurrence cadence."""
    if frequency == RecurringFrequency.MONTHLY_DAY and day_of_month is not None:
        if day_of_month >= 29:
            return f"每月 {day_of_month} 號（月底自動調整）"
        return f"每月 {day_of_month} 號"
    if (
        frequency == RecurringFrequency.MONTHLY_NTH_WEEKDAY
        and weekday in WEEKDAY_LABELS
        and nth_weekday in NTH_LABELS
    ):
        return f"每月{NTH_LABELS[nth_weekday]}{WEEKDAY_LABELS[weekday]}"
    if frequency == RecurringFrequency.WEEKLY and weekday in WEEKDAY_LABELS:
        return f"每週{WEEKDAY_LABELS[weekday]}"
    return "定期重複"
