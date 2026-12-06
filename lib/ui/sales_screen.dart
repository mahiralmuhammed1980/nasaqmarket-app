import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../app_state.dart';
import '../core/discounts.dart';
import '../core/format.dart';
import '../core/gs1.dart';
import '../data/database.dart';
import '../data/repository.dart';
import '../services/invoice_pdf.dart';
import 'common.dart';
import 'scanner.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});
  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  String _q = '';
  bool _returns = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => canWrite(context) ? Navigator.push(context, MaterialPageRoute(builder: (_) => const NewInvoicePage())) : null,
          icon: const Icon(Icons.add),
          label: const Text('فاتورة جديدة'),
        ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('الفواتير'), icon: Icon(Icons.receipt_long)),
                ButtonSegment(value: true, label: Text('المرتجعات'), icon: Icon(Icons.assignment_return_outlined)),
              ],
              selected: {_returns},
              onSelectionChanged: (v) => setState(() => _returns = v.first),
            ),
          ),
          if (_returns) const Expanded(child: _ReturnsList()),
          if (!_returns) SearchBox(onChanged: (v) => setState(() => _q = v), hint: 'ابحث باسم الزبون أو رقم الفاتورة أو الهاتف'),
          if (!_returns) Expanded(
            child: StreamBuilder<List<Invoice>>(
              stream: context.repo.watchInvoices(query: _q),
              builder: (ctx, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final list = snap.data!;
                if (list.isEmpty) return const EmptyState(Icons.receipt_long, 'لا توجد فواتير بعد');
                return Centered(
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: list.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final inv = list[i];
                      return ListTile(
                        title: Text(inv.customerName.isEmpty ? 'زبون نقدي' : inv.customerName),
                        subtitle: Text('${inv.number} • ${dateTimeFmt(inv.createdAt)}'),
                        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text(money(inv.total), style: const TextStyle(fontWeight: FontWeight.bold)),
                          if (inv.paymentStatus != 'paid')
                            Text(paymentStatusLabel(inv.paymentStatus), style: TextStyle(color: Colors.orange.shade800, fontSize: 12)),
                        ]),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => InvoiceDetailPage(invoiceId: inv.id))),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ]),
      );
}

// ═════════════ فاتورة جديدة ═════════════

class _Line {
  final Product product;
  final double stock;
  double qty;

  /// السعر الأصلي، والسعر بعد التخفيض (تلقائي من الحملات أو يدوي)، واسم التخفيض.
  final int listPrice;
  int price;
  String label;
  _Line(this.product, this.stock, {AppliedDiscount? applied})
      : qty = 1,
        listPrice = product.salePrice,
        price = applied?.netPrice ?? product.salePrice,
        label = applied?.label ?? '';
  int get total => (qty * price).round();
  bool get discounted => price < listPrice;

  /// تنبيه (لا منع): البيع بأقل من التكلفة.
  bool get belowCost => product.costPrice > 0 && price < product.costPrice;
}

