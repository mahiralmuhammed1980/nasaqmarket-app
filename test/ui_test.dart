import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/app_state.dart';
import 'package:nasaq_market/core/business.dart';
import 'package:nasaq_market/core/discounts.dart';
import 'package:nasaq_market/data/database.dart';
import 'package:nasaq_market/data/repository.dart';
import 'package:nasaq_market/ui/supplier_statement_page.dart';
import 'package:nasaq_market/services/kv_store.dart';
import 'package:nasaq_market/ui/app.dart';

const money6000 = '6,000 ل.س';

Future<AppController> boot(WidgetTester t,
    {Size size = const Size(420, 900), bool activated = true, KvStore? kv, BusinessType? type = BusinessType.general}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final c = AppController(database: AppDatabase.memory(), kvStore: kv ?? MemoryKv(), forceSignedIn: activated, presetType: type, freeUntil: DateTime(2100));
  await t.pumpWidget(NasaqApp(controller: c));
  await t.runAsync(() => c.init());
  await t.pump(const Duration(milliseconds: 100));
  return c;
}

/// بديل pumpAndSettle: المؤشرات الدوّارة تمنع الاستقرار، وقاعدة البيانات تحتاج وقتاً حقيقياً.
Future<void> settle(WidgetTester t, {int rounds = 3}) async {
  for (var i = 0; i < rounds; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump(const Duration(milliseconds: 350));
  }
}

