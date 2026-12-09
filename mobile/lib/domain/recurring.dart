import 'dart:math' as math;

import 'enums.dart';
import 'errors.dart';

/// Python-compatible weekday mapping (0 = Monday .. 6 = Sunday).
const Map<int, String> recurringWeekdayLabels = {
  0: '星期一',
  1: '星期二',
  2: '星期三',
  3: '星期四',
  4: '星期五',
  5: '星期六',
  6: '星期日',
};

const Map<int, String> recurringNthLabels = {
  1: '第 1 個',
  2: '第 2 個',
  3: '第 3 個',
  4: '第 4 個',
  -1: '最後一個',
};

const List<int> validRecurringNthValues = [1, 2, 3, 4, -1];

int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Convert Dart [DateTime.weekday] (1=Mon..7=Sun) to Python weekday (0=Mon..6=Sun).
int pythonWeekday(DateTime date) => date.weekday - 1;

(int? dayOfMonth, int? weekday, int? nthWeekday) validateScheduleParams(
  RecurringFrequency frequency, {
  int? dayOfMonth,
  int? weekday,
  int? nthWeekday,
}) {
  if (frequency == RecurringFrequency.monthlyDay) {
    if (dayOfMonth == null || dayOfMonth < 1 || dayOfMonth > 31) {
      throw const ValidationError('每月固定日期必須為 1 至 31 之間。');
    }
    return (dayOfMonth, null, null);
  }

  if (frequency == RecurringFrequency.monthlyNthWeekday) {
    if (weekday == null || !recurringWeekdayLabels.containsKey(weekday)) {
      throw const ValidationError('請選擇有效的星期幾（0-6）。');
    }
    if (nthWeekday == null || !recurringNthLabels.containsKey(nthWeekday)) {
      throw const ValidationError('每月第幾個星期幾僅支援第 1-4 個或最後一個（-1）。');
    }
    return (null, weekday, nthWeekday);
  }

  if (weekday == null || !recurringWeekdayLabels.containsKey(weekday)) {
    throw const ValidationError('請選擇有效的星期幾（0-6）。');
  }
  return (null, weekday, null);
}

/// Return the calendar date in ([year], [month]), clamping 29-31 to month-end if shorter.
DateTime computeMonthlyDay(int year, int month, int dayOfMonth) {
  final lastDay = _daysInMonth(year, month);
  return DateTime(year, month, math.min(dayOfMonth, lastDay));
}

/// Compute the 1st-4th or last (-1) target weekday (0=Mon..6=Sun) inside ([year], [month]).
DateTime computeNthWeekdayInMonth(
  int year,
  int month,
  int weekday,
  int nthWeekday,
) {
  final daysInMonth = _daysInMonth(year, month);
  final firstWd = pythonWeekday(DateTime(year, month, 1));
  if (nthWeekday == -1) {
    final lastDay = DateTime(year, month, daysInMonth);
    final offset = (pythonWeekday(lastDay) - weekday + 7) % 7;
    return DateTime(year, month, daysInMonth - offset);
  }

  final offsetFromFirst = (weekday - firstWd + 7) % 7;
  final dayNum = 1 + offsetFromFirst + (nthWeekday - 1) * 7;
  if (dayNum > daysInMonth) {
    final paddedMonth = month.toString().padLeft(2, '0');
    throw ValidationError(
      '$year-$paddedMonth 沒有${recurringNthLabels[nthWeekday]}個該星期。',
    );
  }
  return DateTime(year, month, dayNum);
}

(int year, int month) _advanceYearMonth(int year, int month) {
  return month == 12 ? (year + 1, 1) : (year, month + 1);
}