/// خصم على الصنف: سعر مباشر، أو نسبة %، أو مبلغ من سعر القطعة (يمكن إلغاؤه وإعادة السعر الأصلي).
/// يعيد true إن تغيّر السعر.
Future<bool> showLinePriceDialog(BuildContext context, _Line l) async {
    final c = TextEditingController();
    var mode = 0; // 0 سعر مباشر | 1 نسبة % | 2 مبلغ مخصوم
    c.text = '${l.price}';
    final res = await showDialog<(int, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        int? preview() {
          final n = parseInt(c.text);
          if (n == null || n < 0) return null;
          return switch (mode) {
            0 => n,
            1 => n > 100 ? null : (l.listPrice * (100 - n) / 100).round(),
            _ => l.listPrice - n < 0 ? 0 : l.listPrice - n,
          };
        }

        final p = preview();
        return AlertDialog(
          title: Text('سعر ${l.product.displayName}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('السعر الأصلي: ${money(l.listPrice)}'),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('السعر')),
                ButtonSegment(value: 1, label: Text('نسبة %')),
                ButtonSegment(value: 2, label: Text('مبلغ')),
              ],
              selected: {mode},
              onSelectionChanged: (s) => setS(() {
                mode = s.first;
                c.text = mode == 0 ? '${l.price}' : '';
              }),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: c,
              keyboardType: TextInputType.number,
              autofocus: true,
              onChanged: (_) => setS(() {}),
              decoration: InputDecoration(labelText: mode == 0 ? 'سعر الوحدة' : (mode == 1 ? 'نسبة الخصم %' : 'مبلغ الخصم من القطعة'), border: const OutlineInputBorder()),
            ),
            if (p != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('السعر بعد الخصم: ${money(p)}', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (p != null && l.product.costPrice > 0 && p < l.product.costPrice)
              Padding(padding: const EdgeInsets.only(top: 4), child: Text('تنبيه: أقل من التكلفة (${money(l.product.costPrice)})', style: TextStyle(color: Colors.orange.shade900))),
          ]),
          actions: [
            if (l.discounted) TextButton(onPressed: () => Navigator.pop(ctx, (l.listPrice, 'reset')), child: const Text('إلغاء الخصم')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: p == null ? null : () => Navigator.pop(ctx, (p, 'manual')), child: const Text('حفظ')),
          ],
        );
      }),
    );
    if (res == null) return false;
    l.price = res.$1;
    l.label = res.$2 == 'reset' || res.$1 >= l.listPrice ? '' : 'خصم يدوي';
    return true;
  }

class NewInvoicePage extends StatefulWidget {
  const NewInvoicePage({super.key});
  @override
  State<NewInvoicePage> createState() => _NewInvoicePageState();
}

