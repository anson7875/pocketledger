import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';

const List<String> defaultExpenseCategories = [
  '餐飲',
  '交通',
  '購物',
  '日用',
  '娛樂',
  '居家',
  '醫療',
  '其他',
];

const List<String> defaultIncomeCategories = [
  '薪資',
  '獎金',
  '兼職',
  '利息',
  '其他',
];

class CategoriesService {
  CategoriesService(this._db);

  final AppDatabase _db;

  Future<int> seedDefaultCategories() async {
    final existingRows = await _db.select(_db.categories).get();
    final existing = {
      for (final row in existingRows) (row.categoryType, row.name),
    };

    var added = 0;
    final groups = [
      (CategoryType.expense.value, defaultExpenseCategories),
      (CategoryType.income.value, defaultIncomeCategories),
    ];

    await _db.batch((batch) {
      for (final (catType, names) in groups) {
        for (final name in names) {
          if (!existing.contains((catType, name))) {
            batch.insert(
              _db.categories,
              CategoriesCompanion.insert(
                name: name,
                categoryType: catType,
                isSystem: const drift.Value(true),
                isArchived: const drift.Value(false),
              ),
            );
            added++;
          }
        }
      }
    });

    return added;
  }

  Future<List<Category>> listCategories({
    CategoryType? categoryType,
    bool includeArchived = false,
  }) async {
    final query = _db.select(_db.categories)
      ..orderBy([
        (t) => drift.OrderingTerm.asc(t.categoryType),
        (t) => drift.OrderingTerm.asc(t.isArchived),
        (t) => drift.OrderingTerm.asc(t.id),
      ]);
    if (categoryType != null) {
      query.where((t) => t.categoryType.equals(categoryType.value));
    }
    if (!includeArchived) {
      query.where((t) => t.isArchived.equals(false));
    }
    return query.get();
  }

  Future<Category> getCategory(int categoryId) async {
    final row = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(categoryId)))
        .getSingleOrNull();
    if (row == null) {
      throw NotFoundError('找不到分類（ID: $categoryId）。');
    }
    return row;
  }

  Future<Category> createCategory({
    required String name,
    required CategoryType categoryType,
    bool isSystem = false,
  }) async {
    final cleanedName = _normalizeName(name);
    final existing = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(categoryType.value) &
                t.name.equals(cleanedName),
          ))
        .getSingleOrNull();
    if (existing != null) {
      throw ConflictError('分類「$cleanedName」已存在。');
    }

    return _db.into(_db.categories).insertReturning(
          CategoriesCompanion.insert(
            name: cleanedName,
            categoryType: categoryType.value,
            isSystem: drift.Value(isSystem),
            isArchived: const drift.Value(false),
          ),
        );
  }

  Future<Category> updateCategory(
    int categoryId, {
    String? name,
    bool? isArchived,
  }) async {
    final existing = await getCategory(categoryId);
    var nextName = existing.name;

    if (name != null) {
      final cleanedName = _normalizeName(name);
      final dup = await (_db.select(_db.categories)
            ..where(
              (t) =>
                  t.categoryType.equals(existing.categoryType) &
                  t.name.equals(cleanedName) &
                  t.id.equals(categoryId).not(),
            ))
          .getSingleOrNull();
      if (dup != null) {
        throw ConflictError('分類「$cleanedName」已存在。');
      }
      nextName = cleanedName;
    }

    final nextArchived = isArchived ?? existing.isArchived;

    await (_db.update(_db.categories)..where((t) => t.id.equals(categoryId)))
        .write(
      CategoriesCompanion(
        name: drift.Value(nextName),
        isArchived: drift.Value(nextArchived),
        updatedAt: drift.Value(DateTime.now().toUtc()),
      ),
    );
    return getCategory(categoryId);
  }

  Future<Category> archiveCategory(int categoryId) =>
      updateCategory(categoryId, isArchived: true);

  Future<Category> unarchiveCategory(int categoryId) =>
      updateCategory(categoryId, isArchived: false);

  Future<void> deleteCategory(int categoryId) async {
    await getCategory(categoryId);
    final txCount = await _countCategoryTransactions(categoryId);
    if (txCount > 0) {
      throw const ResourceInUseError('此分類已有交易紀錄，無法刪除，請改用封存。');
    }
    final recurringCount = await _countCategoryRecurringRules(categoryId);
    if (recurringCount > 0) {
      throw const ResourceInUseError('此分類尚有定期收支規則使用中，無法刪除，請改用封存。');
    }
    await (_db.delete(_db.categories)..where((t) => t.id.equals(categoryId)))
        .go();
  }

  Future<int> _countCategoryTransactions(int categoryId) async {
    final countExp = _db.transactions.id.count();
    final query = _db.selectOnly(_db.transactions)
      ..addColumns([countExp])
      ..where(_db.transactions.categoryId.equals(categoryId));
    final row = await query.getSingle();
    return row.read(countExp) ?? 0;
  }

  Future<int> _countCategoryRecurringRules(int categoryId) async {
    final countExp = _db.recurringRules.id.count();
    final query = _db.selectOnly(_db.recurringRules)
      ..addColumns([countExp])
      ..where(_db.recurringRules.categoryId.equals(categoryId));
    final row = await query.getSingle();
    return row.read(countExp) ?? 0;
  }

  String _normalizeName(String name) {
    final cleaned = name.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('分類名稱不可為空。');
    }
    if (cleaned.length > 60) {
      throw const ValidationError('分類名稱不可超過 60 個字元。');
    }
    return cleaned;
  }
}
