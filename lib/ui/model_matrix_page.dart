import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/business.dart';
import '../core/format.dart';
import '../core/sizes.dart';
import '../data/repository.dart';
import 'common.dart';
import 'inventory_screen.dart';

/// لوحة المقاسات: شبكة مقاس × لون بالكميات لموديل واحد، مع إضافة مقاسات وألوان جديدة بنقرة.
class ModelMatrixPage extends StatelessWidget {
  final String name, brand;
  const ModelMatrixPage({super.key, required this.name, required this.brand});

  ModelGroup? _find(List<ProductStock> all) {
    final k = '${normKey(name)}|${normKey(brand)}';
    for (final g in groupModels(all)) {
      if (g.key == k) return g;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<ProductStock>>(
        stream: context.repo.watchProducts(),
        builder: (ctx, snap) {
          if (!snap.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          final g = _find(snap.data!);
          return Scaffold(
            appBar: AppBar(title: Text(brand.isEmpty ? name : '$name • $brand'), actions: [
              if (g != null)
                IconButton(
                  tooltip: 'إضافة مقاس أو لون',
                  icon: const Icon(Icons.add_box_outlined),
                  onPressed: () => canWrite(context) ? _addDialog(context, g) : null,
                ),
            ]),
            body: g == null ? const EmptyState(Icons.grid_off, 'لا توجد أصناف لهذا الموديل') : _Body(g),
          );
        },
      );
}

class _Body extends StatelessWidget {
  final ModelGroup g;
  const _Body(this.g);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sizes = g.sizes;
    final colors = g.colors;
    final byCell = {for (final v in g.variants) ModelGroup.cell(v.product.size, v.product.color): v};
    final prices = g.variants.map((v) => v.product.salePrice).toList()..sort();
    final costValue = g.variants.fold<double>(0, (a, v) => a + v.stock * v.product.costPrice).round();
    String sizeLabel(String s) => s.isEmpty ? 'بلا مقاس' : s;
    String colorLabel(String c) => c.isEmpty ? 'بلا لون' : c;

    double rowTotal(String color) => q3(g.variants.where((v) => normKey(v.product.color) == normKey(color)).fold<double>(0, (a, v) => a + v.stock));
    double colTotal(String size) => q3(g.variants.where((v) => normKey(v.product.size) == normKey(size)).fold<double>(0, (a, v) => a + v.stock));

    Widget cell(String size, String color) {
      final v = byCell[ModelGroup.cell(size, color)];
      if (v == null) {
        return InkWell(
          onTap: () => canWrite(context) ? _createCell(context, g, size, color) : null,
          child: const SizedBox(height: 52, child: Center(child: Icon(Icons.add, size: 18, color: Colors.grey))),
        );
      }
      final out = v.stock <= 0;
      final low = !out && v.low;
      return InkWell(
        onTap: () => _cellSheet(context, v),
        child: Container(
          height: 52,
          color: out ? Colors.red.withValues(alpha: .14) : (low ? Colors.orange.withValues(alpha: .2) : Colors.green.withValues(alpha: .08)),
          child: Center(
            child: Text(qtyFmt(v.stock),
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: out ? Colors.red.shade800 : (low ? Colors.orange.shade900 : null))),
          ),
        ),
      );
    }

    Widget head(String t) => Container(
          height: 40,
          color: cs.surfaceContainerHighest,
          child: Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center))),
        );
    Widget tot(String t, {bool bold = true}) => Container(
          height: 52,
          color: cs.surfaceContainerHighest.withValues(alpha: .5),
          child: Center(child: Text(t, style: TextStyle(fontWeight: bold ? FontWeight.bold : null))),
        );

    return Centered(
      maxWidth: 1000,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 24, runSpacing: 8, children: [
              _kv(context, 'إجمالي القطع', qtyFmt(g.totalStock)),
              _kv(context, 'التوليفات', '${g.variants.length}'),
              if (g.outCount > 0) _kv(context, 'نفد', '${g.outCount}', color: Colors.red.shade800),
              if (g.lowCount > 0) _kv(context, 'منخفض', '${g.lowCount}', color: Colors.orange.shade900),
              _kv(context, 'السعر', prices.first == prices.last ? money(prices.first) : '${money(prices.first)} - ${money(prices.last)}'),
              _kv(context, 'قيمة المخزون بالتكلفة', money(costValue)),
              if (g.category.isNotEmpty) _kv(context, 'التصنيف', g.category),
              if (g.season.isNotEmpty) _kv(context, 'الموسم', seasonLabel(g.season)),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          _legend(Colors.green.withValues(alpha: .3), 'متوفر'),
          _legend(Colors.orange.withValues(alpha: .5), 'منخفض'),
          _legend(Colors.red.withValues(alpha: .35), 'نفد'),
          const Spacer(),
          const Text('+ = توليفة غير موجودة', style: TextStyle(fontSize: 12, color: Colors.grey)),
        ]),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const FixedColumnWidth(66),
              columnWidths: const {0: FixedColumnWidth(96)},
              border: TableBorder.all(color: cs.outlineVariant, width: .5),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(children: [head('اللون \\ المقاس'), for (final s in sizes) head(sizeLabel(s)), head('المجموع')]),
                for (final c in colors)
                  TableRow(children: [
                    Container(height: 52, color: cs.surfaceContainerHighest.withValues(alpha: .5), alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(colorLabel(c), style: const TextStyle(fontWeight: FontWeight.bold), textAlign: TextAlign.center)),
                    for (final s in sizes) cell(s, c),
                    tot(qtyFmt(rowTotal(c))),
                  ]),
                TableRow(children: [
                  tot('المجموع'),
                  for (final s in sizes) tot(qtyFmt(colTotal(s))),
                  tot(qtyFmt(g.totalStock)),
                ]),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('اضغط خلية لإضافة كمية أو تعديل الصنف، أو «+» لإنشاء توليفة جديدة. زر ⊞ أعلى الصفحة يضيف مقاسات وألواناً جديدة دفعة واحدة.',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
      ]),
    );
  }

  Widget _legend(Color c, String t) => Padding(
        padding: const EdgeInsetsDirectional.only(end: 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 14, height: 14, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 4),
          Text(t, style: const TextStyle(fontSize: 12)),
        ]),
      );

  Widget _kv(BuildContext context, String k, String v, {Color? color}) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(k, style: Theme.of(context).textTheme.bodySmall),
        Text(v, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
      ]);
}