class _NewInvoicePageState extends State<NewInvoicePage> {
  final _form = GlobalKey<FormState>();
  final name = TextEditingController();
  final phone = TextEditingController();
  final discount = TextEditingController(text: '0');
  final paid = TextEditingController();
  final notes = TextEditingController();
  final lines = <_Line>[];
  List<DiscountCampaign> _campaigns = [];
  String method = 'cash';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    context.repoRead.activeCampaigns().then((c) {
      if (mounted) setState(() => _campaigns = c);
    });
  }

  AppliedDiscount? _auto(Product p) => resolveDiscount(p, _campaigns, context.appRead.effectiveNow);

  int get subtotal => lines.fold(0, (a, l) => a + l.total);
  int get disc => parseInt(discount.text) ?? 0;
  int get total => subtotal - disc;

  Future<void> _addProduct(Product p) async {
    final i = lines.indexWhere((l) => l.product.id == p.id);
    final stock = await context.repo.stockOf(p.id);
    if (!mounted) return;
    setState(() {
      if (i >= 0) {
        lines[i].qty = q3(lines[i].qty + 1);
      } else {
        lines.add(_Line(p, stock, applied: _auto(p)));
      }
    });
  }

  Future<void> _pick() async {
    final p = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProductPicker(auto: _auto),
    );
    if (p != null) _addProduct(p);
  }

  Future<void> _scan() async {
    final raw = await scanBarcode(context);
    if (raw == null || !mounted) return;
    final code = parseGs1(raw).gtin ?? raw;
    final p = await context.repo.productByBarcode(code);
    if (!mounted) return;
    if (p == null) {
      snack(context, 'لا يوجد صنف بالباركود $code', error: true);
      return;
    }
    _addProduct(p);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (lines.isEmpty) {
      snack(context, 'أضف صنفاً واحداً على الأقل', error: true);
      return;
    }
    if (disc < 0 || disc > subtotal) {
      snack(context, 'قيمة الخصم غير صالحة', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final paidAmt = paid.text.trim().isEmpty ? total : (parseInt(paid.text) ?? total);
      final inv = await context.repo.createInvoice(
        customerName: name.text.trim(),
        customerPhone: phone.text.trim(),
        lines: [for (final l in lines) InvoiceLine(l.product.id, l.qty, l.price, listPrice: l.listPrice, discountLabel: l.label)],
        discount: disc,
        paymentMethod: method,
        paidAmount: paidAmt,
        notes: notes.text.trim(),
      );
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => InvoiceDetailPage(invoiceId: inv.id)));
    } on InsufficientStock catch (e) {
      snack(context, e.toString(), error: true);
    } catch (e) {
      snack(context, 'تعذّر حفظ الفاتورة: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editPrice(_Line l) async {
    if (await showLinePriceDialog(context, l) && mounted) setState(() {});
  }

  Future<void> _editQty(_Line l) async {
    final cfg = context.appRead.cfg;
    final c = TextEditingController(text: qtyFmt(l.qty));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('الكمية (${l.product.unit})'),
        content: TextField(controller: c, keyboardType: cfg.qtyKeyboard, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, cfg.readQty(c.text)), child: const Text('حفظ')),
        ],
      ),
    );
    if (v != null && v > 0) setState(() => l.qty = v);
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final itemsPane = Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(child: FilledButton.icon(onPressed: _pick, icon: const Icon(Icons.add), label: const Text('إضافة صنف'))),
          const SizedBox(width: 8),
          IconButton.filledTonal(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner), tooltip: 'مسح باركود'),
        ]),
      ),
      Expanded(
        child: lines.isEmpty
            ? const EmptyState(Icons.shopping_cart_outlined, 'أضف الأصناف بالبحث أو بمسح الباركود')
            : ListView.separated(
                itemCount: lines.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final l = lines[i];
                  final over = l.qty > l.stock;
                  return ListTile(
                    title: Text(l.product.displayName),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text.rich(TextSpan(children: [
                        if (l.discounted)
                          TextSpan(text: '${money(l.listPrice)}  ', style: const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)),
                        TextSpan(text: '${money(l.price)} × ${qtyFmt(l.qty)} = ${money(l.total)}'),
                      ])),
                      if (l.discounted && l.label.isNotEmpty) Text('تخفيض: ${l.label}', style: TextStyle(color: Colors.green.shade800, fontSize: 12)),
                      if (l.belowCost) Text('تنبيه: السعر أقل من التكلفة (${money(l.product.costPrice)})', style: TextStyle(color: Colors.orange.shade900, fontSize: 12, fontWeight: FontWeight.bold)),
                      if (over) Text('المتاح ${qtyFmt(l.stock)} فقط', style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ]),
                    isThreeLine: l.discounted || l.belowCost || over,
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: l.qty > 1 ? () => setState(() => l.qty = q3(l.qty - 1)) : null),
                      InkWell(
                        onTap: () => _editQty(l),
                        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8), child: Text(qtyFmt(l.qty), style: const TextStyle(fontWeight: FontWeight.bold))),
                      ),
                      IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => l.qty = q3(l.qty + 1))),
                      IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => lines.removeAt(i))),
                    ]),
                    onTap: () => _editPrice(l),
                  );
                },
              ),
      ),
    ]);

    final side = Form(
      key: _form,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        formField('اسم الزبون (اختياري)', name),
        formField('هاتف الزبون (اختياري)', phone, type: TextInputType.phone),
        Row(children: [
          Expanded(child: formField('الخصم', discount, type: TextInputType.number, onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          Expanded(child: formField('المدفوع (اتركه فارغاً = كامل)', paid, type: TextInputType.number)),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: DropdownButtonFormField<String>(
            initialValue: method,
            decoration: const InputDecoration(labelText: 'طريقة الدفع', border: OutlineInputBorder()),
            items: [for (final m in ['cash', 'card', 'transfer', 'credit']) DropdownMenuItem(value: m, child: Text(paymentMethodLabel(m)))],
            onChanged: (v) => setState(() => method = v ?? 'cash'),
          ),
        ),
        formField('ملاحظات', notes),
        const Divider(),
        _row('المجموع', money(subtotal)),
        _row('الخصم', money(disc)),
        _row('الإجمالي', money(total), bold: true),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.check),
          label: const Text('حفظ الفاتورة'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ]),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('فاتورة جديدة')),
      body: wide
          ? Row(children: [Expanded(flex: 3, child: itemsPane), const VerticalDivider(width: 1), Expanded(flex: 2, child: side)])
          : Column(children: [
              Expanded(flex: 4, child: itemsPane),
              const Divider(height: 1),
              Expanded(flex: 5, child: side),
            ]),
    );
  }

  Widget _row(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 18 : null)),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 18 : null)),
        ]),
      );
}

