import '../data/repository.dart';
import 'format.dart';

const _letterOrder = ['XXXS', 'XXS', 'XS', 'S', 'M', 'L', 'XL', 'XXL', '2XL', 'XXXL', '3XL', '4XL', '5XL'];

/// ترتيب المقاسات: الحروف (XS…5XL) أولاً، ثم الأرقام تصاعدياً (36، 37، 2، 4 …)، ثم أي نص آخر أبجدياً.
int compareSizes(String a, String b) {
  int rank(String s) {
    final t = normalizeDigits(s).trim().toUpperCase();
    final li = _letterOrder.indexOf(t);
    if (li >= 0) return li;
    final n = double.tryParse(t);
    if (n != null) return 1000 + (n * 10).round();
    return 100000;
  }

  final ra = rank(a), rb = rank(b);
  if (ra != rb) return ra.compareTo(rb);
  return a.compareTo(b);
}

List<String> sortedSizes(Iterable<String> sizes) => sizes.toSet().toList()..sort(compareSizes);

/// موديل: كل التوليفات (مقاس × لون) التي تحمل الاسم والماركة نفسيهما.
class ModelGroup {
  final String name, brand;
  final List<ProductStock> variants;
  const ModelGroup(this.name, this.brand, this.variants);

  String get key => '${normKey(name)}|${normKey(brand)}';
  double get totalStock => q3(variants.fold<double>(0, (a, v) => a + v.stock));
  int get outCount => variants.where((v) => v.stock <= 0).length;
  int get lowCount => variants.where((v) => v.stock > 0 && v.low).length;
  String get category => variants.map((v) => v.product.category).firstWhere((c) => c.isNotEmpty, orElse: () => '');
  String get season => variants.map((v) => v.product.season).firstWhere((c) => c.isNotEmpty, orElse: () => '');

  /// المقاسات والألوان الموجودة (مرتبة)، ومفتاح الخلية «مقاس|لون».
  List<String> get sizes => sortedSizes(variants.map((v) => v.product.size));
  List<String> get colors => (variants.map((v) => v.product.color).toSet().toList()..sort());
  static String cell(String size, String color) => '${normKey(size)}|${normKey(color)}';
}

/// يجمع الأصناف في موديلات (الاسم + الماركة)، مرتبة بالاسم.
List<ModelGroup> groupModels(Iterable<ProductStock> items) {
  final map = <String, List<ProductStock>>{};
  final names = <String, (String, String)>{};
  for (final it in items) {
    final k = '${normKey(it.product.name)}|${normKey(it.product.brand)}';
    map.putIfAbsent(k, () => []).add(it);
    names.putIfAbsent(k, () => (it.product.name.trim(), it.product.brand.trim()));
  }
  final out = [for (final e in map.entries) ModelGroup(names[e.key]!.$1, names[e.key]!.$2, e.value)];
  out.sort((a, b) => a.name.compareTo(b.name));
  return out;
}