void _cellSheet(BuildContext context, ProductStock v) {
  showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v.product.displayName, style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('المخزون: ${qtyFmt(v.stock)} • السعر: ${money(v.product.salePrice)}${v.product.barcode == null ? '' : ' • ${v.product.barcode}'}'),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                if (canWrite(context)) showBatchDialog(context, v.product.id);
              },
              icon: const Icon(Icons.add),
              label: const Text('إضافة كمية'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                if (canWrite(context)) Navigator.push(context, MaterialPageRoute(builder: (_) => ProductFormPage(product: v.product)));
              },
              icon: const Icon(Icons.edit_outlined),
              label: const Text('تعديل الصنف'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProductDetailPage(productId: v.product.id)));
              },
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('التفاصيل والدفعات'),
            ),
          ]),
        ]),
      ),
    ),
  );
}

/// إنشاء توليفة ناقصة (مقاس ولون) بنسخ بيانات الموديل، مع كمية ابتدائية اختيارية.
Future<void> _createCell(BuildContext context, ModelGroup g, String size, String color) async {
  final qty = TextEditingController();
  final cfg = context.appRead.cfg;
  final repo = context.repoRead;
  final label = [g.name, if (size.isNotEmpty) size, if (color.isNotEmpty) color].join(' - ');
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('إنشاء «$label»؟'),
      content: TextField(controller: qty, keyboardType: cfg.qtyKeyboard, decoration: const InputDecoration(labelText: 'الكمية الابتدائية (اختياري)', border: OutlineInputBorder())),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنشاء'))],
    ),
  );
  if (go != true) return;
  await repo.extendModel(base: g.variants.first.product, sizes: [size], colors: [color], initialQty: cfg.readQty(qty.text) ?? 0);
}

/// إضافة مقاسات وألوان جديدة: (المقاسات الجديدة × كل الألوان) + (المقاسات الموجودة × الألوان الجديدة).
Future<void> _addDialog(BuildContext context, ModelGroup g) async {
  final cfg = context.appRead.cfg;
  final repo = context.repoRead;
  final existingSizes = g.sizes.toSet();
  final existingColors = g.colors.toSet();
  final newSizes = <String>{};
  final newColors = <String>{};
  final extraSizes = TextEditingController();
  final extraColors = TextEditingController();
  final qty = TextEditingController();
  List<String> split(String s) => s.split(RegExp(r'[,،;\n]')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
      Widget chips(List<String> presets, Set<String> exist, Set<String> sel) => Wrap(spacing: 6, children: [
            for (final p in presets.where((p) => !exist.contains(p)))
              FilterChip(label: Text(p), selected: sel.contains(p), onSelected: (v) => setS(() => v ? sel.add(p) : sel.remove(p))),
          ]);
      return AlertDialog(
        title: const Text('إضافة مقاسات وألوان'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final grp in cfg.type.sizeGroups) ...[
              Text(grp.$1, style: Theme.of(ctx).textTheme.labelLarge),
              chips(grp.$2, existingSizes, newSizes),
            ],
            TextField(controller: extraSizes, decoration: const InputDecoration(labelText: 'مقاسات أخرى (افصل بفاصلة)')),
            const SizedBox(height: 8),
            Text('الألوان', style: Theme.of(ctx).textTheme.labelLarge),
            chips(cfg.type.colorPresets, existingColors, newColors),
            TextField(controller: extraColors, decoration: const InputDecoration(labelText: 'ألوان أخرى (افصل بفاصلة)')),
            const SizedBox(height: 8),
            TextField(controller: qty, keyboardType: cfg.qtyKeyboard, decoration: const InputDecoration(labelText: 'الكمية الابتدائية لكل توليفة (اختياري)')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إضافة'))],
      );
    }),
  );
  if (ok != true) return;
  final addSizes = {...newSizes, ...split(extraSizes.text)}.where((s) => !existingSizes.contains(s)).toList();
  final addColors = {...newColors, ...split(extraColors.text)}.where((c) => !existingColors.contains(c)).toList();
  if (addSizes.isEmpty && addColors.isEmpty) return;
  final base = g.variants.first.product;
  final q = cfg.readQty(qty.text) ?? 0;
  if (addSizes.isNotEmpty) {
    await repo.extendModel(base: base, sizes: addSizes, colors: [...existingColors, ...addColors], initialQty: q);
  }
  if (addColors.isNotEmpty) {
    await repo.extendModel(base: base, sizes: existingSizes.toList(), colors: addColors, initialQty: q);
  }
}