class _ProductPicker extends StatefulWidget {
  final AppliedDiscount? Function(Product) auto;
  const _ProductPicker({required this.auto});
  @override
  State<_ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<_ProductPicker> {
  String _q = '';
  @override
  Widget build(BuildContext context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .8,
        child: Column(children: [
          SearchBox(onChanged: (v) => setState(() => _q = v), hint: 'ابحث عن صنف'),
          Expanded(
            child: StreamBuilder<List<ProductStock>>(
              stream: context.repo.watchProducts(query: _q),
              builder: (ctx, s) {
                final list = s.data ?? [];
                if (list.isEmpty) return const EmptyState(Icons.search_off, 'لا نتائج');
                return ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, i) => ListTile(
                    enabled: list[i].stock > 0,
                    title: Text(list[i].product.displayName),
                    subtitle: Text(() {
                      final a = widget.auto(list[i].product);
                      final price = a == null ? money(list[i].product.salePrice) : '${money(a.netPrice)} (بدل ${money(a.listPrice)}) • ${a.campaign.name}';
                      return 'المتاح ${qtyFmt(list[i].stock)} • $price';
                    }()),
                    onTap: () => Navigator.pop(context, list[i].product),
                  ),
                );
              },
            ),
          ),
        ]),
      );
}

// ═════════════ تفاصيل الفاتورة ═════════════

class InvoiceDetailPage extends StatefulWidget {
  final int invoiceId;
  const InvoiceDetailPage({super.key, required this.invoiceId});
  @override
  State<InvoiceDetailPage> createState() => _InvoiceDetailPageState();
}

