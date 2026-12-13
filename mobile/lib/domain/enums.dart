import 'errors.dart';

enum AccountType {
  cash('cash', '現金'),
  bank('bank', '銀行'),
  eWallet('e_wallet', '電子錢包'),
  creditCard('credit_card', '信用卡');

  const AccountType(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static AccountType fromValue(String raw) {
    for (final item in AccountType.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的帳戶類型：$raw');
  }
}

enum CategoryType {
  expense('expense', '支出'),
  income('income', '收入');

  const CategoryType(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static CategoryType fromValue(String raw) {
    for (final item in CategoryType.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的分類類型：$raw');
  }
}

enum TransactionType {
  expense('expense', '支出'),
  income('income', '收入'),
  transfer('transfer', '轉帳');

  const TransactionType(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static TransactionType fromValue(String raw) {
    for (final item in TransactionType.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的交易類型：$raw');
  }
}

enum SplitMode {
  equal('equal', '均分'),
  exact('exact', '指定金額'),
  shares('shares', '份數');

  const SplitMode(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static SplitMode fromValue(String raw) {
    for (final item in SplitMode.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的分攤方式：$raw');
  }
}

enum RoundingMode {
  integer('integer', '整數進位'),
  exactCent('exact_cent', '精確 0.01');

  const RoundingMode(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static RoundingMode fromValue(String raw) {
    for (final item in RoundingMode.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的進位方式：$raw');
  }
}

enum RecurringFrequency {
  monthlyDay('monthly_day', '每月固定幾號'),
  monthlyNthWeekday('monthly_nth_weekday', '每月第幾個星期幾'),
  weekly('weekly', '每週固定星期幾');

  const RecurringFrequency(this.value, this.labelZh);

  final String value;
  final String labelZh;

  static RecurringFrequency fromValue(String raw) {
    for (final item in RecurringFrequency.values) {
      if (item.value == raw) {
        return item;
      }
    }
    throw ValidationError('不支援的定期頻率：$raw');
  }
}
