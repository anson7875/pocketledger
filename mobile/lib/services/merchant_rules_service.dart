import 'package:drift/drift.dart' as drift;

import '../data/db/database.dart';
import '../domain/enums.dart';
import '../domain/errors.dart';

const List<(String keyword, String categoryName)> defaultMerchantRules = [
  ('惠康', '日用'),
  ('wellcome', '日用'),
  ('百佳', '日用'),
  ('parknshop', '日用'),
  ('taste', '日用'),
  ('fusion', '日用'),
  ('aeon', '日用'),
  ('donki', '日用'),
  ('hktvmall', '日用'),
  ('萬寧', '日用'),
  ('mannings', '日用'),
  ('屈臣氏', '日用'),
  ('watsons', '日用'),
  ('7-eleven', '餐飲'),
  ('7-11', '餐飲'),
  ('ok便利店', '餐飲'),
  ('circle k', '餐飲'),
  ('麥當勞', '餐飲'),
  ('mcdonald', '餐飲'),
  ('大家樂', '餐飲'),
  ('大快活', '餐飲'),
  ('美心', '餐飲'),
  ('starbucks', '餐飲'),
  ('星巴克', '餐飲'),
  ('pacific coffee', '餐飲'),
  ('港鐵', '交通'),
  ('mtr', '交通'),
  ('九巴', '交通'),
  ('uber', '交通'),
  ('ikea', '居家'),
  ('宜家', '居家'),
  ('uniqlo', '購物'),
  ('decathlon', '購物'),
];

