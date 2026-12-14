import 'package:drift/drift.dart';

import 'converters.dart';

class Accounts extends Table {
  @override
  String get tableName => 'accounts';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80).unique()();
  TextColumn get accountType => text().withLength(min: 1, max: 20)();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  TextColumn get initialBalance => text()
      .map(const MoneyTextConverter())
      .withDefault(const Constant('0.00'))();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class Categories extends Table {
  @override
  String get tableName => 'categories';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  TextColumn get categoryType => text().withLength(min: 1, max: 20)();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
        {categoryType, name},
      ];
}

class MerchantCategoryRules extends Table {
  @override
  String get tableName => 'merchant_category_rules';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get keyword => text().withLength(min: 1, max: 80).unique()();
  IntColumn get categoryId =>
      integer().references(Categories, #id, onDelete: KeyAction.cascade)();
  IntColumn get priority => integer().withDefault(const Constant(100))();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class SplitGroups extends Table {
  @override
  String get tableName => 'split_groups';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class GroupMembers extends Table {
  @override
  String get tableName => 'group_members';

  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupId =>
      integer().references(SplitGroups, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  BoolColumn get isSelf => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
        {groupId, name},
      ];
}

class GroupExpenses extends Table {
  @override
  String get tableName => 'group_expenses';

  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupId =>
      integer().references(SplitGroups, #id, onDelete: KeyAction.cascade)();
  IntColumn get payerMemberId =>
      integer().references(GroupMembers, #id, onDelete: KeyAction.restrict)();
  TextColumn get description => text().withLength(min: 1, max: 200)();
  TextColumn get totalAmount => text().map(const MoneyTextConverter())();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  TextColumn get fxRate => text()
      .map(const RateTextConverter())
      .withDefault(const Constant('1.000000'))();
  TextColumn get groupAmount =>
      text().map(const MoneyTextConverter()).nullable()();
  TextColumn get splitMode => text().withLength(min: 1, max: 20)();
  TextColumn get roundingMode =>
      text().withLength(min: 1, max: 20).withDefault(const Constant('integer'))();
  TextColumn get occurredOn => text().map(const IsoDateTextConverter())();
  TextColumn get syncUuid =>
      text().withLength(max: 64).withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class ExpenseSplits extends Table {
  @override
  String get tableName => 'expense_splits';

  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupExpenseId =>
      integer().references(GroupExpenses, #id, onDelete: KeyAction.cascade)();
  IntColumn get memberId =>
      integer().references(GroupMembers, #id, onDelete: KeyAction.restrict)();
  TextColumn get shareAmount => text().map(const MoneyTextConverter())();
  TextColumn get shareWeight =>
      text().map(const MoneyTextConverter()).nullable()();
  TextColumn get originalShareAmount =>
      text().map(const MoneyTextConverter()).nullable()();

  @override
  List<Set<Column>> get uniqueKeys => [
        {groupExpenseId, memberId},
      ];
}

class SettlementRecords extends Table {
  @override
  String get tableName => 'settlement_records';

  IntColumn get id => integer().autoIncrement()();
  IntColumn get groupId =>
      integer().references(SplitGroups, #id, onDelete: KeyAction.cascade)();
  IntColumn get fromMemberId =>
      integer().references(GroupMembers, #id, onDelete: KeyAction.restrict)();
  IntColumn get toMemberId =>
      integer().references(GroupMembers, #id, onDelete: KeyAction.restrict)();
  TextColumn get amount => text().map(const MoneyTextConverter())();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  TextColumn get settledOn => text().map(const IsoDateTextConverter())();
  TextColumn get note =>
      text().withLength(max: 200).withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class RecurringRules extends Table {
  @override
  String get tableName => 'recurring_rules';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 120)();
  TextColumn get transactionType => text().withLength(min: 1, max: 20)();
  IntColumn get accountId =>
      integer().references(Accounts, #id, onDelete: KeyAction.cascade)();
  IntColumn get categoryId =>
      integer().references(Categories, #id, onDelete: KeyAction.restrict)();
  TextColumn get amount => text().map(const MoneyTextConverter())();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  TextColumn get frequency => text().withLength(min: 1, max: 30)();
  IntColumn get dayOfMonth => integer().nullable()();
  IntColumn get weekday => integer().nullable()();
  IntColumn get nthWeekday => integer().nullable()();
  TextColumn get startOn => text().map(const IsoDateTextConverter())();
  TextColumn get nextRunOn => text().map(const IsoDateTextConverter())();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

class ExchangeRates extends Table {
  @override
  String get tableName => 'exchange_rates';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get fromCurrency => text().withLength(min: 3, max: 3)();
  TextColumn get toCurrency => text().withLength(min: 3, max: 3)();
  TextColumn get rate => text().map(const RateTextConverter())();
  TextColumn get asOfDate => text().map(const IsoDateTextConverter())();
  TextColumn get source =>
      text().withLength(min: 1, max: 20).withDefault(const Constant('manual'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
        {fromCurrency, toCurrency, asOfDate},
      ];
}

class Transactions extends Table {
  @override
  String get tableName => 'transactions';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get transactionType => text().withLength(min: 1, max: 20)();
  IntColumn get accountId =>
      integer().references(Accounts, #id, onDelete: KeyAction.restrict)();
  IntColumn get toAccountId => integer()
      .nullable()
      .references(Accounts, #id, onDelete: KeyAction.restrict)();
  IntColumn get categoryId => integer()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.restrict)();
  TextColumn get amount => text().map(const MoneyTextConverter())();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  TextColumn get fxRate => text()
      .map(const RateTextConverter())
      .withDefault(const Constant('1.000000'))();
  TextColumn get baseAmount =>
      text().map(const MoneyTextConverter()).nullable()();
  TextColumn get toAmount =>
      text().map(const MoneyTextConverter()).nullable()();
  TextColumn get occurredOn => text().map(const IsoDateTextConverter())();
  TextColumn get note =>
      text().withLength(max: 200).withDefault(const Constant(''))();
  IntColumn get sourceGroupExpenseId => integer()
      .nullable()
      .unique()
      .references(GroupExpenses, #id, onDelete: KeyAction.cascade)();
  IntColumn get recurringRuleId => integer()
      .nullable()
      .references(RecurringRules, #id, onDelete: KeyAction.setNull)();
  TextColumn get receiptFingerprint =>
      text().withLength(max: 64).nullable()();
  TextColumn get sourceSharedExpenseKey =>
      text().withLength(max: 128).nullable().unique()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
        {recurringRuleId, occurredOn},
      ];
}

class AppSettings extends Table {
  @override
  String get tableName => 'app_settings';

  TextColumn get key => text().withLength(min: 1, max: 64)();
  TextColumn get value => text().withLength(max: 255)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {key};
}

class GroupShareLinks extends Table {
  @override
  String get tableName => 'group_share_links';

  IntColumn get groupId =>
      integer().references(SplitGroups, #id, onDelete: KeyAction.cascade)();
  TextColumn get serverBaseUrl => text().withLength(min: 1, max: 255)();
  TextColumn get shareId => text().withLength(min: 8, max: 64).unique()();
  TextColumn get editToken => text().withLength(min: 1, max: 255)();
  TextColumn get encryptionKey => text().withLength(min: 1, max: 128)();
  TextColumn get hostDisplayName =>
      text().withLength(max: 60).withDefault(const Constant(''))();
  DateTimeColumn get expiresAt => dateTime().nullable()();
  DateTimeColumn get lastSyncedAt => dateTime().nullable()();
  BoolColumn get pendingSync => boolean().withDefault(const Constant(false))();
  TextColumn get lastError =>
      text().withLength(max: 255).withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {groupId};
}

class SubscribedSharedGroups extends Table {
  @override
  String get tableName => 'subscribed_shared_groups';

  IntColumn get id => integer().autoIncrement()();
  TextColumn get serverBaseUrl => text().withLength(min: 1, max: 255)();
  TextColumn get shareId => text().withLength(min: 8, max: 64)();
  TextColumn get encryptionKey => text().withLength(min: 1, max: 128)();
  TextColumn get shareUrl => text().withLength(min: 1, max: 512)();
  TextColumn get groupName => text().withLength(min: 1, max: 120)();
  TextColumn get currency =>
      text().withLength(min: 3, max: 3).withDefault(const Constant('HKD'))();
  IntColumn get claimedMemberId => integer().nullable()();
  TextColumn get claimedMemberName =>
      text().withLength(max: 60).withDefault(const Constant(''))();
  BoolColumn get autoSyncPersonalShare =>
      boolean().withDefault(const Constant(false))();
  IntColumn get personalAccountId => integer()
      .nullable()
      .references(Accounts, #id, onDelete: KeyAction.setNull)();
  IntColumn get personalCategoryId => integer()
      .nullable()
      .references(Categories, #id, onDelete: KeyAction.setNull)();
  TextColumn get snapshotJson => text().withDefault(const Constant(''))();
  IntColumn get remoteVersion => integer().withDefault(const Constant(0))();
  DateTimeColumn get remoteUpdatedAt => dateTime().nullable()();
  DateTimeColumn get lastFetchedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  List<Set<Column>> get uniqueKeys => [
        {serverBaseUrl, shareId},
      ];
}
