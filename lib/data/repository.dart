import 'package:drift/drift.dart';

import '../core/format.dart';
import 'database.dart';

class InsufficientStock implements Exception {
  final String productName;
  final double requested, available;
  InsufficientStock(this.productName, this.requested, this.available);
  @override
  String toString() =>
      'الكمية غير كافية للصنف "$productName": المطلوب ${qtyFmt(requested)} والمتاح ${qtyFmt(available)}';
}

/// يُرمى عند محاولة تعديل البيانات بعد انتهاء الفترة المجانية (وضع القراءة فقط).
class ReadOnlyMode implements Exception {
  @override
  String toString() => 'انتهت الفترة المجانية: التطبيق للقراءة والتصدير فقط حتى تفعيل كود اشتراك';
}

/// يُظهر المقاس واللون مع اسم الصنف (لأصناف الألبسة والأحذية).
extension ProductLabel on Product {
  String get displayName =>
      [name, if (size.isNotEmpty) size, if (color.isNotEmpty) color].join(' - ');
}

/// أرقام الفاتورة الصافية بعد المرتجعات.
extension InvoiceNet on Invoice {
  /// قيمة ما بقي مع الزبون بعد المرتجعات.
  int get netTotal => total - returnedAmount;

  /// المبلغ المتبقي على الزبون = الصافي − ما قبضناه فعلاً (بعد ما رددناه له).
  int get remaining {
    final r = netTotal - (paidAmount - refundedAmount);
    return r < 0 ? 0 : r;
  }
}

/// خطة إرجاع سطر واحد: الكمية والقيمة (بعد حصته من خصم الفاتورة).
class ReturnLinePlan {
  final InvoiceItem item;
  final double qty;
  final int value;
  const ReturnLinePlan(this.item, this.qty, this.value);
}

/// نتيجة حساب الإرجاع قبل التنفيذ (تستعمله الواجهة للمعاينة والمستودع للتنفيذ).
class ReturnPlan {
  final List<ReturnLinePlan> lines;

  /// قيمة المرتجع، وما كان متبقياً على الزبون قبله، وما يستحق الزبون ردّه فعلاً (بعد خصم الدين).
  final int value, remainingBefore, owed;
  const ReturnPlan(this.lines, this.value, this.remainingBefore, this.owed);
  bool get isEmpty => lines.isEmpty;
}

/// يحسب الإرجاع: القيمة = ما دفعه الزبون فعلاً عن الصنف (سعره بعد تخفيض الصنف × حصته من خصم الفاتورة).
/// الإرجاع الكامل يعيد إجمالي الفاتورة بالضبط. المرتجع يُخصم أولاً من دين الزبون، والباقي يُرَدّ له.
/// [returnedPrev]: ما أُرجع سابقاً لكل بند. يرمي [StateError] إن زادت الكمية عن المتاح للإرجاع.
ReturnPlan planReturn(Invoice inv, List<InvoiceItem> items, Map<int, double> returnedPrev, Map<int, double> qtys) {
  final factor = inv.subtotal > 0 ? inv.total / inv.subtotal : 1.0;
  final lines = <ReturnLinePlan>[];
  for (final it in items) {
    final q = q3(qtys[it.id] ?? 0);
    if (q <= 0) continue;
    final avail = q3(it.quantity - (returnedPrev[it.id] ?? 0));
    if (q > avail) {
      throw StateError('الكمية المرتجعة من "${it.productName}" أكبر من المتاح للإرجاع (${qtyFmt(avail)})');
    }
    lines.add(ReturnLinePlan(it, q, (it.lineTotal * (q / it.quantity) * factor).round()));
  }
  var value = lines.fold<int>(0, (a, l) => a + l.value);
  // إرجاع كل ما تبقّى من الفاتورة: نضبط الجزء الأخير ليساوي الإجمالي بلا فروق تقريب.
  final finishesAll = lines.isNotEmpty &&
      items.every((it) {
        final q = lines.where((l) => l.item.id == it.id).fold<double>(0, (a, l) => a + l.qty);
        return q3((returnedPrev[it.id] ?? 0) + q) >= it.quantity;
      });
  if (finishesAll) {
    final target = inv.total - inv.returnedAmount;
    final diff = target - value;
    final last = lines.last;
    lines[lines.length - 1] = ReturnLinePlan(last.item, last.qty, last.value + diff);
    value = target;
  }
  final remainingBefore = inv.remaining;
  final owed = value > remainingBefore ? value - remainingBefore : 0;
  return ReturnPlan(lines, value, remainingBefore, owed);
}

class InvoiceLine {
  final int productId;
  final double quantity;

  /// سعر الوحدة بعد التخفيض (هو المحسوب في الفاتورة).
  final int unitPrice;

  /// السعر الأصلي قبل التخفيض (0 = غير معروف)، واسم التخفيض المطبَّق إن وُجد.
  final int listPrice;
  final String discountLabel;
  const InvoiceLine(this.productId, this.quantity, this.unitPrice, {this.listPrice = 0, this.discountLabel = ''});
}

class CashSummary {
  final int totalIn, totalOut; // للفترة المطلوبة (قيم موجبة)
  final Map<String, int> balanceByMethod; // رصيد تراكمي لكل وسيلة
  const CashSummary(this.totalIn, this.totalOut, this.balanceByMethod);
  int get net => totalIn - totalOut;
  int get totalBalance => balanceByMethod.values.fold(0, (a, b) => a + b);
  int get cashBalance => balanceByMethod['cash'] ?? 0;
}

class StatementRow {
  final DateTime date;
  final String description;
  final int debit; // مشتريات (تزيد المستحق للمورد)
  final int credit; // دفعات (تُنقص المستحق)
  final int balance;
  final String kind; // opening | order | payment
  const StatementRow(this.date, this.description, this.debit, this.credit, this.balance, this.kind);
}