class MerchantRuleView {
  const MerchantRuleView({
    required this.id,
    required this.keyword,
    required this.categoryId,
    required this.categoryName,
    required this.priority,
    required this.isSystem,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String keyword;
  final int categoryId;
  final String categoryName;
  final int priority;
  final bool isSystem;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class MerchantRulesService {
  MerchantRulesService(this._db);

  final AppDatabase _db;

  Future<int> seedDefaultMerchantRules() async {
    final expenseCats = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(CategoryType.expense.value) &
                t.isArchived.equals(false),
          ))
        .get();
    if (expenseCats.isEmpty) {
      return 0;
    }

    final catIdByName = {for (final cat in expenseCats) cat.name: cat.id};
    final existingRules = await _db.select(_db.merchantCategoryRules).get();
    final existingKeywords = {
      for (final r in existingRules) r.keyword.trim().toLowerCase(),
    };

    var created = 0;
    await _db.batch((batch) {
      for (final (keyword, catName) in defaultMerchantRules) {
        final catId = catIdByName[catName];
        if (catId == null) {
          continue;
        }
        final normKw = keyword.trim().toLowerCase();
        if (existingKeywords.contains(normKw)) {
          continue;
        }
        batch.insert(
          _db.merchantCategoryRules,
          MerchantCategoryRulesCompanion.insert(
            keyword: keyword,
            categoryId: catId,
            priority: const drift.Value(100),
            isSystem: const drift.Value(true),
          ),
        );
        existingKeywords.add(normKw);
        created++;
      }
    });
    return created;
  }

  Future<List<MerchantRuleView>> listMerchantRules() async {
    final rows = await (_db.select(_db.merchantCategoryRules)
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.priority),
            (t) => drift.OrderingTerm.asc(t.isSystem),
            (t) => drift.OrderingTerm.asc(t.keyword),
          ]))
        .get();
    return _hydrateRules(rows);
  }

  Future<MerchantRuleView> createMerchantRule({
    required String keyword,
    required int categoryId,
    int priority = 200,
  }) async {
    final cleaned = keyword.trim();
    if (cleaned.isEmpty) {
      throw const ValidationError('商戶關鍵字不可為空。');
    }
    if (cleaned.length > 80) {
      throw const ValidationError('商戶關鍵字不可超過 80 個字元。');
    }

    final category = await (_db.select(_db.categories)
          ..where((t) => t.id.equals(categoryId)))
        .getSingleOrNull();
    if (category == null) {
      throw NotFoundError('找不到分類（ID: $categoryId）。');
    }
    if (category.isArchived) {
      throw const ValidationError('已封存的分類無法用於自動分類規則。');
    }
    if (category.categoryType != CategoryType.expense.value) {
      throw const ValidationError('收據自動分類規則僅支援支出分類。');
    }

    final allRules = await _db.select(_db.merchantCategoryRules).get();
    final dup = allRules.any(
      (r) => r.keyword.trim().toLowerCase() == cleaned.toLowerCase(),
    );
    if (dup) {
      throw ConflictError('關鍵字「$cleaned」的分類規則已存在。');
    }

    final inserted =
        await _db.into(_db.merchantCategoryRules).insertReturning(
              MerchantCategoryRulesCompanion.insert(
                keyword: cleaned,
                categoryId: category.id,
                priority: drift.Value(priority),
                isSystem: const drift.Value(false),
              ),
            );
    final hydrated = await _hydrateRules([inserted]);
    return hydrated.first;
  }

  Future<void> deleteMerchantRule(int ruleId) async {
    final existing = await (_db.select(_db.merchantCategoryRules)
          ..where((t) => t.id.equals(ruleId)))
        .getSingleOrNull();
    if (existing == null) {
      throw NotFoundError('找不到商戶分類規則（ID: $ruleId）。');
    }
    await (_db.delete(_db.merchantCategoryRules)
          ..where((t) => t.id.equals(ruleId)))
        .go();
  }

  Future<(int? categoryId, String? categoryName, String? matchedKeyword)>
      suggestCategoryForReceipt({
    required String? merchant,
    required String text,
  }) async {
    final activeCatsList = await (_db.select(_db.categories)
          ..where(
            (t) =>
                t.categoryType.equals(CategoryType.expense.value) &
                t.isArchived.equals(false),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
    if (activeCatsList.isEmpty) {
      return (null, null, null);
    }

    final activeCats = {for (final c in activeCatsList) c.id: c};
    final rules = await (_db.select(_db.merchantCategoryRules)
          ..orderBy([
            (t) => drift.OrderingTerm.desc(t.priority),
            (t) => drift.OrderingTerm.asc(t.id),
          ]))
        .get();

    rules.sort((a, b) {
      final byPriority = b.priority.compareTo(a.priority);
      if (byPriority != 0) {
        return byPriority;
      }
      final byLen = b.keyword.length.compareTo(a.keyword.length);
      if (byLen != 0) {
        return byLen;
      }
      return a.id.compareTo(b.id);
    });

    final merchantLower = (merchant ?? '').toLowerCase();
    final textLower = text.toLowerCase();

    for (final rule in rules) {
      final cat = activeCats[rule.categoryId];
      if (cat == null) {
        continue;
      }
      final kwLower = rule.keyword.trim().toLowerCase();
      if (kwLower.isNotEmpty && merchantLower.contains(kwLower)) {
        return (cat.id, cat.name, rule.keyword);
      }
    }

    for (final rule in rules) {
      final cat = activeCats[rule.categoryId];
      if (cat == null) {
        continue;
      }
      final kwLower = rule.keyword.trim().toLowerCase();
      if (kwLower.isNotEmpty && textLower.contains(kwLower)) {
        return (cat.id, cat.name, rule.keyword);
      }
    }

    final fallback = activeCatsList
            .where((c) => c.name == '其他')
            .firstOrNull ??
        activeCatsList.first;
    return (fallback.id, fallback.name, null);
  }

  Future<List<MerchantRuleView>> _hydrateRules(
    List<MerchantCategoryRule> rows,
  ) async {
    if (rows.isEmpty) {
      return const [];
    }
    final catIds = {for (final r in rows) r.categoryId};
    final cats = await (_db.select(_db.categories)
          ..where((t) => t.id.isIn(catIds)))
        .get();
    final catNames = {for (final c in cats) c.id: c.name};

    return [
      for (final r in rows)
        MerchantRuleView(
          id: r.id,
          keyword: r.keyword,
          categoryId: r.categoryId,
          categoryName: catNames[r.categoryId] ?? '',
          priority: r.priority,
          isSystem: r.isSystem,
          createdAt: r.createdAt,
          updatedAt: r.updatedAt,
        ),
    ];
  }
}
