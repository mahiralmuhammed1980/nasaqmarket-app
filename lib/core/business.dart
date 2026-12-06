import 'package:flutter/material.dart';

import '../data/database.dart';
import 'format.dart';

/// نوع المحل. «نسق مودا» للأزياء فقط: ملابس، أحذية، أو الاثنان معاً.
/// القيم الأخرى (سوبر ماركت...) محفوظة في الكود للتوافق ولإمكان إصدار تطبيق شقيق، ولا تظهر في الواجهة.
enum BusinessType {
  fashion('ملابس وأحذية', Icons.checkroom_outlined),
  clothes('ملابس', Icons.checkroom_outlined),
  shoes('أحذية', Icons.directions_walk_outlined),
  supermarket('سوبر ماركت / بقالية', Icons.local_grocery_store_outlined),
  electronics('كهربائيات وإلكترونيات', Icons.electrical_services_outlined),
  general('محل عام / أخرى', Icons.storefront_outlined);

  final String label;
  final IconData icon;
  const BusinessType(this.label, this.icon);

  /// الأنواع التي يختار منها المستخدم في الإعداد الأول.
  static const selectable = [fashion, clothes, shoes];

  /// أي نوع من الأزياء.
  bool get isFashion => this == fashion || this == clothes || this == shoes;

  /// المقاس/اللون لكل الأزياء.
  bool get variants => isFashion;

  /// البيع بالوزن والكميات العشرية للسوبر ماركت فقط.
  bool get decimal => this == supermarket;

  /// تتبع الصلاحية افتراضياً للمواد الغذائية فقط.
  bool get expiry => this == supermarket;

  List<String> get units => switch (this) {
        supermarket => ['قطعة', 'كغ', 'غ', 'لتر', 'علبة', 'كرتونة', 'حبة'],
        shoes => ['زوج', 'قطعة'],
        fashion => ['قطعة', 'زوج'],
        _ => ['قطعة', 'علبة', 'كرتونة', 'متر'],
      };

  String get defaultUnit => units.first;

  static const clothesSizes = ['XS', 'S', 'M', 'L', 'XL', 'XXL', '3XL'];
  static const shoeSizes = ['36', '37', '38', '39', '40', '41', '42', '43', '44', '45', '46'];

  /// مجموعات المقاسات الجاهزة للاختيار السريع: (العنوان، المقاسات).
  List<(String, List<String>)> get sizeGroups => switch (this) {
        fashion => [('مقاسات الملابس', clothesSizes), ('مقاسات الأحذية', shoeSizes)],
        clothes => [('مقاسات الملابس', clothesSizes)],
        shoes => [('مقاسات الأحذية', shoeSizes)],
        _ => const [],
      };

  List<String> get sizePresets => [for (final g in sizeGroups) ...g.$2];

  List<String> get colorPresets => isFashion
      ? ['أسود', 'أبيض', 'أزرق', 'كحلي', 'أحمر', 'عنابي', 'رمادي', 'بيج', 'بني', 'أخضر', 'وردي', 'أصفر']
      : const [];

  List<String> get categoryHints => switch (this) {
        fashion => ['رجالي', 'نسائي', 'أطفال', 'رياضي', 'أحذية', 'إكسسوارات'],
        supermarket => ['مواد غذائية', 'مشروبات', 'ألبان وأجبان', 'خضار وفواكه', 'منظفات', 'حلويات ومعجنات', 'معلبات'],
        clothes => ['رجالي', 'نسائي', 'أطفال', 'ملابس داخلية', 'إكسسوارات'],
        shoes => ['رجالي', 'نسائي', 'أطفال', 'رياضي'],
        electronics => ['أجهزة منزلية', 'هواتف', 'إكسسوارات', 'إنارة', 'كابلات'],
        general => const [],
      };

  static BusinessType? parse(String? v) {
    for (final t in values) {
      if (t.name == v) return t;
    }
    return null;
  }
}

/// المواسم: الرمز المخزَّن → الاسم المعروض. '' = غير محدد.
const kSeasons = <String, String>{
  'summer': 'صيفي',
  'winter': 'شتوي',
  'mid': 'خريفي / ربيعي',
  'all': 'دائم',
};

String seasonLabel(String code) => kSeasons[code] ?? 'غير محدد';

/// يحوّل نصاً حراً (من ملف استيراد مثلاً) إلى رمز موسم، أو '' إن لم يُعرف.
String parseSeason(String raw) {
  final t = raw.trim().toLowerCase();
  if (t.isEmpty) return '';
  if (kSeasons.containsKey(t)) return t;
  for (final e in kSeasons.entries) {
    if (e.value == raw.trim()) return e.key;
  }
  if (t.contains('صيف')) return 'summer';
  if (t.contains('شت')) return 'winter';
  if (t.contains('خريف') || t.contains('ربيع')) return 'mid';
  if (t.contains('دائم') || t.contains('كل')) return 'all';
  return '';
}

/// إعدادات المحل المحفوظة داخل قاعدة البيانات (فتدخل في النسخ الاحتياطي).
/// الميزات الثلاث تُضبط افتراضياً من النوع ويمكن تغييرها من الإعدادات.
class StoreConfig {
  final BusinessType type;
  final bool variants, decimal, expiry;
  final String currency;
  const StoreConfig({
    required this.type,
    required this.variants,
    required this.decimal,
    required this.expiry,
    this.currency = 'ل.س',
  });

  factory StoreConfig.forType(BusinessType t, {String currency = 'ل.س'}) => StoreConfig(
      type: t, variants: t.variants, decimal: t.decimal, expiry: t.expiry, currency: currency);

  StoreConfig copyWith({bool? variants, bool? decimal, bool? expiry, String? currency}) => StoreConfig(
      type: type,
      variants: variants ?? this.variants,
      decimal: decimal ?? this.decimal,
      expiry: expiry ?? this.expiry,
      currency: currency ?? this.currency);

  TextInputType get qtyKeyboard =>
      decimal ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.number;

  /// تحقق من إدخال كمية: موجبة، وصحيحة فقط إن كانت الكميات العشرية معطّلة.
  String? validateQty(String? v, {bool allowZero = false}) {
    final q = readQty(v);
    if (q == null) return decimal ? 'أدخل كمية صحيحة' : 'أدخل عدداً صحيحاً';
    if (q < 0 || (!allowZero && q == 0)) return 'الكمية غير صالحة';
    return null;
  }

  /// يقرأ كمية حسب الإعداد: بلا كسور إن كانت العشرية معطّلة (null عند الكسر).
  double? readQty(String? v) {
    final q = parseQty(v);
    if (q == null) return null;
    if (!decimal && q != q.roundToDouble()) return null;
    return q;
  }

  static const _kType = 'business_type';

  static Future<StoreConfig?> load(AppDatabase db) async {
    final saved = BusinessType.parse(await db.getSetting(_kType));
    if (saved == null) return null;
    // التطبيق للأزياء فقط: أي نوع قديم (سوبر ماركت...) يُعامل كـ «ملابس وأحذية».
    final t = saved.isFashion ? saved : BusinessType.fashion;
    return StoreConfig(
      type: t,
      variants: true,
      decimal: false,
      expiry: false,
      currency: await db.getSetting('currency') ?? 'ل.س',
    );
  }

  Future<void> save(AppDatabase db) async {
    await db.setSetting(_kType, type.name);
    await db.setSetting('feat_variants', variants ? '1' : '0');
    await db.setSetting('feat_decimal', decimal ? '1' : '0');
    await db.setSetting('feat_expiry', expiry ? '1' : '0');
    await db.setSetting('currency', currency);
  }
}