Future<void> finish(WidgetTester t, AppController c) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  testWidgets('الهاتف: شريط سفلي وكل التبويبات تُفتح بلا أخطاء', (t) async {
    final c = await boot(t);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    for (final label in ['المخزون', 'المبيعات', 'المشتريات', 'الصندوق', 'المزيد', 'الرئيسية']) {
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull, reason: label);
    }
    await finish(t, c);
  });

  testWidgets('التابلت: شريط جانبي', (t) async {
    final c = await boot(t, size: const Size(1100, 800));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('بدون تسجيل دخول تظهر شاشة Google ولا يُفتح التطبيق', (t) async {
    final c = await boot(t, activated: false);
    expect(find.text('تسجيل الدخول بحساب Google'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await finish(t, c);
  });

  testWidgets('بعد تسجيل الدخول أول مرة يُطلب اختيار نوع النشاط ثم يُفتح التطبيق', (t) async {
    final c = await boot(t, type: null);
    expect(find.text('ما نوع محلك؟'), findsOneWidget);
    expect(find.text('سوبر ماركت / بقالية'), findsNothing); // الأنواع الأخرى مخفية
    await t.tap(find.text('ملابس'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextFormField, 'اسم المحل (يظهر في الفواتير)'), 'محل الأناقة');
    await t.tap(find.text('ابدأ'));
    await settle(t);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(c.cfg.type, BusinessType.clothes);
    expect(c.cfg.variants, isTrue);
    expect(c.store.name, 'محل الأناقة');
    // يُحفظ في قاعدة البيانات (فيدخل في النسخ الاحتياطي)
    expect((await t.runAsync(() => StoreConfig.load(c.db)))!.type, BusinessType.clothes);
    await finish(t, c);
  });

  testWidgets('عند تفعيل PIN يُطلب قبل الدخول', (t) async {
    final kv = MemoryKv();
    final c0 = AppController(kvStore: kv);
    await c0.pin.setPin('123456');
    final c = await boot(t, kv: kv);
    expect(find.text('أدخل رمز الدخول'), findsOneWidget);
    for (final d in '123456'.split('')) {
      await t.tap(find.text(d));
      await t.pump();
    }
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(NavigationBar), findsOneWidget);
    await finish(t, c);
  });

  testWidgets('إضافة صنف من الواجهة يظهر في القائمة', (t) async {
    final c = await boot(t);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('المخزون')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('صنف جديد'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextFormField, 'اسم الصنف *'), 'أموكسيل 500');
    await t.enterText(find.widgetWithText(TextFormField, 'سعر البيع'), '7500');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.text('أموكسيل 500'), findsOneWidget);
    final rows = await t.runAsync(() => c.db.select(c.db.products).get());
    expect(rows!.single.salePrice, 7500);
    await finish(t, c);
  });

  testWidgets('الحقل المطلوب يمنع الحفظ', (t) async {
    final c = await boot(t);
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('المخزون')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('صنف جديد'));
    await settle(t);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.text('هذا الحقل مطلوب'), findsOneWidget);
    await finish(t, c);
  });

  testWidgets('لوحة التحكم تعرض الأصناف القريبة من الانتهاء والأصناف المنخفضة', (t) async {
    final db = AppDatabase.memory();
    final pid = await t.runAsync(() async {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(name: 'حليب تجريبي', minStock: const Value(20), trackExpiry: const Value(true)));
      await db.into(db.batches).insert(BatchesCompanion.insert(
          productId: p, quantity: const Value(5), expiry: Value(DateTime.now().add(const Duration(days: 20))), batchNo: const Value('Z9')));
      return p;
    });
    expect(pid, isNotNull);
    t.view.physicalSize = const Size(420, 1400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = AppController(database: db, kvStore: MemoryKv(), forceSignedIn: true, presetType: BusinessType.supermarket, freeUntil: DateTime(2100));
    await t.pumpWidget(NasaqApp(controller: c));
    await t.runAsync(() => c.init());
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 300));
    await settle(t, rounds: 4);
    expect(find.text('حليب تجريبي'), findsNWidgets(2)); // في قسم الانتهاء وقسم الانخفاض
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  Future<void> tab(WidgetTester t, String label) async {
    await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
    await settle(t);
  }

  testWidgets('الصندوق: إدخال رصيد افتتاحي ومصروف من الواجهة', (t) async {
    final c = await boot(t);
    await tab(t, 'الصندوق');
    expect(find.text('لا توجد حركات.\nابدأ بإدخال الرصيد الافتتاحي من «حركة جديدة».'), findsOneWidget);
    await t.tap(find.text('حركة جديدة'));
    await settle(t);
    await t.tap(find.text('رصيد افتتاحي'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextFormField, 'المبلغ *'), '100000');
    await t.tap(find.text('حفظ'));
    await settle(t);
    await t.tap(find.text('حركة جديدة'));
    await settle(t);
    await t.tap(find.text('مصروف'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextFormField, 'المبلغ *'), '15000');
    await t.tap(find.text('حفظ'));
    await settle(t);
    final s = await t.runAsync(() => c.repo.cashSummary());
    expect(s!.cashBalance, 85000);
    expect(find.textContaining('85,000'), findsWidgets);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('الصندوق: مبلغ فارغ يُرفض', (t) async {
    final c = await boot(t);
    await tab(t, 'الصندوق');
    await t.tap(find.text('حركة جديدة'));
    await settle(t);
    await t.tap(find.text('مصروف'));
    await settle(t);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.text('أدخل مبلغاً أكبر من صفر'), findsOneWidget);
    expect((await t.runAsync(() => c.repo.cashSummary()))!.totalBalance, 0);
    await finish(t, c);
  });

  testWidgets('ملابس: إنشاء توليفات المقاس واللون من نموذج الصنف', (t) async {
    final c = await boot(t, type: BusinessType.clothes);
    await tab(t, 'المخزون');
    await t.tap(find.text('صنف جديد'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextFormField, 'اسم الصنف *'), 'قميص');
    await t.enterText(find.widgetWithText(TextFormField, 'سعر البيع'), '15000');
    await t.ensureVisible(find.text('M'));
    await t.tap(find.text('M'));
    await t.tap(find.text('L'));
    await t.ensureVisible(find.text('أزرق'));
    await t.tap(find.text('أزرق'));
    await t.pump();
    expect(find.text('سيُنشأ 2 صنفاً'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextFormField, 'الكمية لكل متغيّر'), '4');
    await t.tap(find.text('حفظ'));
    await settle(t);
    final rows = await t.runAsync(() => Repository(c.db).watchProducts().first);
    expect(rows!.length, 2);
    expect(rows.map((r) => r.product.displayName).toSet(), {'قميص - L - أزرق', 'قميص - M - أزرق'});
    expect(rows.every((r) => r.stock == 4), isTrue);
    expect(find.text('قميص - M - أزرق'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('سوبر ماركت: فاتورة بلا اسم زبون وبكمية عشرية من الواجهة', (t) async {
    final db = AppDatabase.memory();
    await t.runAsync(() async {
      final p = await db.into(db.products).insert(ProductsCompanion.insert(name: 'جبنة', salePrice: const Value(40000), unit: const Value('كغ')));
      await db.into(db.batches).insert(BatchesCompanion.insert(productId: p, quantity: const Value(10)));
    });
    t.view.physicalSize = const Size(700, 1800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = AppController(database: db, kvStore: MemoryKv(), forceSignedIn: true, presetType: BusinessType.supermarket, freeUntil: DateTime(2100));
    await t.pumpWidget(NasaqApp(controller: c));
    await t.runAsync(() => c.init());
    await settle(t);
    await tab(t, 'المبيعات');
    await t.tap(find.text('فاتورة جديدة'));
    await settle(t);
    await t.tap(find.text('إضافة صنف'));
    await settle(t);
    await t.tap(find.text('جبنة').last);
    await settle(t);
    // تعديل الكمية إلى 2.5 كغ بالضغط على الرقم
    await t.tap(find.text('1').first);
    await settle(t);
    await t.enterText(find.byType(TextField).last, '2.5');
    await t.tap(find.text('حفظ'));
    await settle(t);
    await t.ensureVisible(find.text('حفظ الفاتورة'));
    await t.tap(find.text('حفظ الفاتورة'));
    await settle(t, rounds: 5);
    final inv = await t.runAsync(() => db.select(db.invoices).get());
    expect(inv!.length, 1);
    expect(inv.single.customerName, '');
    expect(inv.single.total, 100000);
    expect(await t.runAsync(() => c.repo.stockOf(1)), 7.5);
    expect((await t.runAsync(() => c.repo.cashSummary()))!.cashBalance, 100000);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('كشف حساب المورد يعرض الرصيد المحسوب', (t) async {
    final db = AppDatabase.memory();
    late int sup;
    await t.runAsync(() async {
      final repo = Repository(db);
      sup = await repo.saveSupplier(SuppliersCompanion.insert(name: 'مورد الشام', openingBalance: const Value(1000)));
      final p = await repo.saveProduct(ProductsCompanion.insert(name: 'منتج'));
      final o = await repo.createOrder(supplierId: sup, items: [(oid) => PurchaseOrderItemsCompanion.insert(orderId: oid, productId: p, quantity: 10, unitCost: 700)]);
      await repo.receiveOrder(o, paid: 2000);
    });
    t.view.physicalSize = const Size(420, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = AppController(database: db, kvStore: MemoryKv(), forceSignedIn: true, presetType: BusinessType.supermarket, freeUntil: DateTime(2100));
    await t.pumpWidget(NasaqApp(controller: c));
    await t.runAsync(() => c.init());
    await settle(t);
    // 1000 + 7000 - 2000 = 6000
    final nav = Navigator.of(t.element(find.byType(Scaffold).first));
    nav.push(MaterialPageRoute(builder: (_) => SupplierStatementPage(supplierId: sup)));
    await settle(t, rounds: 4);
    expect(find.text('كشف حساب: مورد الشام'), findsOneWidget);
    expect(find.text(money6000), findsWidgets);
    expect(find.text('رصيد افتتاحي (ذمم سابقة)'), findsOneWidget);
    expect(find.text('أمر شراء #1'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('إضافة صنف بماركة وموسم من الواجهة ثم تصفية القائمة بهما', (t) async {
    final c = await boot(t, type: BusinessType.fashion);
    await tab(t, 'المخزون');
    Future<void> add(String name, String brand, String season) async {
      await t.tap(find.text('صنف جديد'));
      await settle(t);
      await t.enterText(find.widgetWithText(TextFormField, 'اسم الصنف *'), name);
      await t.enterText(find.widgetWithText(TextFormField, 'الماركة'), brand);
      await t.tap(find.byType(DropdownButtonFormField<String>).first);
      await settle(t);
      await t.tap(find.text(season).last);
      await settle(t);
      await t.tap(find.text('حفظ'));
      await settle(t);
    }

    await add('قميص', 'زارا', 'صيفي');
    await add('معطف', 'نايك', 'شتوي');
    final rows = await t.runAsync(() => c.db.select(c.db.products).get());
    expect(rows!.map((p) => (p.name, p.brand, p.season)).toSet(), {('قميص', 'زارا', 'summer'), ('معطف', 'نايك', 'winter')});
    expect(find.text('قميص'), findsOneWidget);
    expect(find.text('معطف'), findsOneWidget);
    // تصفية بالموسم
    await t.dragUntilVisible(find.text('كل المواسم'), find.byType(ListView).first, const Offset(300, 0));
    await t.ensureVisible(find.text('كل المواسم')); // إظهار كامل الشريحة قبل النقر (لا على حافة الشاشة)
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('كل المواسم'));
    await settle(t);
    await t.tap(find.text('شتوي'));
    await settle(t);
    expect(find.text('قميص'), findsNothing);
    expect(find.text('معطف'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  Future<AppController> bootWith(WidgetTester t, AppDatabase db, {Size size = const Size(700, 1800)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final c = AppController(database: db, kvStore: MemoryKv(), forceSignedIn: true, presetType: BusinessType.fashion, freeUntil: DateTime(2100));
    await t.pumpWidget(NasaqApp(controller: c));
    await t.runAsync(() => c.init());
    await settle(t);
    return c;
  }

  Future<void> seedFashion(WidgetTester t, AppDatabase db) => t.runAsync(() async {
        final shirt = await db.into(db.products).insert(ProductsCompanion.insert(
            name: 'قميص', salePrice: const Value(100000), costPrice: const Value(50000), brand: const Value('زارا')));
        final shoe = await db.into(db.products).insert(ProductsCompanion.insert(
            name: 'حذاء', salePrice: const Value(200000), costPrice: const Value(100000), brand: const Value('نايك')));
        for (final id in [shirt, shoe]) {
          await db.into(db.batches).insert(BatchesCompanion.insert(productId: id, quantity: const Value(5)));
        }
        await db.into(db.discountCampaigns).insert(DiscountCampaignsCompanion.insert(
            name: 'كل المحل', createdAt: DateTime(2026, 1, 1), value: const Value(10)));
        await db.into(db.discountCampaigns).insert(DiscountCampaignsCompanion.insert(
            name: 'زارا', createdAt: DateTime(2026, 1, 2), value: const Value(30), scopeType: const Value('brand'), scopeValues: Value(encodeScope(['زارا']))));
      });

  testWidgets('الفاتورة تطبّق التخفيض الأخص تلقائياً (زارا 30% والباقي 10%) ثم خصم يدوي مع تنبيه التكلفة', (t) async {
    final db = AppDatabase.memory();
    await seedFashion(t, db);
    final c = await bootWith(t, db);
    await tab(t, 'المبيعات');
    await t.tap(find.text('فاتورة جديدة'));
    await settle(t);
    for (final n in ['قميص', 'حذاء']) {
      await t.tap(find.text('إضافة صنف'));
      await settle(t);
      await t.tap(find.text(n).last);
      await settle(t);
    }
    expect(find.textContaining('70,000'), findsWidgets); // قميص زارا: 100000 − 30%
    expect(find.textContaining('180,000'), findsWidgets); // حذاء: 200000 − 10%
    expect(find.textContaining('تخفيض: زارا (30%)'), findsOneWidget);
    expect(find.textContaining('تخفيض: كل المحل (10%)'), findsOneWidget);
    // خصم يدوي على القميص: 60% ← 40000 أقل من التكلفة 50000
    await t.tap(find.text('قميص'));
    await settle(t);
    await t.tap(find.text('نسبة %'));
    await t.pump();
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '60');
    await t.pump();
    expect(find.textContaining('السعر بعد الخصم: 40,000'), findsOneWidget);
    expect(find.textContaining('تنبيه: أقل من التكلفة'), findsOneWidget);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.textContaining('تنبيه: السعر أقل من التكلفة'), findsOneWidget);
    expect(find.textContaining('تخفيض: خصم يدوي'), findsOneWidget);
    await t.ensureVisible(find.text('حفظ الفاتورة'));
    await t.tap(find.text('حفظ الفاتورة'));
    await settle(t, rounds: 5);
    final items = await t.runAsync(() => c.db.select(c.db.invoiceItems).get());
    final byName = {for (final i in items!) i.productName: i};
    expect((byName['قميص']!.listPrice, byName['قميص']!.unitPrice, byName['قميص']!.discountLabel), (100000, 40000, 'خصم يدوي'));
    expect((byName['حذاء']!.listPrice, byName['حذاء']!.unitPrice, byName['حذاء']!.discountLabel), (200000, 180000, 'كل المحل (10%)'));
    final inv = (await t.runAsync(() => c.db.select(c.db.invoices).get()))!.single;
    expect(inv.total, 220000); // 40000 + 180000
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('إنشاء حملة تخفيض من الواجهة (ماركة زارا 30%) وتظهر في القائمة وتؤثر على البيع', (t) async {
    final db = AppDatabase.memory();
    await t.runAsync(() async {
      await db.into(db.products).insert(ProductsCompanion.insert(name: 'قميص', salePrice: const Value(100000), costPrice: const Value(80000), brand: const Value('زارا')));
    });
    final c = await bootWith(t, db);
    await tab(t, 'المزيد');
    await t.tap(find.text('التخفيضات'));
    await settle(t);
    await t.tap(find.text('حملة جديدة'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextFormField, 'اسم الحملة *'), 'تخفيضات الشتاء');
    await t.enterText(find.widgetWithText(TextFormField, 'النسبة % *'), '30');
    await t.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await settle(t);
    await t.tap(find.text('ماركة').last);
    await settle(t);
    await t.tap(find.text('اختيار'));
    await settle(t);
    await t.tap(find.text('زارا').last);
    await t.pump();
    await t.tap(find.text('تم (1)'));
    await settle(t);
    // تنبيه: 100000 − 30% = 70000 أقل من التكلفة 80000
    expect(find.textContaining('تشمل 1 صنفاً'), findsOneWidget);
    expect(find.textContaining('سيُباع بأقل من التكلفة'), findsOneWidget);
    await t.tap(find.text('حفظ'));
    await settle(t);
    final saved = await t.runAsync(() => c.db.select(c.db.discountCampaigns).get());
    expect(saved!.single.name, 'تخفيضات الشتاء');
    expect((saved.single.kind, saved.single.value, saved.single.scopeType), ('percent', 30, 'brand'));
    expect(decodeScope(saved.single.scopeValues), ['زارا']);
    expect(find.textContaining('تخفيضات الشتاء'), findsOneWidget);
    expect(find.text('جارية'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  Future<void> openReturn(WidgetTester t) async {
    await tab(t, 'المبيعات');
    await t.tap(find.text('زبون نقدي').first);
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert));
    await settle(t);
    await t.tap(find.text('إرجاع / استبدال'));
    await settle(t);
  }

  testWidgets('إرجاع جزئي نقداً من الفاتورة: المخزون يعود والصندوق ينقص وتظهر في المرتجعات', (t) async {
    final db = AppDatabase.memory();
    late int p;
    await t.runAsync(() async {
      final repo = Repository(db);
      p = await repo.saveProduct(ProductsCompanion.insert(name: 'قميص', salePrice: const Value(100000), costPrice: const Value(50000)));
      await repo.saveBatch(BatchesCompanion.insert(productId: p, quantity: const Value(10), cost: const Value(50000)));
      await repo.createInvoice(lines: [InvoiceLine(p, 3, 100000)]);
    });
    final c = await bootWith(t, db);
    await openReturn(t);
    expect(find.textContaining('المتاح للإرجاع 3'), findsOneWidget);
    await t.tap(find.byIcon(Icons.add_circle_outline).first);
    await t.pump();
    await t.tap(find.byIcon(Icons.add_circle_outline).first);
    await t.pump();
    expect(find.text('يُرَدّ للزبون نقداً'), findsOneWidget);
    expect(find.textContaining('200,000'), findsWidgets);
    await t.tap(find.text('تأكيد الإرجاع'));
    await settle(t);
    await t.tap(find.text('تأكيد'));
    await settle(t, rounds: 5);
    final rets = await t.runAsync(() => c.db.select(c.db.salesReturns).get());
    expect((rets!.single.total, rets.single.cashRefund), (200000, 200000));
    expect(await t.runAsync(() => c.repo.stockOf(p)), 9); // 10 − 3 + 2
    expect((await t.runAsync(() => c.repo.cashSummary()))!.cashBalance, 100000); // 300000 − 200000
    // تظهر في تبويب المرتجعات (بعد الرجوع من تفاصيل الفاتورة)
    await t.tap(find.byType(BackButton).first);
    await settle(t);
    await t.tap(find.text('المرتجعات'));
    await settle(t);
    expect(find.textContaining('RET-000001 • فاتورة'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('استبدال مقاس بمقاس بالسعر نفسه من الواجهة: لا حركة نقد والمخزون يتبدّل', (t) async {
    final db = AppDatabase.memory();
    late int m, l;
    await t.runAsync(() async {
      final repo = Repository(db);
      m = await repo.saveProduct(ProductsCompanion.insert(name: 'قميص', size: const Value('M'), salePrice: const Value(100000), costPrice: const Value(50000)));
      l = await repo.saveProduct(ProductsCompanion.insert(name: 'قميص', size: const Value('L'), salePrice: const Value(100000), costPrice: const Value(50000)));
      for (final id in [m, l]) {
        await repo.saveBatch(BatchesCompanion.insert(productId: id, quantity: const Value(5), cost: const Value(50000)));
      }
      await repo.createInvoice(lines: [InvoiceLine(m, 1, 100000)]);
    });
    final c = await bootWith(t, db);
    final cashBefore = (await t.runAsync(() => c.repo.cashSummary()))!.cashBalance;
    await openReturn(t);
    await t.tap(find.byIcon(Icons.add_circle_outline).first);
    await t.pump();
    await t.tap(find.text('إضافة صنف بديل'));
    await settle(t);
    await t.tap(find.text('قميص - L').last);
    await settle(t);
    expect(find.text('لا فرق'), findsOneWidget);
    expect(find.text('تأكيد الاستبدال'), findsOneWidget);
    await t.tap(find.text('تأكيد الاستبدال'));
    await settle(t);
    await t.tap(find.text('تأكيد'));
    await settle(t, rounds: 5);
    final rets = await t.runAsync(() => c.db.select(c.db.salesReturns).get());
    expect(rets!.single.exchangeInvoiceId, isNotNull);
    expect(rets.single.cashRefund, 0);
    expect(await t.runAsync(() => c.repo.stockOf(m)), 5); // رجع
    expect(await t.runAsync(() => c.repo.stockOf(l)), 4); // خرج
    expect((await t.runAsync(() => c.repo.cashSummary()))!.cashBalance, cashBefore);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });

  testWidgets('لوحة المقاسات: عرض الموديلات ثم الشبكة بالكميات، إنشاء توليفة ناقصة وإضافة مقاس', (t) async {
    final db = AppDatabase.memory();
    await t.runAsync(() async {
      final repo = Repository(db);
      // قميص زارا: S,M × أزرق,أسود بكمية 4 لكل توليفة، ثم نُفد (M,أسود) وتُحذف توليفة (S,أسود)
      final ids = await repo.createVariants(
          base: ProductsCompanion.insert(name: 'قميص', brand: const Value('زارا'), salePrice: const Value(100000), minStock: const Value(1)),
          sizes: ['S', 'M'],
          colors: ['أزرق', 'أسود'],
          initialQty: 4);
      final ps = await repo.watchProducts().first;
      int idOf(String s, String c) => ps.firstWhere((p) => p.product.size == s && p.product.color == c).product.id;
      await db.customStatement('UPDATE batches SET quantity = 0 WHERE product_id = ${idOf('M', 'أسود')}');
      await db.customStatement('DELETE FROM batches WHERE product_id = ${idOf('S', 'أسود')}');
      await db.customStatement('DELETE FROM products WHERE id = ${idOf('S', 'أسود')}');
      expect(ids.length, 4);
    });
    final c = await bootWith(t, db);
    await tab(t, 'المخزون');
    await t.tap(find.text('الموديلات'));
    await settle(t);
    expect(find.text('قميص'), findsOneWidget);
    expect(find.textContaining('3 توليفة'), findsOneWidget);
    expect(find.text('نفد 1'), findsOneWidget);
    await t.tap(find.text('قميص'));
    await settle(t);
    // الشبكة: رؤوس المقاسات والألوان ومجاميعها
    expect(find.text('S'), findsOneWidget);
    expect(find.text('M'), findsOneWidget);
    expect(find.text('أزرق'), findsOneWidget);
    expect(find.text('أسود'), findsOneWidget);
    // المجموع: S-أزرق 4 + M-أزرق 4 + M-أسود 0 (نفد) = 8، ومجموع صف الأزرق 8 وعمود M 4
    expect(find.text('8'), findsWidgets);
    expect(find.text('إجمالي القطع'), findsOneWidget);
    expect(find.text('0'), findsWidgets); // خلية النفاد
    // نقر على «+» (التوليفة الناقصة S-أسود) وإنشاؤها بكمية 2
    await t.tap(find.byIcon(Icons.add).first);
    await settle(t);
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '2');
    await t.tap(find.text('إنشاء'));
    await settle(t);
    var all = await t.runAsync(() => c.repo.watchProducts().first);
    expect(all!.length, 4);
    expect(all.firstWhere((p) => p.product.size == 'S' && p.product.color == 'أسود').stock, 2);
    // إضافة مقاس XL عبر زر الإضافة
    await t.tap(find.byIcon(Icons.add_box_outlined));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'مقاسات أخرى (افصل بفاصلة)'), 'XL');
    await t.tap(find.text('إضافة'));
    await settle(t);
    all = await t.runAsync(() => c.repo.watchProducts().first);
    expect(all!.length, 6); // XL × (أزرق، أسود)
    expect(all.where((p) => p.product.size == 'XL').length, 2);
    expect(find.text('XL'), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t, c);
  });
}
