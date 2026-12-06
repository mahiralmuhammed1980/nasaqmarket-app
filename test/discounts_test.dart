import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/core/discounts.dart';
import 'package:nasaq_market/data/database.dart';
import 'package:nasaq_market/data/repository.dart';

Product prod(int id, String name, {int price = 100000, int cost = 50000, String brand = '', String category = '', String season = '', String size = ''}) => Product(
    id: id,
    name: name,
    category: category,
    unit: 'قطعة',
    salePrice: price,
    costPrice: cost,
    minStock: 0,
    barcode: null,
    defaultSupplierId: null,
    notes: '',
    archived: false,
    size: size,
    color: '',
    brand: brand,
    season: season,
    trackExpiry: false);

var _id = 0;
DiscountCampaign camp(String name, String scope, List<String> values, {String kind = 'percent', int value = 10, DateTime? from, DateTime? to, bool active = true}) =>
    DiscountCampaign(
        id: ++_id,
        name: name,
        kind: kind,
        value: value,
        scopeType: scope,
        scopeValues: encodeScope(values),
        startsAt: from,
        endsAt: to,
        active: active,
        createdAt: DateTime(2026, 1, 1));

void main() {
  final now = DateTime(2026, 12, 20, 15);
  final zara = prod(1, 'قميص', brand: 'زارا', category: 'رجالي', season: 'winter');
  final nike = prod(2, 'حذاء', brand: 'نايك', category: 'أحذية', season: 'all');
  final plain = prod(3, 'وشاح');

  group('الأخص يغلب الأعم (لا تراكم)', () {
    final all10 = camp('كل المحل', 'all', [], value: 10);
    final zara30 = camp('زارا', 'brand', ['زارا'], value: 30);

    test('كل المحل 10% وزارا 30%: زارا 30% والباقي 10%', () {
      final cs = [all10, zara30];
      final z = resolveDiscount(zara, cs, now)!;
      expect((z.netPrice, z.saving, z.campaign.name), (70000, 30000, 'زارا'));
      final n = resolveDiscount(nike, cs, now)!;
      expect((n.netPrice, n.campaign.name), (90000, 'كل المحل'));
      expect(resolveDiscount(plain, cs, now)!.netPrice, 90000);
    });

    test('الأخص يغلب حتى لو كان تخفيضه أصغر (الأخصية لا الحجم)', () {
      final zara5 = camp('زارا صغير', 'brand', ['زارا'], value: 5);
      final all50 = camp('تصفية', 'all', [], value: 50);
      expect(resolveDiscount(zara, [all50, zara5], now)!.netPrice, 95000);
    });

    test('ترتيب الأخصية: صنف محدد > ماركة > تصنيف > موسم > كل المحل', () {
      final cs = [
        camp('A', 'all', [], value: 10),
        camp('S', 'season', ['winter'], value: 15),
        camp('C', 'category', ['رجالي'], value: 20),
        camp('B', 'brand', ['زارا'], value: 25),
        camp('P', 'products', ['قميص'], value: 35),
      ];
      expect(resolveDiscount(zara, cs, now)!.campaign.name, 'P');
      expect(resolveDiscount(zara, cs.where((c) => c.name != 'P'), now)!.campaign.name, 'B');
      expect(resolveDiscount(zara, cs.where((c) => c.name != 'P' && c.name != 'B'), now)!.campaign.name, 'C');
      expect(resolveDiscount(zara, cs.where((c) => !'PBC'.contains(c.name)), now)!.campaign.name, 'S');
      expect(resolveDiscount(zara, [cs.first], now)!.campaign.name, 'A');
    });

    test('عند تساوي الأخصية يغلب الأكبر تخفيضاً', () {
      final a = camp('أ', 'brand', ['زارا'], value: 20);
      final b = camp('ب', 'brand', ['زارا'], value: 35);
      expect(resolveDiscount(zara, [a, b], now)!.campaign.name, 'ب');
      final fixed = camp('مبلغ', 'brand', ['زارا'], kind: 'amount', value: 40000); // 40% من 100000
      expect(resolveDiscount(zara, [b, fixed], now)!.campaign.name, 'مبلغ');
    });
  });

  group('الاستثناء (إزالة التخصيص)', () {
    test('استثناء ماركة من تخفيض كل المحل', () {
      final all10 = camp('كل المحل', 'all', [], value: 10);
      final noNike = camp('بلا نايك', 'brand', ['نايك'], kind: 'none');
      expect(resolveDiscount(nike, [all10, noNike], now), isNull);
      expect(resolveDiscount(zara, [all10, noNike], now)!.netPrice, 90000);
    });

    test('استثناء موديل واحد من تخفيض الماركة', () {
      final zara30 = camp('زارا', 'brand', ['زارا'], value: 30);
      final noShirt = camp('قميص بلا خصم', 'products', ['قميص'], kind: 'none');
      expect(resolveDiscount(zara, [zara30, noShirt], now), isNull);
      final other = prod(9, 'بنطال', brand: 'زارا');
      expect(resolveDiscount(other, [zara30, noShirt], now)!.netPrice, 70000);
    });
  });

  group('النطاقات', () {
    test('الموديل يشمل كل المقاسات والألوان بمطابقة الاسم (يتجاهل المسافات)', () {
      final c = camp('قميص', 'products', [' قميص ']);
      expect(campaignMatches(c, prod(1, 'قميص', size: 'S')), isTrue);
      expect(campaignMatches(c, prod(2, 'قميص', size: 'XL')), isTrue);
      expect(campaignMatches(c, prod(3, 'قميص رسمي')), isFalse);
    });
    test('الماركة والتصنيف والموسم الفارغة لا تُطابق', () {
      expect(campaignMatches(camp('x', 'brand', ['']), plain), isFalse);
      expect(campaignMatches(camp('x', 'category', ['']), plain), isFalse);
      expect(campaignMatches(camp('x', 'season', ['']), plain), isFalse);
      expect(campaignMatches(camp('x', 'brand', ['زارا', 'نايك']), nike), isTrue);
    });
  });

  group('الفترة والتفعيل', () {
    test('تاريخ النهاية يشمل يومه كاملاً وتاريخ البداية من أول اليوم', () {
      final c = camp('موسم', 'all', [], from: DateTime(2026, 12, 20), to: DateTime(2026, 12, 25));
      expect(campaignIsLive(c, DateTime(2026, 12, 19, 23, 59)), isFalse);
      expect(campaignIsLive(c, DateTime(2026, 12, 20, 0, 0)), isTrue);
      expect(campaignIsLive(c, DateTime(2026, 12, 25, 23, 59)), isTrue);
      expect(campaignIsLive(c, DateTime(2026, 12, 26)), isFalse);
      expect(campaignStatus(c, DateTime(2026, 12, 1)), 'upcoming');
      expect(campaignStatus(c, DateTime(2026, 12, 22)), 'live');
      expect(campaignStatus(c, DateTime(2027, 1, 1)), 'ended');
    });
    test('الموقوفة لا تُطبَّق، والمنتهية لا تحجب العامة', () {
      final paused = camp('موقوفة', 'brand', ['زارا'], value: 50, active: false);
      final all10 = camp('كل المحل', 'all', [], value: 10);
      expect(resolveDiscount(zara, [paused, all10], now)!.campaign.name, 'كل المحل');
      final ended = camp('منتهية', 'brand', ['زارا'], value: 50, to: DateTime(2026, 1, 1));
      expect(resolveDiscount(zara, [ended, all10], now)!.campaign.name, 'كل المحل');
      expect(campaignStatus(paused, now), 'paused');
    });
  });

  group('حساب السعر', () {
    test('النسبة تُقرَّب لأقرب وحدة، والمبلغ لا ينزل عن صفر', () {
      expect(priceAfter(camp('x', 'all', [], value: 33), 1000), 670);
      expect(priceAfter(camp('x', 'all', [], value: 15), 999), 849); // 849.15
      expect(priceAfter(camp('x', 'all', [], kind: 'amount', value: 500), 300), 0);
      expect(priceAfter(camp('x', 'all', [], kind: 'amount', value: 500), 1500), 1000);
      expect(priceAfter(camp('x', 'all', [], value: 100), 1500), 0);
    });
    test('لا تخفيض إن لم يتغير السعر', () {
      expect(resolveDiscount(prod(1, 'أ', price: 0), [camp('x', 'all', [], value: 10)], now), isNull);
    });
  });

  group('التنبيه من الخسارة والأثر', () {
    test('عدد الأصناف المشمولة وكم منها دون التكلفة', () {
      final ps = [
        prod(1, 'أ', price: 100000, cost: 80000, brand: 'زارا'),
        prod(2, 'ب', price: 100000, cost: 40000, brand: 'زارا'),
        prod(3, 'ج', price: 100000, cost: 80000, brand: 'نايك'),
      ];
      final c = camp('زارا 30%', 'brand', ['زارا'], value: 30);
      final i = discountImpact(c, ps);
      expect((i.affected, i.belowCost), (2, 1)); // أ: 70000 < 80000
      expect(discountImpact(camp('كل', 'all', [], kind: 'none'), ps).belowCost, 0);
    });
    test('وصف النطاق والقيمة', () {
      expect(scopeSummary(camp('x', 'all', [])), 'كل المحل');
      expect(scopeSummary(camp('x', 'brand', ['زارا', 'نايك'])), 'ماركة: زارا، نايك');
      expect(scopeSummary(camp('x', 'season', ['winter'])), 'موسم: شتوي');
      expect(scopeSummary(camp('x', 'brand', ['أ', 'ب', 'ج', 'د', 'هـ'])), 'ماركة: أ، ب، ج و2 أخرى');
      expect(discountValueText(camp('x', 'all', [], value: 30)), '30%');
      expect(discountValueText(camp('x', 'all', [], kind: 'none')), 'استثناء');
    });
  });

  group('الحملات في قاعدة البيانات والفاتورة', () {
    late AppDatabase db;
    late Repository repo;
    setUp(() {
      db = AppDatabase.memory();
      repo = Repository(db);
    });
    tearDown(() => db.close());

    test('حفظ الحملات وتفعيلها وإيقافها وحذفها وأسماء الموديلات', () async {
      final id = await repo.saveCampaign(DiscountCampaignsCompanion.insert(
          name: 'شتاء', createdAt: DateTime(2026, 12, 1), value: const Value(30), scopeType: const Value('brand'), scopeValues: Value(encodeScope(['زارا']))));
      expect((await repo.activeCampaigns()).single.name, 'شتاء');
      await repo.setCampaignActive(id, false);
      expect(await repo.activeCampaigns(), isEmpty);
      await repo.setCampaignActive(id, true);
      await repo.deleteCampaign(id);
      expect(await repo.watchCampaigns().first, isEmpty);
      await repo.createVariants(base: ProductsCompanion.insert(name: 'قميص'), sizes: ['S', 'M'], colors: ['أزرق']);
      await repo.saveProduct(ProductsCompanion.insert(name: 'بنطال'));
      expect(await repo.modelNames(), ['بنطال', 'قميص']); // القميص مرة واحدة رغم توليفتين
    });

    test('الفاتورة تحفظ السعر الأصلي واسم التخفيض، والإجمالي بالسعر المخفَّض', () async {
      final p = await repo.saveProduct(ProductsCompanion.insert(name: 'قميص', salePrice: const Value(100000), costPrice: const Value(50000), brand: const Value('زارا')));
      await repo.saveBatch(BatchesCompanion.insert(productId: p, quantity: const Value(5)));
      final inv = await repo.createInvoice(lines: [InvoiceLine(p, 2, 70000, listPrice: 100000, discountLabel: 'زارا (30%)')], discount: 5000);
      expect(inv.subtotal, 140000);
      expect(inv.total, 135000);
      final it = (await repo.invoiceItems(inv.id)).single;
      expect((it.listPrice, it.unitPrice, it.lineTotal, it.discountLabel), (100000, 70000, 140000, 'زارا (30%)'));
    });

    test('وضع القراءة فقط يمنع إدارة الحملات', () async {
      final locked = Repository(db, isLocked: () => true);
      expect(() => locked.saveCampaign(DiscountCampaignsCompanion.insert(name: 'x', createdAt: DateTime.now())), throwsA(isA<ReadOnlyMode>()));
      expect(() => locked.deleteCampaign(1), throwsA(isA<ReadOnlyMode>()));
    });
  });
}
