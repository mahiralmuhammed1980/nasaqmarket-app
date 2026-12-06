import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/data/database.dart';
import 'package:nasaq_market/data/repository.dart';

void main() {
  late AppDatabase db;
  late Repository repo;
  setUp(() {
    db = AppDatabase.memory();
    repo = Repository(db);
  });
  tearDown(() => db.close());

  Future<int> product(String name, {int price = 100000, int cost = 50000, double stock = 10, String size = ''}) async {
    final id = await repo.saveProduct(ProductsCompanion.insert(
        name: name, salePrice: Value(price), costPrice: Value(cost), size: Value(size)));
    if (stock > 0) await repo.saveBatch(BatchesCompanion.insert(productId: id, quantity: Value(stock), cost: Value(cost)));
    return id;
  }

  Future<int> cashBalance() async => (await repo.cashSummary()).cashBalance;
  Future<Invoice> inv(int id) => (db.select(db.invoices)..where((t) => t.id.equals(id))).getSingle();
  Future<List<InvoiceItem>> items(int invoiceId) => repo.invoiceItems(invoiceId);

  group('إرجاع بلا استبدال', () {
    test('إرجاع جزئي: المخزون يعود، ونقد الصندوق يخرج بسعر البيع، والتكلفة الأصلية محفوظة', () async {
      final p = await product('قميص', stock: 10);
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 3, 100000)]); // 300000
      expect(await repo.stockOf(p), 7);
      expect(await cashBalance(), 300000);
      final it = (await items(i.id)).single;
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}, note: 'مقاس غير مناسب');
      expect((r.total, r.cashRefund, r.number), (100000, 100000, 'RET-000001'));
      expect(await repo.stockOf(p), 8);
      expect(await cashBalance(), 200000);
      final after = await inv(i.id);
      expect((after.returnedAmount, after.refundedAmount, after.paymentStatus, after.remaining), (100000, 100000, 'paid', 0));
      // دفعة المرتجع بتكلفة الصنف الأصلية
      final batches = await db.select(db.batches).get();
      expect(batches.last.cost, 50000);
      expect(batches.last.quantity, 1);
      // قيد الصندوق من نوع مرتجع ومرتبط بالعملية
      final cash = (await db.select(db.cashEntries).get()).last;
      expect((cash.kind, cash.amount, cash.refType, cash.refId), ('sale_return', -100000, 'return', r.id));
    });

    test('الإرجاع بسعر البيع بعد تخفيض الصنف (لا بالسعر الأصلي)', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 2, 70000, listPrice: 100000, discountLabel: 'زارا')]); // 140000
      final it = (await items(i.id)).single;
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      expect(r.total, 70000);
      expect(await cashBalance(), 70000);
    });

    test('خصم الفاتورة يُوزَّع على المرتجع، والإرجاع الكامل يعيد الإجمالي بالضبط', () async {
      final a = await product('أ', price: 100000);
      final b = await product('ب', price: 50000);
      final i = await repo.createInvoice(lines: [InvoiceLine(a, 1, 100000), InvoiceLine(b, 1, 50000)], discount: 15000); // 150000-15000=135000
      final its = await items(i.id);
      final ia = its.firstWhere((x) => x.productName == 'أ');
      final ib = its.firstWhere((x) => x.productName == 'ب');
      final r1 = await repo.createReturn(invoiceId: i.id, quantities: {ia.id: 1});
      expect(r1.total, 90000); // 100000 × 0.9
      final r2 = await repo.createReturn(invoiceId: i.id, quantities: {ib.id: 1});
      expect(r2.total, 45000);
      expect(r1.total + r2.total, 135000); // مجموع المرتجعات = إجمالي الفاتورة
      expect(await cashBalance(), 0);
      expect((await inv(i.id)).remaining, 0);
    });

    test('إرجاع كامل بتقريب غير دقيق لا يترك فرق وحدات', () async {
      final p = await product('ص', price: 33333);
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 3, 33333)], discount: 1); // 99999 - 1
      final it = (await items(i.id)).single;
      final r1 = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      final r2 = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      final r3 = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      expect(r1.total + r2.total + r3.total, i.total);
      expect(await cashBalance(), 0);
    });

    test('لا يُسمح بإرجاع أكثر من المباع ولا من المتبقي، ولا بعملية فارغة', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 2, 100000)]);
      final it = (await items(i.id)).single;
      await expectLater(repo.createReturn(invoiceId: i.id, quantities: {it.id: 3}), throwsStateError);
      await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      await expectLater(repo.createReturn(invoiceId: i.id, quantities: {it.id: 2}), throwsStateError);
      await expectLater(repo.createReturn(invoiceId: i.id, quantities: {}), throwsArgumentError);
      await expectLater(repo.createReturn(invoiceId: i.id, quantities: {it.id: 0}), throwsArgumentError);
      expect(await repo.returnedQuantities(i.id), {it.id: 1.0});
      expect(await repo.stockOf(p), 9); // 10 − 2 + 1
    });

    test('الفشل يلغي كل شيء (لا دفعة ولا قيد صندوق ولا رقم مستهلك)', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 1, 100000)]);
      final it = (await items(i.id)).single;
      final before = await cashBalance();
      await expectLater(repo.createReturn(invoiceId: i.id, quantities: {it.id: 5}), throwsStateError);
      expect(await cashBalance(), before);
      expect(await db.select(db.salesReturns).get(), isEmpty);
      expect((await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1})).number, 'RET-000001');
    });
  });

  group('فاتورة غير مسددة بالكامل', () {
    test('المرتجع يُخصم من الدين أولاً ولا يُرَدّ نقداً إلا الزائد', () async {
      final p = await product('قميص');
      // إجمالي 100000، دفع الزبون 30000، متبقٍ 70000
      final i = await repo.createInvoice(customerName: 'علي', lines: [InvoiceLine(p, 1, 100000)], paidAmount: 30000);
      expect(await cashBalance(), 30000);
      expect(await repo.customerReceivables(), 70000);
      final it = (await items(i.id)).single;
      // ملحوظة: القطعة الوحيدة؛ نُنشئ فاتورة أكبر لاختبار الإرجاع الجزئي
      final j = await repo.createInvoice(customerName: 'علي', lines: [InvoiceLine(p, 2, 100000)], paidAmount: 30000); // 200000، متبقٍ 170000
      final jt = (await items(j.id)).single;
      final r1 = await repo.createReturn(invoiceId: j.id, quantities: {jt.id: 1}); // 100000 < 170000
      expect((r1.total, r1.cashRefund), (100000, 0)); // لا نقد: خُصم من الدين
      var jj = await inv(j.id);
      expect((jj.remaining, jj.paymentStatus), (70000, 'partial'));
      final r2 = await repo.createReturn(invoiceId: j.id, quantities: {jt.id: 1}); // متبقٍ 70000، المرتجع 100000 ← يُرَدّ 30000
      expect((r2.total, r2.cashRefund), (100000, 30000));
      jj = await inv(j.id);
      expect((jj.remaining, jj.paymentStatus), (0, 'paid'));
      expect(await cashBalance(), 30000 + 30000 - 30000); // دفعتان 30000+30000 ثم ردّ 30000
      expect(await repo.customerReceivables(), 70000); // فاتورة i فقط
      expect(it.quantity, 1);
    });

    test('سداد المتبقي بعد مرتجع يحسب على الصافي', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 2, 100000)], paidAmount: 50000); // متبقٍ 150000
      final it = (await items(i.id)).single;
      await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}); // الصافي 100000، المقبوض 50000 ← متبقٍ 50000
      expect((await inv(i.id)).remaining, 50000);
      await repo.settleInvoice(i.id);
      final done = await inv(i.id);
      expect((done.remaining, done.paymentStatus), (0, 'paid'));
      expect(await cashBalance(), 100000); // 50000 + سداد 50000
    });
  });

  group('الاستبدال', () {
    test('مقاس بمقاس بالسعر نفسه: لا فرق ولا حركة نقد', () async {
      final m = await product('قميص', size: 'M');
      final l = await product('قميص', size: 'L');
      final i = await repo.createInvoice(lines: [InvoiceLine(m, 1, 100000)]);
      final it = (await items(i.id)).single;
      final cashBefore = await cashBalance();
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}, exchangeLines: [InvoiceLine(l, 1, 100000)]);
      expect((r.total, r.cashRefund), (100000, 0));
      expect(r.exchangeInvoiceId, isNotNull);
      expect(await cashBalance(), cashBefore); // لا نقد دخل ولا خرج
      expect(await repo.stockOf(m), 10); // رجع
      expect(await repo.stockOf(l), 9); // خرج الجديد
      final ex = await inv(r.exchangeInvoiceId!);
      expect((ex.total, ex.paidAmount, ex.paymentStatus), (100000, 100000, 'paid'));
      expect(ex.notes, contains('RET-000001'));
    });

    test('الجديد أغلى: يدفع الزبون الفرق نقداً فقط', () async {
      final a = await product('بنطال', price: 100000);
      final b = await product('معطف', price: 160000);
      final i = await repo.createInvoice(lines: [InvoiceLine(a, 1, 100000)]);
      final it = (await items(i.id)).single;
      final before = await cashBalance();
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}, exchangeLines: [InvoiceLine(b, 1, 160000)]);
      expect(r.cashRefund, 0);
      expect(await cashBalance(), before + 60000); // الفرق فقط
      expect((await inv(r.exchangeInvoiceId!)).paymentStatus, 'paid');
    });

    test('الجديد أرخص: يُرَدّ الفرق نقداً من الصندوق', () async {
      final a = await product('معطف', price: 160000);
      final b = await product('وشاح', price: 100000);
      final i = await repo.createInvoice(lines: [InvoiceLine(a, 1, 160000)]);
      final it = (await items(i.id)).single;
      final before = await cashBalance();
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}, exchangeLines: [InvoiceLine(b, 1, 100000)]);
      expect((r.total, r.cashRefund), (160000, 60000));
      expect(await cashBalance(), before - 60000);
    });

    test('استبدال صنف بصنفين مع خصم على الفاتورة الجديدة', () async {
      final a = await product('أ', price: 100000);
      final b = await product('ب', price: 80000);
      final c = await product('ج', price: 80000);
      final i = await repo.createInvoice(lines: [InvoiceLine(a, 1, 100000)]);
      final it = (await items(i.id)).single;
      final before = await cashBalance();
      final r = await repo.createReturn(
          invoiceId: i.id,
          quantities: {it.id: 1},
          exchangeLines: [InvoiceLine(b, 1, 80000), InvoiceLine(c, 1, 80000)],
          exchangeDiscount: 10000); // 150000
      expect((await inv(r.exchangeInvoiceId!)).total, 150000);
      expect(await cashBalance(), before + 50000); // 150000 − رصيد 100000
    });

    test('الاستبدال على فاتورة غير مسددة: الدين يُخصم أولاً ثم يدفع الزبون', () async {
      final a = await product('أ', price: 100000);
      final b = await product('ب', price: 100000);
      final i = await repo.createInvoice(lines: [InvoiceLine(a, 1, 100000)], paidAmount: 40000); // متبقٍ 60000
      final it = (await items(i.id)).single;
      final before = await cashBalance(); // 40000
      // المرتجع 100000: 60000 تُخصم من الدين، 40000 رصيد للزبون يُطبَّق على الجديد (100000) ← يدفع 60000
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1}, exchangeLines: [InvoiceLine(b, 1, 100000)]);
      expect(r.cashRefund, 0);
      expect(await cashBalance(), before + 60000);
      expect((await inv(i.id)).remaining, 0);
    });
  });

  group('التقارير والحماية', () {
    test('صافي المبيعات والربح وديون الزبائن بعد المرتجعات', () async {
      final p = await product('قميص', price: 100000, cost: 40000);
      final start = DateTime.now().subtract(const Duration(hours: 1));
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 3, 100000)]); // مبيعات 300000، ربح 180000
      expect(await repo.salesTotalSince(start), 300000);
      expect(await repo.profitSince(start), 180000);
      final it = (await items(i.id)).single;
      await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      expect(await repo.salesTotalSince(start), 200000);
      expect(await repo.profitSince(start), 120000); // 200000 − تكلفة 80000
    });

    test('لا يُحذف مستند له مرتجعات، ولا تُعدَّل الفاتورة القديمة بلا مرتجع', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 2, 100000)]);
      final j = await repo.createInvoice(lines: [InvoiceLine(p, 1, 100000)]);
      final it = (await items(i.id)).single;
      await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      await expectLater(repo.voidInvoice(i.id), throwsStateError);
      await repo.voidInvoice(j.id); // فاتورة بلا مرتجعات تُحذف كما قبل
      expect(await db.select(db.invoices).get(), hasLength(1));
    });

    test('وضع القراءة فقط يمنع الإرجاع', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 1, 100000)]);
      final it = (await items(i.id)).single;
      final locked = Repository(db, isLocked: () => true);
      expect(() => locked.createReturn(invoiceId: i.id, quantities: {it.id: 1}), throwsA(isA<ReadOnlyMode>()));
    });

    test('معاينة الإرجاع تطابق التنفيذ', () async {
      final p = await product('قميص');
      final i = await repo.createInvoice(lines: [InvoiceLine(p, 2, 100000)], discount: 20000); // 180000
      final it = (await items(i.id)).single;
      final plan = await repo.previewReturn(i.id, {it.id: 1});
      expect((plan.value, plan.owed, plan.remainingBefore), (90000, 90000, 0));
      final r = await repo.createReturn(invoiceId: i.id, quantities: {it.id: 1});
      expect(r.total, plan.value);
    });
  });
}
