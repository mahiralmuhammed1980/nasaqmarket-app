import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/data/database.dart';
import 'package:nasaq_market/data/repository.dart';

import 'generated_migrations/schema.dart';

void main() {
  late SchemaVerifier verifier;
  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('الترحيل من الإصدار 1 إلى 4 يحفظ بيانات المحل كاملة ويضيف الماركة والموسم والتخفيضات والمرتجعات', () async {
    final schema = await verifier.schemaAt(1);
    final raw = schema.rawDatabase;
    raw.execute("INSERT INTO suppliers(name, phone) VALUES ('مورد قديم', '011')");
    raw.execute("INSERT INTO products(name, sale_price, cost_price, barcode, size, color) VALUES ('قميص', 15000, 8000, '6221000000011', 'M', 'أزرق')");
    raw.execute("INSERT INTO batches(product_id, quantity) VALUES (1, 25.5)");
    raw.execute("INSERT INTO invoices(number, created_at, customer_name, subtotal, total, paid_amount) "
        "VALUES ('INV-000001', strftime('%s','now'), 'أحمد', 30000, 30000, 30000)");
    raw.execute("INSERT INTO invoice_items(invoice_id, product_id, product_name, quantity, unit_price, line_total) "
        "VALUES (1, 1, 'قميص - M - أزرق', 2, 15000, 30000)");
    raw.execute("INSERT INTO cash_entries(created_at, kind, method, amount) VALUES (strftime('%s','now'), 'sale', 'cash', 30000)");
    raw.execute("INSERT INTO app_settings(key, value) VALUES ('store_name', 'محل الأناقة')");
    raw.execute("INSERT INTO app_settings(key, value) VALUES ('invoice_counter', '1')");

    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 4); // يتحقق أيضاً أن المخطط النهائي مطابق تماماً
    final p = await db.select(db.products).getSingle();
    expect(p.name, 'قميص');
    expect(p.size, 'M');
    expect(p.color, 'أزرق');
    expect(p.salePrice, 15000);
    expect(p.brand, ''); // قيمة افتراضية للعمود الجديد
    expect(p.season, '');
    expect((await db.select(db.batches).getSingle()).quantity, 25.5);
    expect((await db.select(db.invoices).getSingle()).total, 30000);
    expect((await db.select(db.invoiceItems).getSingle()).lineTotal, 30000);
    expect((await db.select(db.cashEntries).getSingle()).amount, 30000);
    expect(await db.getSetting('store_name'), 'محل الأناقة');
    final item = await db.select(db.invoiceItems).getSingle();
    expect((item.listPrice, item.discountLabel), (0, '')); // فواتير قديمة بلا تخفيض مسجَّل
    expect(await db.select(db.discountCampaigns).get(), isEmpty);
    final inv = await db.select(db.invoices).getSingle();
    expect((inv.returnedAmount, inv.refundedAmount), (0, 0)); // فواتير قديمة بلا مرتجعات
    expect(await db.select(db.salesReturns).get(), isEmpty);
    expect(await db.nextInvoiceNumber(), 'INV-000002');
    expect(await db.nextReturnNumber(), 'RET-000001');
    await db.close();
  });

  test('الترحيل من الإصدار 2 إلى 4 يضيف جدول الحملات وأعمدة التخفيض ويحفظ الماركات', () async {
    final schema = await verifier.schemaAt(2);
    final raw = schema.rawDatabase;
    raw.execute("INSERT INTO products(name, sale_price, brand, season) VALUES ('معطف', 90000, 'زارا', 'winter')");
    raw.execute("INSERT INTO invoices(number, created_at, customer_name, subtotal, total, paid_amount) "
        "VALUES ('INV-000001', strftime('%s','now'), '', 90000, 90000, 90000)");
    raw.execute("INSERT INTO invoice_items(invoice_id, product_id, product_name, quantity, unit_price, line_total) "
        "VALUES (1, 1, 'معطف', 1, 90000, 90000)");
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 4);
    final p = await db.select(db.products).getSingle();
    expect((p.brand, p.season), ('زارا', 'winter'));
    expect((await db.select(db.invoiceItems).getSingle()).listPrice, 0);
    await db.into(db.discountCampaigns).insert(DiscountCampaignsCompanion.insert(name: 'شتاء', createdAt: DateTime.now()));
    expect((await db.select(db.discountCampaigns).getSingle()).kind, 'percent');
    await db.close();
  });

  test('الترحيل من الإصدار 3 إلى 4 يحفظ الفواتير والحملات ويضيف المرتجعات', () async {
    final schema = await verifier.schemaAt(3);
    final raw = schema.rawDatabase;
    raw.execute("INSERT INTO products(name, sale_price, brand) VALUES ('قميص', 100000, 'زارا')");
    raw.execute("INSERT INTO invoices(number, created_at, customer_name, subtotal, total, paid_amount) "
        "VALUES ('INV-000001', strftime('%s','now'), 'سارة', 70000, 70000, 70000)");
    raw.execute("INSERT INTO invoice_items(invoice_id, product_id, product_name, quantity, unit_price, list_price, discount_label, line_total) "
        "VALUES (1, 1, 'قميص', 1, 70000, 100000, 'زارا (30%)', 70000)");
    raw.execute("INSERT INTO discount_campaigns(name, kind, value, scope_type, scope_values, active, created_at) "
        "VALUES ('زارا', 'percent', 30, 'brand', '[\"زارا\"]', 1, strftime('%s','now'))");
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 4);
    final item = await db.select(db.invoiceItems).getSingle();
    expect((item.listPrice, item.discountLabel, item.unitPrice), (100000, 'زارا (30%)', 70000));
    final inv = await db.select(db.invoices).getSingle();
    expect((inv.total, inv.returnedAmount, inv.refundedAmount), (70000, 0, 0));
    expect((await db.select(db.discountCampaigns).getSingle()).name, 'زارا');
    // المرتجع يعمل على فاتورة قديمة مُرحَّلة
    final repo = Repository(db);
    final r = await repo.createReturn(invoiceId: inv.id, quantities: {item.id: 1});
    expect((r.total, r.cashRefund), (70000, 70000));
    await db.close();
  });
}