class _InvoiceDetailPageState extends State<InvoiceDetailPage> {
  Invoice? inv;
  List<InvoiceItem> items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = context.appRead.db;
    final i = await (db.select(db.invoices)..where((t) => t.id.equals(widget.invoiceId))).getSingleOrNull();
    final it = i == null ? <InvoiceItem>[] : await context.repoRead.invoiceItems(i.id);
    if (mounted) setState(() {
      inv = i;
      items = it;
    });
  }

  Future<List<int>> _pdf() async => buildInvoicePdf(inv!, items, context.app.store);

  @override
  Widget build(BuildContext context) {
    final i = inv;
    if (i == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(title: Text(i.number), actions: [
        IconButton(
            tooltip: 'مشاركة / تصدير PDF',
            icon: const Icon(Icons.share),
            onPressed: () async => Printing.sharePdf(bytes: Uint8List.fromList(await _pdf()), filename: '${i.number}.pdf')),
        IconButton(
            tooltip: 'طباعة',
            icon: const Icon(Icons.print),
            onPressed: () => Printing.layoutPdf(onLayout: (_) async => Uint8List.fromList(await _pdf()), name: i.number)),
        PopupMenuButton<String>(
          onSelected: (v) async {
            if (v == 'settle') {
              final m = await showDialog<String>(
                context: context,
                builder: (ctx) => SimpleDialog(
                  title: const Text('وسيلة سداد المتبقي'),
                  children: [for (final m in ['cash', 'card', 'transfer']) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, m), child: Text(paymentMethodLabel(m)))],
                ),
              );
              if (m == null || !context.mounted) return;
              await context.repo.settleInvoice(i.id, method: m);
              _load();
            } else if (v == 'return') {
              if (!canWrite(context)) return;
              await Navigator.push(context, MaterialPageRoute(builder: (_) => ReturnPage(invoiceId: i.id)));
              _load();
            } else if (v == 'void') {
              if (await confirm(context, 'حذف الفاتورة؟', body: 'ستعود الكميات إلى المخزون ولا يمكن التراجع.', danger: true, ok: 'حذف')) {
                await context.repo.voidInvoice(i.id);
                if (context.mounted) Navigator.pop(context);
              }
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'return', child: Text('إرجاع / استبدال')),
            if (i.paymentStatus != 'paid') const PopupMenuItem(value: 'settle', child: Text('تسجيل السداد الكامل')),
            const PopupMenuItem(value: 'void', child: Text('حذف الفاتورة وإرجاع الكميات')),
          ],
        ),
      ]),
      body: Centered(
        maxWidth: 700,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(context.app.store.name.isEmpty ? 'نسق مودا' : context.app.store.name, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('الزبون: ${i.customerName.isEmpty ? 'زبون نقدي' : i.customerName}${i.customerPhone.isEmpty ? '' : ' • ${i.customerPhone}'}'),
          Text('التاريخ: ${dateTimeFmt(i.createdAt)}'),
          const Divider(height: 24),
          for (final it in items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(it.productName),
              subtitle: Text('${money(it.unitPrice)} × ${qtyFmt(it.quantity)}${it.listPrice > it.unitPrice ? '\nالسعر الأصلي ${money(it.listPrice)}${it.discountLabel.isEmpty ? '' : ' • ${it.discountLabel}'}' : ''}'),
              trailing: Text(money(it.lineTotal), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          const Divider(height: 24),
          _r('المجموع', money(i.subtotal)),
          if (i.discount > 0) _r('الخصم', money(i.discount)),
          _r('الإجمالي', money(i.total), bold: true),
          _r('طريقة الدفع', paymentMethodLabel(i.paymentMethod)),
          _r('حالة الدفع', paymentStatusLabel(i.paymentStatus)),
          if (i.returnedAmount > 0) _r('المرتجع', money(i.returnedAmount)),
          if (i.returnedAmount > 0) _r('الصافي بعد المرتجع', money(i.netTotal), bold: true),
          if (i.paymentStatus != 'paid') _r('المتبقي', money(i.remaining)),
          if (i.notes.isNotEmpty) _r('ملاحظات', i.notes),
        ]),
      ),
    );
  }

  Widget _r(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
          Flexible(child: Text(v, style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 18 : null))),
        ]),
      );
}

// ═════════════ المرتجعات والاستبدال ═════════════

class _ReturnsList extends StatelessWidget {
  const _ReturnsList();