class SupplierStatement {
  final Supplier supplier;
  final int openingBalance;
  final List<StatementRow> rows;
  const SupplierStatement(this.supplier, this.openingBalance, this.rows);
  int get balance => rows.isEmpty ? openingBalance : rows.last.balance;
  int get totalPurchases => rows.where((r) => r.kind == 'order').fold(0, (a, r) => a + r.debit);
  int get totalPaid => rows.where((r) => r.kind == 'payment').fold(0, (a, r) => a + r.credit);
}

const kExpenseCategories = ['إيجار', 'رواتب', 'كهرباء وماء', 'مواصلات', 'صيانة', 'مستلزمات', 'أخرى'];

String normalizeMethod(String m) => (m == 'card' || m == 'transfer') ? m : 'cash';

class ProductStock {
  final Product product;
  final double stock;
  final DateTime? nearestExpiry;
  const ProductStock(this.product, this.stock, this.nearestExpiry);
  bool get low => stock <= product.minStock;
}

class BatchInfo {
  final StockBatch batch;
  final Product product;
  const BatchInfo(this.batch, this.product);
  int get daysToExpiry => batch.expiry == null
      ? 99999
      : batch.expiry!.difference(DateTime.now()).inDays;
}

/// طبقة العمليات على قاعدة البيانات: المخزون، المبيعات، المشتريات.
class Repository {
  final AppDatabase db;

  /// يعيد true في وضع القراءة فقط؛ تُرفض عندها عمليات الإضافة والتعديل الرئيسية.
  final bool Function() isLocked;
  Repository(this.db, {this.isLocked = _never});
  static bool _never() => false;

  void _w() {
    if (isLocked()) throw ReadOnlyMode();
  }

  // ───────── الموردون ─────────
  Stream<List<Supplier>> watchSuppliers() =>
      (db.select(db.suppliers)..orderBy([(t) => OrderingTerm.asc(t.name)])).watch();
  Future<int> saveSupplier(SuppliersCompanion s) {
    _w();
    return db.into(db.suppliers).insertOnConflictUpdate(s);
  }
  Future<void> deleteSupplier(int id) async {
    final used = await (db.select(db.purchaseOrders)..where((t) => t.supplierId.equals(id))).get();
    if (used.isNotEmpty) {
      throw StateError('لا يمكن حذف مورد لديه أوامر شراء');
    }
    await (db.update(db.products)..where((t) => t.defaultSupplierId.equals(id)))
        .write(const ProductsCompanion(defaultSupplierId: Value(null)));
    await (db.update(db.batches)..where((t) => t.supplierId.equals(id)))
        .write(const BatchesCompanion(supplierId: Value(null)));
    await (db.delete(db.suppliers)..where((t) => t.id.equals(id))).go();
  }

  // ───────── الأصناف ─────────
  Future<int> saveProduct(ProductsCompanion p) {
    _w();
    return db.into(db.products).insertOnConflictUpdate(p);
  }

