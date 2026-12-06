import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/core/sizes.dart';
import 'package:nasaq_market/data/database.dart';
import 'package:nasaq_market/data/repository.dart';

void main() {
  group('ترتيب المقاسات', () {
    test('الحروف بالترتيب المنطقي لا الأبجدي', () {
      expect(sortedSizes(['XL', 'S', 'M', 'XXL', 'L', 'XS', '3XL']), ['XS', 'S', 'M', 'L', 'XL', 'XXL', '3XL']);
      expect(sortedSizes(['2XL', 'XXL', 'XL']), ['XL', 'XXL', '2XL']);
    });
    test('الأرقام تصاعدياً رقمياً (لا نصياً)', () {
      expect(sortedSizes(['42', '9', '36', '40', '100']), ['9', '36', '40', '42', '100']);
      expect(sortedSizes(['٤٢', '٣٩']), ['٣٩', '٤٢']); // أرقام عربية
      expect(sortedSizes(['40.5', '40', '41']), ['40', '40.5', '41']);
    });
    test('الحروف أولاً ثم الأرقام ثم النصوص الأخرى، ومكررات تُزال', () {
      expect(sortedSizes(['42', 'M', 'حر', 'S', '36', 'M']), ['S', 'M', '36', '42', 'حر']);
      expect(sortedSizes(['', 'M']), ['M', '']); // بلا مقاس في الآخر
    });
  });

  group('الموديلات والتجميع', () {
    late AppDatabase db;
    late Repository repo;
    setUp(() {
      db = AppDatabase.memory();
      repo = Repository(db);
    });
    tearDown(() => db.close());

    Future<List<ModelGroup>> groups() async => groupModels(await repo.watchProducts().first);

    test('الموديل = الاسم + الماركة، وتوليفاته مقاس × لون', () async {
      await repo.createVariants(base: ProductsCompanion.insert(name: 'قميص', brand: const Value('زارا')), sizes: ['S', 'M'], colors: ['أزرق', 'أسود'], initialQty: 4);
      await repo.createVariants(base: ProductsCompanion.insert(name: 'قميص', brand: const Value('نايك')), sizes: ['L'], colors: ['أبيض'], initialQty: 2);
      await repo.saveProduct(ProductsCompanion.insert(name: 'وشاح'));
      final g = await groups();
      expect(g.map((x) => (x.name, x.brand, x.variants.length)).toSet(), {('قميص', 'زارا', 4), ('قميص', 'نايك', 1), ('وشاح', '', 1)});
      final zara = g.firstWhere((x) => x.brand == 'زارا');
      expect(zara.sizes, ['S', 'M']);
      expect(zara.colors, ['أزرق', 'أسود']..sort());
      expect(zara.totalStock, 16);
      expect(g.firstWhere((x) => x.name == 'وشاح').totalStock, 0);
    });

    test('إحصاءات النفاد والانخفاض', () async {
      final ids = await repo.createVariants(base: ProductsCompanion.insert(name: 'حذاء', minStock: const Value(2)), sizes: ['40', '41', '42'], colors: ['أسود'], initialQty: 5);
      // 40: نفد، 41: منخفض (2)، 42: متوفر
      await db.customStatement('UPDATE batches SET quantity = 0 WHERE product_id = ${ids[0]}');
      await db.customStatement('UPDATE batches SET quantity = 2 WHERE product_id = ${ids[1]}');
      final g = (await groups()).single;
      expect((g.outCount, g.lowCount, g.totalStock), (1, 1, 7));
    });

    test('إضافة مقاسات وألوان لموديل موجود: لا تكرار وتنسخ البيانات', () async {
      await repo.createVariants(
          base: ProductsCompanion.insert(name: 'قميص', brand: const Value('زارا'), salePrice: const Value(100000), costPrice: const Value(50000), category: const Value('رجالي'), season: const Value('summer')),
          sizes: ['S', 'M'],
          colors: ['أزرق']);
      final base = (await groups()).single.variants.first.product;
      // XL جديد على اللون الموجود، و«أسود» جديد على كل المقاسات
      final ids = await repo.extendModel(base: base, sizes: ['M', 'XL'], colors: ['أزرق', 'أسود'], initialQty: 3);
      expect(ids.length, 3); // XL-أزرق، M-أسود، XL-أسود (M-أزرق موجود)
      final g = (await groups()).single;
      expect(g.variants.length, 5);
      final fresh = g.variants.firstWhere((v) => v.product.size == 'XL' && v.product.color == 'أسود');
      expect((fresh.product.salePrice, fresh.product.costPrice, fresh.product.brand, fresh.product.season, fresh.product.category), (100000, 50000, 'زارا', 'summer', 'رجالي'));
      expect(fresh.stock, 3);
      // إعادة نفس الطلب لا تنشئ شيئاً
      expect(await repo.extendModel(base: base, sizes: ['M', 'XL'], colors: ['أزرق', 'أسود']), isEmpty);
    });

    test('وضع القراءة فقط يمنع إضافة التوليفات', () async {
      await repo.saveProduct(ProductsCompanion.insert(name: 'قميص'));
      final base = (await groups()).single.variants.first.product;
      final locked = Repository(db, isLocked: () => true);
      expect(() => locked.extendModel(base: base, sizes: ['S'], colors: ['أزرق']), throwsA(isA<ReadOnlyMode>()));
    });
  });
}