  @override
  Widget build(BuildContext context) => StreamBuilder<List<SalesReturn>>(
        stream: context.repo.watchReturns(),
        builder: (ctx, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final list = snap.data!;
          if (list.isEmpty) return const EmptyState(Icons.assignment_return_outlined, 'لا توجد مرتجعات.\nافتح فاتورة واختر «إرجاع / استبدال» من القائمة.');
          return StreamBuilder<List<Invoice>>(
            stream: context.repo.watchInvoices(),
            builder: (ctx, inv) {
              final nums = {for (final i in inv.data ?? <Invoice>[]) i.id: i.number};
              return Centered(
                child: ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final r = list[i];
                    return ListTile(
                      leading: Icon(r.exchangeInvoiceId != null ? Icons.swap_horiz : Icons.assignment_return_outlined),
                      title: Text('${r.number} • فاتورة ${nums[r.invoiceId] ?? '—'}'),
                      subtitle: Text('${dateTimeFmt(r.createdAt)}${r.exchangeInvoiceId != null ? ' • استبدال' : ''}${r.note.isEmpty ? '' : '\n${r.note}'}'),
                      isThreeLine: r.note.isNotEmpty,
                      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(money(r.total), style: const TextStyle(fontWeight: FontWeight.bold)),
                        if (r.cashRefund > 0) Text('رُدَّ نقداً ${money(r.cashRefund)}', style: TextStyle(color: Colors.orange.shade900, fontSize: 12)),
                      ]),
                      onTap: () => _details(context, r),
                    );
                  },
                ),
              );
            },
          );
        },
      );

  Future<void> _details(BuildContext context, SalesReturn r) async {
    final items = await context.repoRead.returnItems(r.id);
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.number, style: Theme.of(context).textTheme.titleMedium),
            Text(dateTimeFmt(r.createdAt)),
            const Divider(),
            for (final it in items)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(it.productName),
                subtitle: Text('${qtyFmt(it.quantity)} × ${money(it.unitPrice)}'),
                trailing: Text(money(it.value), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            const Divider(),
            Text('قيمة المرتجع: ${money(r.total)}', style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(r.cashRefund > 0 ? 'رُدَّ نقداً من الصندوق: ${money(r.cashRefund)}' : 'لم يخرج نقد من الصندوق'),
            if (r.note.isNotEmpty) Text('ملاحظة: ${r.note}'),
          ]),
        ),
      ),
    );
  }
}

/// إرجاع أصناف من فاتورة نقداً، مع استبدال اختياري بأصناف جديدة (مقاس بمقاس مثلاً) في عملية واحدة.
class ReturnPage extends StatefulWidget {
  final int invoiceId;
  const ReturnPage({super.key, required this.invoiceId});
  @override
  State<ReturnPage> createState() => _ReturnPageState();
}