  Future<Product?> productById(int id) =>
      (db.select(db.products)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<Product?> productByBarcode(String code) async {
    for (final v in _variants(code)) {
      final r = await (db.select(db.products)
            ..where((t) => t.barcode.equals(v) & t.archived.equals(false)))
          .get();
      if (r.isNotEmpty) return r.first;
    }
    return null;
  }

  List<String> _variants(String code) {
    final c = code.trim();
    final out = <String>{c};
    if (c.length == 14 && c.startsWith('0')) out.add(c.substring(1));
    if (c.length == 13) out.add('0$c');
    return out.toList();
  }

  /// يؤرشف الصنف إن كانت له حركات، وإلا يحذفه.
  Future<void> deleteProduct(int id) async {
    final hasItems = await (db.select(db.invoiceItems)..where((t) => t.productId.equals(id))).get();
    final hasPo = await (db.select(db.purchaseOrderItems)..where((t) => t.productId.equals(id))).get();
    await db.transaction(() async {
      if (hasItems.isNotEmpty || hasPo.isNotEmpty) {
        await (db.update(db.products)..where((t) => t.id.equals(id)))
            .write(const ProductsCompanion(archived: Value(true)));
        await (db.update(db.batches)..where((t) => t.productId.equals(id)))
            .write(const BatchesCompanion(quantity: Value(0)));
      } else {
        await (db.delete(db.batches)..where((t) => t.productId.equals(id))).go();
        await (db.delete(db.products)..where((t) => t.id.equals(id))).go();
      }
    });
  }

  /// التصنيفات المستخدمة فعلاً (للتصفية والاقتراح).
  Future<List<String>> categories() async {
    final rows = await (db.select(db.products)..where((t) => t.archived.equals(false))).get();
    return (rows.map((p) => p.category.trim()).where((c) => c.isNotEmpty).toSet().toList()..sort());
  }

  /// الماركات المستخدمة فعلاً (للتصفية والاقتراح والتخفيضات).
  Future<List<String>> brands() async {
    final rows = await (db.select(db.products)..where((t) => t.archived.equals(false))).get();
    return (rows.map((p) => p.brand.trim()).where((c) => c.isNotEmpty).toSet().toList()..sort());
  }

  /// الأصناف مع مجموع الكمية وأقرب انتهاء، مع بحث اختياري (اسم/مقاس/لون/تصنيف/ماركة/باركود).
  Stream<List<ProductStock>> watchProducts({String query = '', String? category, String? brand, String? season}) {
    final q = db.select(db.products)
      ..where((t) => t.archived.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.name), (t) => OrderingTerm.asc(t.size), (t) => OrderingTerm.asc(t.color)]);
    if (category != null) q.where((t) => t.category.equals(category));
    if (brand != null) q.where((t) => t.brand.equals(brand));
    if (season != null) q.where((t) => t.season.equals(season));
    final qs = query.trim();
    if (qs.isNotEmpty) {
      q.where((t) =>
          t.name.like('%$qs%') |
          t.size.like('%$qs%') |
          t.color.like('%$qs%') |
          t.category.like('%$qs%') |
          t.brand.like('%$qs%') |
          t.barcode.like('%$qs%'));
    }
    return q.watch().asyncMap((products) async {
      final batches = await db.select(db.batches).get();
      final qty = <int, double>{};
      final exp = <int, DateTime>{};
      for (final b in batches) {
        if (b.quantity <= 0) continue;
        qty[b.productId] = q3((qty[b.productId] ?? 0) + b.quantity);
        if (b.expiry != null) {
          final cur = exp[b.productId];
          if (cur == null || b.expiry!.isBefore(cur)) exp[b.productId] = b.expiry!;
        }
      }
      return [for (final p in products) ProductStock(p, qty[p.id] ?? 0, exp[p.id])];
    });
  }

  Future<double> stockOf(int productId) async {
    final r = await (db.select(db.batches)..where((t) => t.productId.equals(productId))).get();
    return q3(r.fold<double>(0, (a, b) => a + b.quantity));
  }

  /// ينشئ أصنافاً متعددة لنفس الموديل بتوليفات المقاسات × الألوان، وكمية ابتدائية اختيارية لكل منها.
  /// يعيد معرّفات الأصناف المنشأة.
  Future<List<int>> createVariants({
    required ProductsCompanion base,
    required List<String> sizes,
    required List<String> colors,
    double initialQty = 0,
  }) {
    _w();
    return db.transaction(() async {
        final ids = <int>[];
        final ss = sizes.isEmpty ? [''] : sizes;
        final cs = colors.isEmpty ? [''] : colors;
        for (final s in ss) {
          for (final c in cs) {
            final id = await db.into(db.products).insert(base.copyWith(size: Value(s), color: Value(c)));
            ids.add(id);
            if (initialQty > 0) {
              await db.into(db.batches).insert(BatchesCompanion.insert(
                    productId: id,
                    quantity: Value(q3(initialQty)),
                    cost: base.costPrice,
                    notes: const Value('رصيد افتتاحي'),
                  ));
            }
          }
        }
        return ids;
      });
  }

  // ───────── الدفعات ─────────
  Stream<List<StockBatch>> watchBatches(int productId) => (db.select(db.batches)
        ..where((t) => t.productId.equals(productId))
        ..orderBy([(t) => OrderingTerm.asc(t.expiry)]))
      .watch();
  Future<int> saveBatch(BatchesCompanion b) {
    _w();
    return db.into(db.batches).insertOnConflictUpdate(b);
  }
  Future<void> deleteBatch(int id) async {
    final used = await (db.select(db.invoiceItemBatches)..where((t) => t.batchId.equals(id))).get();
    if (used.isNotEmpty) {
      // دفعة سبق البيع منها: نصفّر الكمية بدل الحذف لحفظ سجل الفواتير.
      await (db.update(db.batches)..where((t) => t.id.equals(id)))
          .write(const BatchesCompanion(quantity: Value(0)));
    } else {
      await (db.delete(db.batches)..where((t) => t.id.equals(id))).go();
    }
  }

  // ───────── لوحة التحكم ─────────
  Future<List<BatchInfo>> expiringBatches({int withinDays = 90}) async {
    final limit = DateTime.now().add(Duration(days: withinDays));
    final rows = await (db.select(db.batches).join([
      innerJoin(db.products, db.products.id.equalsExp(db.batches.productId)),
    ])
          ..where(db.batches.quantity.isBiggerThanValue(0) &
              db.batches.expiry.isNotNull() &
              db.batches.expiry.isSmallerOrEqualValue(limit) &
              db.products.archived.equals(false) &
              db.products.trackExpiry.equals(true))
          ..orderBy([OrderingTerm.asc(db.batches.expiry)]))
        .get();
    return [for (final r in rows) BatchInfo(r.readTable(db.batches), r.readTable(db.products))];
  }

  Future<List<ProductStock>> lowStock() async {
    final all = await watchProducts().first;
    return all.where((p) => p.low && p.product.minStock > 0).toList();
  }

  Future<int> inventoryValueAtCost() async {
    final bs = await db.select(db.batches).get();
    return bs.fold<int>(0, (a, b) => a + (b.quantity * b.cost).round());
  }

  // ───────── المبيعات ─────────

  /// إنشاء فاتورة: داخل معاملة واحدة، يخصم من الدفعات الأقرب انتهاءً (FEFO)
  /// متجاهلاً المنتهية. أي فشل يُلغي كل شيء. اسم الزبون اختياري.
  Future<Invoice> createInvoice({
    String customerName = '',
    String customerPhone = '',
    required List<InvoiceLine> lines,
    int discount = 0,
    String paymentMethod = 'cash',
    int? paidAmount,
    String notes = '',
    int creditApplied = 0,
    DateTime? now,
  }) {
    _w();
    if (lines.isEmpty) throw ArgumentError('الفاتورة بلا أصناف');
    final when = now ?? DateTime.now();
    return db.transaction(() async {
      var subtotal = 0;
      final number = await db.nextInvoiceNumber();
      final invId = await db.into(db.invoices).insert(InvoicesCompanion.insert(
            number: number,
            createdAt: when,
            customerName: Value(customerName.trim()),
            customerPhone: Value(customerPhone.trim()),
            subtotal: 0,
            total: 0,
            paymentMethod: Value(paymentMethod),
            notes: Value(notes),
          ));
      for (final l in lines) {
        final qty = q3(l.quantity);
        if (qty <= 0) throw ArgumentError('كمية غير صالحة');
        final product = await productById(l.productId);
        if (product == null) throw StateError('صنف غير موجود');
        final batches = await (db.select(db.batches)
              ..where((t) => t.productId.equals(l.productId) & t.quantity.isBiggerThanValue(0))
              ..orderBy([
                // الأقرب انتهاءً أولاً، والبلا تاريخ في الآخر
                (t) => OrderingTerm(expression: t.expiry.isNull()),
                (t) => OrderingTerm.asc(t.expiry),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
        final today = DateTime(when.year, when.month, when.day);
        final usable = batches.where((b) => b.expiry == null || !b.expiry!.isBefore(today)).toList();
        final available = q3(usable.fold<double>(0, (a, b) => a + b.quantity));
        if (available < qty) {
          throw InsufficientStock(product.displayName, qty, available);
        }
        final lineTotal = (qty * l.unitPrice).round();
        final itemId = await db.into(db.invoiceItems).insert(InvoiceItemsCompanion.insert(
              invoiceId: invId,
              productId: Value(l.productId),
              productName: product.displayName,
              quantity: qty,
              unitPrice: l.unitPrice,
              unitCost: Value(product.costPrice),
              listPrice: Value(l.listPrice),
              discountLabel: Value(l.discountLabel),
              lineTotal: lineTotal,
            ));
        var remaining = qty;
        for (final b in usable) {
          if (remaining <= 0) break;
          final take = remaining < b.quantity ? remaining : b.quantity;
          await (db.update(db.batches)..where((t) => t.id.equals(b.id)))
              .write(BatchesCompanion(quantity: Value(q3(b.quantity - take))));
          await db.into(db.invoiceItemBatches).insert(InvoiceItemBatchesCompanion.insert(
              invoiceItemId: itemId, batchId: b.id, quantity: take));
          remaining = q3(remaining - take);
        }
        subtotal += lineTotal;
      }
      if (discount < 0 || discount > subtotal) {
        throw ArgumentError('خصم غير صالح');
      }
      final total = subtotal - discount;
      // رصيد المرتجع (الاستبدال) يُحسب مدفوعاً دون أن يدخل الصندوق نقداً.
      final credit = creditApplied < total ? creditApplied : total;
      var paid = paidAmount ?? total;
      if (paid < credit) paid = credit;
      final status = paid >= total ? 'paid' : (paid <= 0 ? 'unpaid' : 'partial');
      await (db.update(db.invoices)..where((t) => t.id.equals(invId))).write(
          InvoicesCompanion(
              subtotal: Value(subtotal),
              discount: Value(discount),
              total: Value(total),
              paidAmount: Value(paid > total ? total : paid),
              paymentStatus: Value(status)));
      final received = (paid > total ? total : paid) - credit;
      if (received > 0) {
        await _cash(
            kind: 'sale',
            amount: received,
            method: normalizeMethod(paymentMethod),
            category: 'مبيعات',
            note: 'فاتورة $number',
            at: when,
            refType: 'invoice',
            refId: invId);
      }
      return (db.select(db.invoices)..where((t) => t.id.equals(invId))).getSingle();
    });
  }

  /// حذف فاتورة مع إرجاع الكميات إلى الدفعات التي خُصمت منها.
  Future<void> voidInvoice(int invoiceId) => db.transaction(() async {
        final hasReturns = await (db.select(db.salesReturns)..where((t) => t.invoiceId.equals(invoiceId))).get();
        if (hasReturns.isNotEmpty) {
          throw StateError('لا يمكن حذف فاتورة لها مرتجعات أو استبدال');
        }
        final inv = await (db.select(db.invoices)..where((t) => t.id.equals(invoiceId))).getSingleOrNull();
        // عكس الحركات المالية المرتبطة (تبقى الحركة الأصلية في السجل).
        final entries = await (db.select(db.cashEntries)
              ..where((t) => t.refType.equals('invoice') & t.refId.equals(invoiceId)))
            .get();
        final net = <String, int>{};
        for (final e in entries) {
          net[e.method] = (net[e.method] ?? 0) + e.amount;
        }
        for (final m in net.entries) {
          if (m.value != 0) {
            await _cash(
                kind: 'void',
                amount: -m.value,
                method: m.key,
                category: 'إلغاء فاتورة',
                note: 'حذف فاتورة ${inv?.number ?? invoiceId}',
                refType: 'invoice',
                refId: invoiceId);
          }
        }
        final items = await (db.select(db.invoiceItems)..where((t) => t.invoiceId.equals(invoiceId))).get();
        for (final it in items) {
          final allocs = await (db.select(db.invoiceItemBatches)..where((t) => t.invoiceItemId.equals(it.id))).get();
          for (final a in allocs) {
            final b = await (db.select(db.batches)..where((t) => t.id.equals(a.batchId))).getSingleOrNull();
            if (b != null) {
              await (db.update(db.batches)..where((t) => t.id.equals(b.id)))
                  .write(BatchesCompanion(quantity: Value(q3(b.quantity + a.quantity))));
            }
          }
          await (db.delete(db.invoiceItemBatches)..where((t) => t.invoiceItemId.equals(it.id))).go();
        }
        await (db.delete(db.invoiceItems)..where((t) => t.invoiceId.equals(invoiceId))).go();
        await (db.delete(db.invoices)..where((t) => t.id.equals(invoiceId))).go();
      });

  /// تسجيل سداد المتبقي من فاتورة؛ يدخل الصندوق بوسيلة الدفع المختارة.
  Future<void> settleInvoice(int invoiceId, {String method = 'cash'}) => db.transaction(() async {
        final inv = await (db.select(db.invoices)..where((t) => t.id.equals(invoiceId))).getSingle();
        final remaining = inv.remaining;
        await (db.update(db.invoices)..where((t) => t.id.equals(invoiceId))).write(
            InvoicesCompanion(paidAmount: Value(inv.paidAmount + remaining), paymentStatus: const Value('paid')));
        if (remaining > 0) {
          await _cash(
              kind: 'sale_settlement',
              amount: remaining,
              method: normalizeMethod(method),
              category: 'سداد فاتورة',
              note: 'سداد فاتورة ${inv.number}',
              refType: 'invoice',
              refId: invoiceId);
        }
      });

  Stream<List<Invoice>> watchInvoices({String query = ''}) {
    final q = db.select(db.invoices)..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.id)]);
    final qs = query.trim();
    if (qs.isNotEmpty) {
      q.where((t) => t.customerName.like('%$qs%') | t.number.like('%$qs%') | t.customerPhone.like('%$qs%'));
    }
    return q.watch();
  }

  Future<List<InvoiceItem>> invoiceItems(int invoiceId) =>
      (db.select(db.invoiceItems)..where((t) => t.invoiceId.equals(invoiceId))).get();

  /// صافي المبيعات منذ [from]: الفواتير − قيمة المرتجعات في الفترة.
  Future<int> salesTotalSince(DateTime from) async {
    final r = await (db.select(db.invoices)..where((t) => t.createdAt.isBiggerOrEqualValue(from))).get();
    final rets = await (db.select(db.salesReturns)..where((t) => t.createdAt.isBiggerOrEqualValue(from))).get();
    return r.fold<int>(0, (a, b) => a + b.total) - rets.fold<int>(0, (a, b) => a + b.total);
  }

  /// ربح الفترة = إجمالي الفواتير (بعد الخصم) − تكلفة الأصناف المباعة وقت البيع.
  Future<int> profitSince(DateTime from) async {
    final invs = await (db.select(db.invoices)..where((t) => t.createdAt.isBiggerOrEqualValue(from))).get();
    final rets = await (db.select(db.salesReturns)..where((t) => t.createdAt.isBiggerOrEqualValue(from))).get();
    if (invs.isEmpty && rets.isEmpty) return 0;
    final ids = invs.map((i) => i.id).toSet();
    final items = await db.select(db.invoiceItems).get();
    var cost = 0;
    for (final it in items) {
      if (ids.contains(it.invoiceId)) cost += (it.quantity * it.unitCost).round();
    }
    // المرتجعات تنقص المبيعات وتُرجع تكلفة ما عاد للمخزون.
    final retIds = rets.map((r) => r.id).toSet();
    var costBack = 0;
    for (final ri in await db.select(db.salesReturnItems).get()) {
      if (retIds.contains(ri.returnId)) costBack += (ri.quantity * ri.unitCost).round();
    }
    return invs.fold<int>(0, (a, b) => a + b.total) - rets.fold<int>(0, (a, b) => a + b.total) - (cost - costBack);
  }

  /// ديون الزبائن: مجموع المتبقي على الفواتير غير المسددة.
  Future<int> customerReceivables() async {
    final r = await (db.select(db.invoices)..where((t) => t.paymentStatus.equals('paid').not())).get();
    return r.fold<int>(0, (a, b) => a + b.remaining);
  }

  /// يضيف إلى موديل موجود مقاسات/ألواناً جديدة (التوليفات الموجودة تُتخطى)، بنسخ بيانات [base]
  /// (السعر والتكلفة والتصنيف والماركة والموسم والوحدة والحد الأدنى). يعيد معرّفات ما أُنشئ.
  Future<List<int>> extendModel({
    required Product base,
    required List<String> sizes,
    required List<String> colors,
    double initialQty = 0,
  }) async {
    _w();
    final all = await (db.select(db.products)..where((t) => t.archived.equals(false))).get();
    String cell(String s, String c) => '${normKey(s)}|${normKey(c)}';
    final existing = {
      for (final p in all)
        if (normKey(p.name) == normKey(base.name) && normKey(p.brand) == normKey(base.brand)) cell(p.size, p.color)
    };
    final ss = sizes.isEmpty ? [base.size] : sizes;
    final cs = colors.isEmpty ? [base.color] : colors;
    return db.transaction(() async {
      final ids = <int>[];
      for (final s in ss) {
        for (final c in cs) {
          if (existing.contains(cell(s, c))) continue;
          existing.add(cell(s, c));
          final id = await db.into(db.products).insert(ProductsCompanion.insert(
                name: base.name,
                category: Value(base.category),
                unit: Value(base.unit),
                salePrice: Value(base.salePrice),
                costPrice: Value(base.costPrice),
                minStock: Value(base.minStock),
                defaultSupplierId: Value(base.defaultSupplierId),
                brand: Value(base.brand),
                season: Value(base.season),
                size: Value(s),
                color: Value(c),
              ));
          ids.add(id);
          if (initialQty > 0) {
            await db.into(db.batches).insert(BatchesCompanion.insert(
                  productId: id,
                  quantity: Value(q3(initialQty)),
                  cost: Value(base.costPrice),
                  notes: const Value('رصيد افتتاحي'),
                ));
          }
        }
      }
      return ids;
    });
  }

  // ───────── المرتجعات والاستبدال ─────────

  Stream<List<SalesReturn>> watchReturns() => (db.select(db.salesReturns)
        ..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.id)]))
      .watch();

  Future<List<SalesReturnItem>> returnItems(int returnId) =>
      (db.select(db.salesReturnItems)..where((t) => t.returnId.equals(returnId))).get();

  /// ما أُرجع سابقاً من كل بند في الفاتورة.
  Future<Map<int, double>> returnedQuantities(int invoiceId) async {
    final rets = await (db.select(db.salesReturns)..where((t) => t.invoiceId.equals(invoiceId))).get();
    final out = <int, double>{};
    for (final r in rets) {
      for (final i in await returnItems(r.id)) {
        out[i.invoiceItemId] = q3((out[i.invoiceItemId] ?? 0) + i.quantity);
      }
    }
    return out;
  }

  /// معاينة الإرجاع (بلا تنفيذ) لعرض القيمة والمستحق للزبون في الواجهة.
  Future<ReturnPlan> previewReturn(int invoiceId, Map<int, double> quantities) async {
    final inv = await (db.select(db.invoices)..where((t) => t.id.equals(invoiceId))).getSingle();
    return planReturn(inv, await invoiceItems(invoiceId), await returnedQuantities(invoiceId), quantities);
  }

  /// إرجاع أصناف من فاتورة، ويمكن أن يقترن ببيع أصناف جديدة (استبدال) في عملية واحدة.
  /// - يعود الصنف إلى المخزون كدفعة جديدة بتكلفته الأصلية.
  /// - المرتجع يُخصم أولاً من دين الزبون، والباقي رصيد: في الاستبدال يُطبَّق على الفاتورة الجديدة،
  ///   وما زاد يخرج نقداً من الصندوق؛ وبلا استبدال يخرج كله نقداً.
  /// - إن كانت الفاتورة الجديدة أكبر دفع الزبون الفرق بوسيلة [exchangePaid]/[exchangeMethod].
  Future<SalesReturn> createReturn({
    required int invoiceId,
    required Map<int, double> quantities,
    String note = '',
    List<InvoiceLine> exchangeLines = const [],
    int exchangeDiscount = 0,
    String exchangeMethod = 'cash',
    int? exchangePaid,
    DateTime? now,
  }) {
    _w();
    final when = now ?? DateTime.now();
    return db.transaction(() async {
      final inv = await (db.select(db.invoices)..where((t) => t.id.equals(invoiceId))).getSingleOrNull();
      if (inv == null) throw StateError('الفاتورة غير موجودة');
      final plan = planReturn(inv, await invoiceItems(invoiceId), await returnedQuantities(invoiceId), quantities);
      if (plan.isEmpty) throw ArgumentError('لم تُحدَّد أصناف للإرجاع');
      final number = await db.nextReturnNumber();
      final retId = await db.into(db.salesReturns).insert(SalesReturnsCompanion.insert(
            number: number,
            createdAt: when,
            invoiceId: invoiceId,
            note: Value(note.trim()),
          ));
      for (final l in plan.lines) {
        final it = l.item;
        await db.into(db.salesReturnItems).insert(SalesReturnItemsCompanion.insert(
              returnId: retId,
              invoiceItemId: it.id,
              productId: Value(it.productId),
              productName: it.productName,
              quantity: l.qty,
              unitPrice: it.unitPrice,
              unitCost: Value(it.unitCost),
              value: l.value,
            ));
        if (it.productId != null) {
          // يعود المخزون كدفعة جديدة بتكلفتها الأصلية (وبنفس رقم الدفعة والصلاحية إن وُجدا).
          final alloc = await (db.select(db.invoiceItemBatches)..where((t) => t.invoiceItemId.equals(it.id))).get();
          StockBatch? src;
          if (alloc.isNotEmpty) {
            src = await (db.select(db.batches)..where((t) => t.id.equals(alloc.first.batchId))).getSingleOrNull();
          }
          await db.into(db.batches).insert(BatchesCompanion.insert(
                productId: it.productId!,
                batchNo: Value(src?.batchNo ?? ''),
                quantity: Value(l.qty),
                expiry: Value(src?.expiry),
                cost: Value(it.unitCost),
                notes: Value('مرتجع $number (فاتورة ${inv.number})'),
              ));
        }
      }
      // الرصيد المستحق للزبون يُطبَّق على فاتورة الاستبدال، وما زاد يُرَدّ نقداً.
      var cashRefund = plan.owed;
      int? exchangeId;
      if (exchangeLines.isNotEmpty) {
        final ex = await createInvoice(
          customerName: inv.customerName,
          customerPhone: inv.customerPhone,
          lines: exchangeLines,
          discount: exchangeDiscount,
          paymentMethod: exchangeMethod,
          paidAmount: exchangePaid,
          notes: 'استبدال $number (فاتورة ${inv.number})',
          creditApplied: plan.owed,
          now: when,
        );
        exchangeId = ex.id;
        final used = plan.owed < ex.total ? plan.owed : ex.total;
        cashRefund = plan.owed - used;
      }
      if (cashRefund > 0) {
        await _cash(
            kind: 'sale_return',
            amount: -cashRefund,
            method: 'cash',
            category: 'مرتجعات',
            note: 'مرتجع $number • فاتورة ${inv.number}',
            at: when,
            refType: 'return',
            refId: retId);
      }
      // تحديث الفاتورة الأصلية: القيمة المُرجَعة، وما رُدّ للزبون (نقداً أو رصيداً)، والحالة.
      final returned = inv.returnedAmount + plan.value;
      final refunded = inv.refundedAmount + plan.owed;
      final updated = inv.copyWith(returnedAmount: returned, refundedAmount: refunded);
      final rem = updated.remaining;
      final netReceived = inv.paidAmount - refunded;
      final status = rem == 0 ? 'paid' : (netReceived <= 0 ? 'unpaid' : 'partial');
      await (db.update(db.invoices)..where((t) => t.id.equals(invoiceId))).write(InvoicesCompanion(
          returnedAmount: Value(returned), refundedAmount: Value(refunded), paymentStatus: Value(status)));
      await (db.update(db.salesReturns)..where((t) => t.id.equals(retId))).write(SalesReturnsCompanion(
          total: Value(plan.value), cashRefund: Value(cashRefund), exchangeInvoiceId: Value(exchangeId)));
      return (db.select(db.salesReturns)..where((t) => t.id.equals(retId))).getSingle();
    });
  }

  // ───────── حملات التخفيض ─────────

  Stream<List<DiscountCampaign>> watchCampaigns() => (db.select(db.discountCampaigns)
        ..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.id)]))
      .watch();

  /// الحملات المفعّلة (الفلترة بالتاريخ تتم في محرك الخصم).
  Future<List<DiscountCampaign>> activeCampaigns() =>
      (db.select(db.discountCampaigns)..where((t) => t.active.equals(true))).get();

  Future<int> saveCampaign(DiscountCampaignsCompanion c) {
    _w();
    return db.into(db.discountCampaigns).insertOnConflictUpdate(c);
  }

  Future<void> setCampaignActive(int id, bool on) {
    _w();
    return (db.update(db.discountCampaigns)..where((t) => t.id.equals(id)))
        .write(DiscountCampaignsCompanion(active: Value(on)));
  }

  Future<void> deleteCampaign(int id) {
    _w();
    return (db.delete(db.discountCampaigns)..where((t) => t.id.equals(id))).go();
  }

  /// أسماء الموديلات (تجمع توليفات المقاس واللون تحت اسم واحد) لاختيار أصناف الحملة.
  Future<List<String>> modelNames() async {
    final rows = await (db.select(db.products)..where((t) => t.archived.equals(false))).get();
    return rows.map((p) => p.name.trim()).where((n) => n.isNotEmpty).toSet().toList()..sort();
  }

  Future<List<Product>> allActiveProducts() =>
      (db.select(db.products)..where((t) => t.archived.equals(false))).get();

  // ───────── المشتريات ─────────
  Stream<List<PurchaseOrder>> watchOrders() => (db.select(db.purchaseOrders)
        ..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.id)]))
      .watch();

  Future<List<PurchaseOrderItem>> orderItems(int orderId) =>
      (db.select(db.purchaseOrderItems)..where((t) => t.orderId.equals(orderId))).get();

  Future<int> createOrder({
    required int supplierId,
    required List<PurchaseOrderItemsCompanion Function(int orderId)> items,
    String notes = '',
    String status = 'draft',
  }) {
    _w();
    return db.transaction(() async {
        final id = await db.into(db.purchaseOrders).insert(PurchaseOrdersCompanion.insert(
            supplierId: supplierId,
            createdAt: DateTime.now(),
            status: Value(status),
            notes: Value(notes)));
        for (final f in items) {
          await db.into(db.purchaseOrderItems).insert(f(id));
        }
        return id;
      });
  }

  Future<void> setOrderStatus(int orderId, String status) async {
    final o = await (db.select(db.purchaseOrders)..where((t) => t.id.equals(orderId))).getSingle();
    if (o.status == 'received') throw StateError('الأمر مستلم سابقاً');
    await (db.update(db.purchaseOrders)..where((t) => t.id.equals(orderId)))
        .write(PurchaseOrdersCompanion(status: Value(status)));
  }

  Future<void> deleteOrder(int orderId) async {
    final o = await (db.select(db.purchaseOrders)..where((t) => t.id.equals(orderId))).getSingle();
    if (o.status == 'received') throw StateError('لا يمكن حذف أمر مستلم');
    await db.transaction(() async {
      await (db.delete(db.purchaseOrderItems)..where((t) => t.orderId.equals(orderId))).go();
      await (db.delete(db.purchaseOrders)..where((t) => t.id.equals(orderId))).go();
    });
  }

  /// استلام الأمر: كل بند يتحول إلى دفعة في المخزون، مرة واحدة فقط.
  Future<void> receiveOrder(int orderId, {int paid = 0, String method = 'cash'}) {
    _w();
    return db.transaction(() async {
        final o = await (db.select(db.purchaseOrders)..where((t) => t.id.equals(orderId))).getSingle();
        if (o.status == 'received') throw StateError('الأمر مستلم سابقاً');
        if (o.status == 'cancelled') throw StateError('الأمر ملغى');
        final items = await orderItems(orderId);
        final total = orderTotal(items);
        if (paid < 0 || paid > total) throw StateError('المبلغ المدفوع يجب أن يكون بين 0 وإجمالي الأمر');
        for (final it in items) {
          await db.into(db.batches).insert(BatchesCompanion.insert(
                productId: it.productId,
                batchNo: Value(it.batchNo),
                quantity: Value(q3(it.quantity)),
                expiry: Value(it.expiry),
                cost: Value(it.unitCost),
                supplierId: Value(o.supplierId),
                notes: Value('أمر شراء #$orderId'),
              ));
          // تحديث آخر تكلفة للصنف
          await (db.update(db.products)..where((t) => t.id.equals(it.productId)))
              .write(ProductsCompanion(costPrice: Value(it.unitCost)));
        }
        await (db.update(db.purchaseOrders)..where((t) => t.id.equals(orderId))).write(
            PurchaseOrdersCompanion(status: const Value('received'), receivedAt: Value(DateTime.now())));
        if (paid > 0) {
          await _cash(
              kind: 'supplier_payment',
              amount: -paid,
              method: normalizeMethod(method),
              category: 'دفع لمورد',
              note: 'استلام أمر شراء #$orderId',
              refType: 'order',
              refId: orderId,
              supplierId: o.supplierId);
        }
      });
  }

  int orderTotal(List<PurchaseOrderItem> items) =>
      items.fold<int>(0, (a, i) => a + (i.quantity * i.unitCost).round());

  // ═════════════ الصندوق ═════════════

  Future<int> _cash({
    required String kind,
    required int amount,
    String method = 'cash',
    String category = '',
    String note = '',
    DateTime? at,
    String? refType,
    int? refId,
    int? supplierId,
  }) =>
      db.into(db.cashEntries).insert(CashEntriesCompanion.insert(
            createdAt: at ?? DateTime.now(),
            kind: kind,
            method: Value(method),
            amount: amount,
            category: Value(category),
            note: Value(note),
            refType: Value(refType),
            refId: Value(refId),
            supplierId: Value(supplierId),
          ));

  /// حركة يدوية. [amount] موجب دائماً؛ الإشارة تُحدَّد من [kind]:
  /// opening/owner_in دخل، expense/owner_out خرج.
  Future<int> addManualEntry({
    required String kind,
    required int amount,
    String method = 'cash',
    String category = '',
    String note = '',
    DateTime? at,
  }) async {
    _w();
    if (amount <= 0) throw ArgumentError('المبلغ يجب أن يكون أكبر من صفر');
    final sign = switch (kind) {
      'opening' || 'owner_in' => 1,
      'expense' || 'owner_out' => -1,
      _ => throw ArgumentError('نوع حركة غير مدعوم: $kind'),
    };
    return _cash(kind: kind, amount: sign * amount, method: normalizeMethod(method), category: category, note: note, at: at);
  }

  /// دفعة مستقلة لمورد (تُخصم من الصندوق وتنقص رصيده المستحق).
  Future<int> addSupplierPayment({
    required int supplierId,
    required int amount,
    String method = 'cash',
    String note = '',
    DateTime? at,
  }) async {
    _w();
    if (amount <= 0) throw ArgumentError('المبلغ يجب أن يكون أكبر من صفر');
    return _cash(
        kind: 'supplier_payment',
        amount: -amount,
        method: normalizeMethod(method),
        category: 'دفع لمورد',
        note: note,
        at: at,
        supplierId: supplierId);
  }

  Stream<List<CashEntry>> watchCash({String filter = 'all', DateTime? from, DateTime? to}) {
    final q = db.select(db.cashEntries)
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt), (t) => OrderingTerm.desc(t.id)]);
    if (filter == 'in') q.where((t) => t.amount.isBiggerThanValue(0));
    if (filter == 'out') q.where((t) => t.amount.isSmallerThanValue(0));
    if (from != null) q.where((t) => t.createdAt.isBiggerOrEqualValue(from));
    if (to != null) q.where((t) => t.createdAt.isSmallerThanValue(to));
    return q.watch();
  }

  Stream<CashSummary> watchCashSummary({DateTime? from, DateTime? to}) =>
      db.select(db.cashEntries).watch().map((all) {
        final bal = <String, int>{};
        var tin = 0, tout = 0;
        for (final e in all) {
          bal[e.method] = (bal[e.method] ?? 0) + e.amount;
          final inPeriod = (from == null || !e.createdAt.isBefore(from)) && (to == null || e.createdAt.isBefore(to));
          if (inPeriod && e.kind != 'opening') {
            if (e.amount > 0) {
              tin += e.amount;
            } else {
              tout += -e.amount;
            }
          }
        }
        return CashSummary(tin, tout, bal);
      });

  Future<CashSummary> cashSummary({DateTime? from, DateTime? to}) => watchCashSummary(from: from, to: to).first;

  /// إغلاق اليوم: يطابق الرصيد النقدي الفعلي مع رصيد النظام ويسجّل الفرق كتسوية.
  Future<CashClosing> closeDay(int counted, {String note = ''}) {
    _w();
    return db.transaction(() async {
        if (counted < 0) throw ArgumentError('المبلغ لا يمكن أن يكون سالباً');
        final system = (await cashSummary()).cashBalance;
        final diff = counted - system;
        final id = await db.into(db.cashClosings).insert(CashClosingsCompanion.insert(
              createdAt: DateTime.now(),
              systemBalance: system,
              countedAmount: counted,
              difference: diff,
              note: Value(note),
            ));
        if (diff != 0) {
          await _cash(kind: 'adjustment', amount: diff, category: 'تسوية إغلاق', note: note.isEmpty ? 'فرق إغلاق اليوم' : note);
        }
        return (db.select(db.cashClosings)..where((t) => t.id.equals(id))).getSingle();
      });
  }

  Stream<List<CashClosing>> watchClosings() =>
      (db.select(db.cashClosings)..orderBy([(t) => OrderingTerm.desc(t.createdAt)])).watch();

  // ═════════════ كشف حساب المورد ═════════════

  /// المشتريات (أوامر مستلمة) تزيد المستحق للمورد، والدفعات تنقصه.
  /// الرصيد الموجب = علينا للمورد.
  Future<SupplierStatement> supplierStatement(int supplierId) async {
    final sup = await (db.select(db.suppliers)..where((t) => t.id.equals(supplierId))).getSingle();
    final orders = await (db.select(db.purchaseOrders)
          ..where((t) => t.supplierId.equals(supplierId) & t.status.equals('received')))
        .get();
    final events = <({DateTime date, int order, String desc, int debit, int credit, String kind})>[];
    for (final o in orders) {
      final total = orderTotal(await orderItems(o.id));
      events.add((date: o.receivedAt ?? o.createdAt, order: 0, desc: 'أمر شراء #${o.id}', debit: total, credit: 0, kind: 'order'));
    }
    final pays = await (db.select(db.cashEntries)
          ..where((t) => t.kind.equals('supplier_payment') & t.supplierId.equals(supplierId)))
        .get();
    for (final e in pays) {
      events.add((
        date: e.createdAt,
        order: 1,
        desc: e.note.isEmpty ? 'دفعة' : e.note,
        debit: 0,
        credit: -e.amount,
        kind: 'payment'
      ));
    }
    events.sort((a, b) {
      final c = a.date.compareTo(b.date);
      return c != 0 ? c : a.order.compareTo(b.order);
    });
    var bal = sup.openingBalance;
    final rows = <StatementRow>[];
    if (sup.openingBalance != 0) {
      rows.add(StatementRow(DateTime.fromMillisecondsSinceEpoch(0), 'رصيد افتتاحي (ذمم سابقة)', sup.openingBalance > 0 ? sup.openingBalance : 0, sup.openingBalance < 0 ? -sup.openingBalance : 0, bal, 'opening'));
    }
    for (final e in events) {
      bal += e.debit - e.credit;
      rows.add(StatementRow(e.date, e.desc, e.debit, e.credit, bal, e.kind));
    }
    return SupplierStatement(sup, sup.openingBalance, rows);
  }

  /// أرصدة كل الموردين: معرّف المورد → المستحق له.
  Future<Map<int, int>> supplierBalances() async {
    final sups = await db.select(db.suppliers).get();
    final out = <int, int>{for (final s in sups) s.id: s.openingBalance};
    final orders = await (db.select(db.purchaseOrders)..where((t) => t.status.equals('received'))).get();
    final items = await db.select(db.purchaseOrderItems).get();
    final totals = <int, int>{};
    for (final i in items) {
      totals[i.orderId] = (totals[i.orderId] ?? 0) + (i.quantity * i.unitCost).round();
    }
    for (final o in orders) {
      out[o.supplierId] = (out[o.supplierId] ?? 0) + (totals[o.id] ?? 0);
    }
    final pays = await (db.select(db.cashEntries)..where((t) => t.kind.equals('supplier_payment'))).get();
    for (final e in pays) {
      if (e.supplierId != null) out[e.supplierId!] = (out[e.supplierId!] ?? 0) + e.amount; // amount سالب
    }
    return out;
  }
}