DateTime _occurrenceInMonth(
  RecurringFrequency frequency,
  int year,
  int month, {
  int? dayOfMonth,
  int? weekday,
  int? nthWeekday,
}) {
  if (frequency == RecurringFrequency.monthlyDay) {
    if (dayOfMonth == null) {
      throw const ValidationError('缺少每月固定日期。');
    }
    return computeMonthlyDay(year, month, dayOfMonth);
  }
  if (frequency == RecurringFrequency.monthlyNthWeekday) {
    if (weekday == null || nthWeekday == null) {
      throw const ValidationError('缺少每月第幾個星期幾設定。');
    }
    return computeNthWeekdayInMonth(year, month, weekday, nthWeekday);
  }
  throw const ValidationError('此輔助函式僅適用按月重複規則。');
}

/// Return the earliest scheduled occurrence date on or after [startOn].
DateTime firstOccurrenceOnOrAfter(
  RecurringFrequency frequency,
  DateTime startOn, {
  int? dayOfMonth,
  int? weekday,
  int? nthWeekday,
}) {
  final (normDom, normWd, normNth) = validateScheduleParams(
    frequency,
    dayOfMonth: dayOfMonth,
    weekday: weekday,
    nthWeekday: nthWeekday,
  );
  final normalizedStart = DateTime(startOn.year, startOn.month, startOn.day);

  if (frequency == RecurringFrequency.weekly) {
    if (normWd == null) {
      throw const ValidationError('缺少每週固定星期幾設定。');
    }
    final delta = (normWd - pythonWeekday(normalizedStart) + 7) % 7;
    return normalizedStart.add(Duration(days: delta));
  }

  final candidate = _occurrenceInMonth(
    frequency,
    normalizedStart.year,
    normalizedStart.month,
    dayOfMonth: normDom,
    weekday: normWd,
    nthWeekday: normNth,
  );
  if (!candidate.isBefore(normalizedStart)) {
    return candidate;
  }
  final (nextY, nextM) =
      _advanceYearMonth(normalizedStart.year, normalizedStart.month);
  return _occurrenceInMonth(
    frequency,
    nextY,
    nextM,
    dayOfMonth: normDom,
    weekday: normWd,
    nthWeekday: normNth,
  );
}

/// Compute the strictly next occurrence date following [current].
DateTime nextOccurrenceAfter(
  RecurringFrequency frequency,
  DateTime current, {
  int? dayOfMonth,
  int? weekday,
  int? nthWeekday,
}) {
  final (normDom, normWd, normNth) = validateScheduleParams(
    frequency,
    dayOfMonth: dayOfMonth,
    weekday: weekday,
    nthWeekday: nthWeekday,
  );
  final normalizedCurrent = DateTime(current.year, current.month, current.day);

  if (frequency == RecurringFrequency.weekly) {
    return DateTime(
      normalizedCurrent.year,
      normalizedCurrent.month,
      normalizedCurrent.day + 7,
    );
  }

  final (nextY, nextM) =
      _advanceYearMonth(normalizedCurrent.year, normalizedCurrent.month);
  return _occurrenceInMonth(
    frequency,
    nextY,
    nextM,
    dayOfMonth: normDom,
    weekday: normWd,
    nthWeekday: normNth,
  );
}

/// Format a human-readable Traditional Chinese label describing the recurrence cadence.
String formatScheduleLabel(
  RecurringFrequency frequency, {
  int? dayOfMonth,
  int? weekday,
  int? nthWeekday,
}) {
  if (frequency == RecurringFrequency.monthlyDay && dayOfMonth != null) {
    if (dayOfMonth >= 29) {
      return '每月 $dayOfMonth 號（月底自動調整）';
    }
    return '每月 $dayOfMonth 號';
  }
  if (frequency == RecurringFrequency.monthlyNthWeekday &&
      recurringWeekdayLabels.containsKey(weekday) &&
      recurringNthLabels.containsKey(nthWeekday)) {
    return '每月${recurringNthLabels[nthWeekday]}${recurringWeekdayLabels[weekday]}';
  }
  if (frequency == RecurringFrequency.weekly &&
      recurringWeekdayLabels.containsKey(weekday)) {
    return '每週${recurringWeekdayLabels[weekday]}';
  }
  return '定期重複';
}