class _ReturnPageState extends State<ReturnPage> {
  Invoice? _inv;
  List<InvoiceItem> _items = [];
  Map<int, double> _prev = {};
  final _qty = <int, double>{};
  final _exchange = <_Line>[];
  List<DiscountCampaign> _campaigns = [];
  final _note = TextEditingController();
  String _method = 'cash';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.repoRead;
    final inv = await (repo.db.select(repo.db.invoices)..where((t) => t.id.equals(widget.invoiceId))).getSingleOrNull();
    if (inv == null) return;
    final items = await repo.invoiceItems(inv.id);
    final prev = await repo.returnedQuantities(inv.id);
    final camps = await repo.activeCampaigns();
    if (mounted) {
      setState(() {
        _inv = inv;
        _items = items;
        _prev = prev;
        _campaigns = camps;
      });
    }
  }

  double _avail(InvoiceItem it) => q3(it.quantity - (_prev[it.id] ?? 0));

  ReturnPlan? get _plan {
    final inv = _inv;
    if (inv == null) return null;
    try {
      return planReturn(inv, _items, _prev, _qty);
    } on StateError {
      return null;
    }
  }

  int get _newTotal => _exchange.fold(0, (a, l) => a + l.total);

  AppliedDiscount? _auto(Product p) => resolveDiscount(p, _campaigns, context.appRead.effectiveNow);

  Future<void> _addExchange() async {
    final p = await showModalBottomSheet<Product>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ProductPicker(auto: _auto),
    );
    if (p == null || !mounted) return;
    final stock = await context.repoRead.stockOf(p.id);
    if (!mounted) return;
    setState(() {
      final i = _exchange.indexWhere((l) => l.product.id == p.id);
      if (i >= 0) {
        _exchange[i].qty = q3(_exchange[i].qty + 1);
      } else {
        _exchange.add(_Line(p, stock, applied: _auto(p)));
      }
    });
  }

  Future<void> _confirm() async {
    final plan = _plan;
    final inv = _inv!;
    if (plan == null || plan.isEmpty) {
      snack(context, 'اختر صنفاً واحداً على الأقل للإرجاع', error: true);
      return;
    }
    final exchange = _exchange.isNotEmpty;
    final credit = plan.owed;
    final cashRefund = exchange ? (credit > _newTotal ? credit - _newTotal : 0) : credit;
    final cashIn = exchange ? (_newTotal > credit ? _newTotal - credit : 0) : 0;
    final summary = StringBuffer('قيمة المرتجع: ${money(plan.value)}');
    if (plan.value > plan.owed) summary.write('\nمنها ${money(plan.value - plan.owed)} تُخصم من دين الزبون');
    if (exchange) summary.write('\nقيمة الأصناف الجديدة: ${money(_newTotal)}');
    summary.write(cashRefund > 0
        ? '\nيخرج من الصندوق نقداً: ${money(cashRefund)}'
        : cashIn > 0
            ? '\nيدفع الزبون: ${money(cashIn)}'
            : '\nلا حركة نقد في الصندوق');
    if (!await confirm(context, exchange ? 'تأكيد الاستبدال؟' : 'تأكيد الإرجاع؟', body: summary.toString(), ok: 'تأكيد')) return;
    if (!mounted) return;
    setState(() => _saving = true);
    final repo = context.repoRead;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final r = await repo.createReturn(
        invoiceId: inv.id,
        quantities: _qty,
        note: _note.text,
        exchangeLines: [for (final l in _exchange) InvoiceLine(l.product.id, l.qty, l.price, listPrice: l.listPrice, discountLabel: l.label)],
        exchangeMethod: _method,
      );
      nav.pop();
      messenger.showSnackBar(SnackBar(
          content: Text('${r.number}: ${exchange ? 'تم الاستبدال' : 'تم الإرجاع'}${r.cashRefund > 0 ? ' • رُدَّ نقداً ${money(r.cashRefund)}' : ''}')));
    } on InsufficientStock catch (e) {
      if (mounted) snack(context, e.toString(), error: true);
    } on StateError catch (e) {
      if (mounted) snack(context, e.message, error: true);
    } on ReadOnlyMode catch (e) {
      if (mounted) snack(context, e.toString(), error: true);
    } catch (e) {
      if (mounted) snack(context, 'تعذّر الحفظ: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = _inv;
    if (inv == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final plan = _plan;
    final exchange = _exchange.isNotEmpty;
    final owed = plan?.owed ?? 0;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('إرجاع / استبدال • ${inv.number}')),
      body: Centered(
        maxWidth: 720,
        child: SafeArea(
          top: false,
          child: ListView(padding: const EdgeInsets.all(12), children: [
            Text('الأصناف المرتجعة', style: Theme.of(context).textTheme.titleMedium),
            const Text('اختر الكمية التي يعيدها الزبون من كل صنف. الإرجاع نقداً بسعر البيع بعد التخفيض.'),
            const SizedBox(height: 8),
            for (final it in _items)
              Card(
                child: ListTile(
                  title: Text(it.productName),
                  subtitle: Text(_avail(it) <= 0
                      ? 'تم إرجاعه بالكامل'
                      : '${money(it.unitPrice)} • المتاح للإرجاع ${qtyFmt(_avail(it))} من ${qtyFmt(it.quantity)}'),
                  trailing: _avail(it) <= 0
                      ? null
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: (_qty[it.id] ?? 0) > 0 ? () => setState(() => _qty[it.id] = q3((_qty[it.id] ?? 0) - 1) < 0 ? 0 : q3((_qty[it.id] ?? 0) - 1)) : null),
                          SizedBox(width: 28, child: Center(child: Text(qtyFmt(_qty[it.id] ?? 0), style: const TextStyle(fontWeight: FontWeight.bold)))),
                          IconButton(
                              icon: const Icon(Icons.add_circle_outline),
                              onPressed: (_qty[it.id] ?? 0) + 1 <= _avail(it) ? () => setState(() => _qty[it.id] = q3((_qty[it.id] ?? 0) + 1)) : null),
                        ]),
                ),
              ),
            const SizedBox(height: 4),
            formField('سبب الإرجاع (اختياري)', _note),
            const Divider(height: 24),
            Row(children: [
              Expanded(child: Text('الاستبدال بأصناف جديدة (اختياري)', style: Theme.of(context).textTheme.titleMedium)),
              OutlinedButton.icon(onPressed: _addExchange, icon: const Icon(Icons.add), label: const Text('إضافة صنف بديل')),
            ]),
            if (_exchange.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('بلا استبدال: يُرَدّ المبلغ نقداً.')),
            for (var i = 0; i < _exchange.length; i++) _exchangeTile(i),
            const SizedBox(height: 8),
            Card(
              color: cs.secondaryContainer.withValues(alpha: .5),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _sum('قيمة المرتجع', money(plan?.value ?? 0), bold: true),
                  if (plan != null && plan.value > plan.owed) _sum('تُخصم من دين الزبون', money(plan.value - plan.owed)),
                  if (exchange) _sum('قيمة الأصناف الجديدة', money(_newTotal)),
                  const Divider(),
                  if (!exchange)
                    _sum(owed > 0 ? 'يُرَدّ للزبون نقداً' : 'لا يُرَدّ نقد', money(owed), bold: true)
                  else if (_newTotal > owed)
                    _sum('يدفع الزبون', money(_newTotal - owed), bold: true)
                  else if (owed > _newTotal)
                    _sum('يُرَدّ للزبون نقداً', money(owed - _newTotal), bold: true)
                  else
                    _sum('الفرق', 'لا فرق', bold: true),
                  if (exchange && _newTotal > owed)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: DropdownButtonFormField<String>(
                        initialValue: _method,
                        decoration: const InputDecoration(labelText: 'وسيلة دفع الفرق', border: OutlineInputBorder()),
                        items: [for (final m in ['cash', 'card', 'transfer']) DropdownMenuItem(value: m, child: Text(paymentMethodLabel(m)))],
                        onChanged: (v) => setState(() => _method = v ?? 'cash'),
                      ),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _saving ? null : _confirm,
              icon: Icon(exchange ? Icons.swap_horiz : Icons.assignment_return_outlined),
              label: Text(exchange ? 'تأكيد الاستبدال' : 'تأكيد الإرجاع'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _exchangeTile(int i) {
    final l = _exchange[i];
    final over = l.qty > l.stock;
    return Card(
      child: ListTile(
        title: Text(l.product.displayName),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text.rich(TextSpan(children: [
            if (l.discounted) TextSpan(text: '${money(l.listPrice)}  ', style: const TextStyle(decoration: TextDecoration.lineThrough, color: Colors.grey)),
            TextSpan(text: '${money(l.price)} × ${qtyFmt(l.qty)} = ${money(l.total)}'),
          ])),
          if (l.discounted && l.label.isNotEmpty) Text('تخفيض: ${l.label}', style: TextStyle(color: Colors.green.shade800, fontSize: 12)),
          if (l.belowCost) Text('تنبيه: السعر أقل من التكلفة', style: TextStyle(color: Colors.orange.shade900, fontSize: 12, fontWeight: FontWeight.bold)),
          if (over) Text('المتاح ${qtyFmt(l.stock)} فقط', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
        isThreeLine: l.discounted || l.belowCost || over,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: l.qty > 1 ? () => setState(() => l.qty = q3(l.qty - 1)) : null),
          Text(qtyFmt(l.qty), style: const TextStyle(fontWeight: FontWeight.bold)),
          IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => setState(() => l.qty = q3(l.qty + 1))),
          IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => _exchange.removeAt(i))),
        ]),
        onTap: () async {
          if (await showLinePriceDialog(context, l) && mounted) setState(() {});
        },
      ),
    );
  }

  Widget _sum(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontWeight: bold ? FontWeight.bold : null)),
          Text(v, style: TextStyle(fontWeight: bold ? FontWeight.bold : null, fontSize: bold ? 17 : null)),
        ]),
      );
}
