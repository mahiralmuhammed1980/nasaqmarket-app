import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nasaq_market/data/database.dart';

import 'generated_migrations/schema.dart';

void main() {
  late SchemaVerifier verifier;
  setUpAll(() => verifier = SchemaVerifier(GeneratedHelper()));

  test('الترحيل من الإصدار 1 إلى 3 يحفظ بيانات المحل كاملة ويضيف الماركة والموسم والتخفيضات', () async {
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
    await verifier.migrateAndValidate(db, 3); // يتحقق أيضاً أن المخطط النهائي مطابق تماماً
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
    expect(await db.nextInvoiceNumber(), 'INV-000002');
    await db.close();
  });

  test('الترحيل من الإصدار 2 إلى 3 يضيف جدول الحملات وأعمدة التخفيض ويحفظ الماركات', () async {
    final schema = await verifier.schemaAt(2);
    final raw = schema.rawDatabase;
    raw.execute("INSERT INTO products(name, sale_price, brand, season) VALUES ('معطف', 90000, 'زارا', 'winter')");
    raw.execute("INSERT INTO invoices(number, created_at, customer_name, subtotal, total, paid_amount) "
        "VALUES ('INV-000001', strftime('%s','now'), '', 90000, 90000, 90000)");
    raw.execute("INSERT INTO invoice_items(invoice_id, product_id, product_name, quantity, unit_price, line_total) "
        "VALUES (1, 1, 'معطف', 1, 90000, 90000)");
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 3);
    final p = await db.select(db.products).getSingle();
    expect((p.brand, p.season), ('زارا', 'winter'));
    expect((await db.select(db.invoiceItems).getSingle()).listPrice, 0);
    await db.into(db.discountCampaigns).insert(DiscountCampaignsCompanion.insert(name: 'شتاء', createdAt: DateTime.now()));
    expect((await db.select(db.discountCampaigns).getSingle()).kind, 'percent');
    await db.close();
  });
}
