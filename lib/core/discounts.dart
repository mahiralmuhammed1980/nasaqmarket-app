import 'dart:convert';

import '../data/database.dart';
import 'business.dart';
import 'format.dart';

/// أنواع الحملة.
const kDiscountKinds = <String, String>{
  'percent': 'نسبة مئوية %',
  'amount': 'مبلغ ثابت للقطعة',
  'none': 'استثناء (بلا تخفيض)',
};

/// نطاقات الحملة، وترتيب الأخصية: الأعلى رقماً يغلب الأدنى.
/// «كل المحل 10% وزارا 30%» تعني أن زارا 30% وبقية المحل 10% (لا يتراكمان).
const kScopeTypes = <String, String>{
  'all': 'كل المحل',
  'season': 'موسم',
  'category': 'تصنيف',
  'brand': 'ماركة',
  'products': 'أصناف محددة',
};
const _specificity = {'all': 0, 'season': 1, 'category': 2, 'brand': 3, 'products': 4};

List<String> decodeScope(String json) {
  try {
    return [for (final v in jsonDecode(json) as List) '$v'];
  } catch (_) {
    return const [];
  }
}

String encodeScope(Iterable<String> values) => jsonEncode(values.toList());

/// مفتاح مطابقة اسم الموديل (يتجاهل الحالة والتشكيل والمسافات الزائدة).
String modelKey(String name) => normKey(name);

/// هل الحملة سارية في [now]؟ (مفعّلة وضمن فترتها؛ تاريخ النهاية يشمل يومه كاملاً).
bool campaignIsLive(DiscountCampaign c, DateTime now) {
  if (!c.active) return false;
  if (c.startsAt != null) {
    final s = DateTime(c.startsAt!.year, c.startsAt!.month, c.startsAt!.day);
    if (now.isBefore(s)) return false;
  }
  if (c.endsAt != null) {
    final e = DateTime(c.endsAt!.year, c.endsAt!.month, c.endsAt!.day + 1);
    if (!now.isBefore(e)) return false;
  }
  return true;
}

/// حالة الحملة للعرض: live | upcoming | ended | paused.
String campaignStatus(DiscountCampaign c, DateTime now) {
  if (!c.active) return 'paused';
  if (c.startsAt != null && now.isBefore(DateTime(c.startsAt!.year, c.startsAt!.month, c.startsAt!.day))) return 'upcoming';
  if (c.endsAt != null && !now.isBefore(DateTime(c.endsAt!.year, c.endsAt!.month, c.endsAt!.day + 1))) return 'ended';
  return 'live';
}

String campaignStatusLabel(String s) => switch (s) {
      'live' => 'جارية',
      'upcoming' => 'قادمة',
      'ended' => 'منتهية',
      _ => 'موقوفة',
    };

/// هل يقع [p] ضمن نطاق الحملة؟
bool campaignMatches(DiscountCampaign c, Product p) {
  final v = decodeScope(c.scopeValues);
  switch (c.scopeType) {
    case 'all':
      return true;
    case 'category':
      return p.category.isNotEmpty && v.contains(p.category);
    case 'brand':
      return p.brand.isNotEmpty && v.contains(p.brand);
    case 'season':
      return p.season.isNotEmpty && v.contains(p.season);
    case 'products':
      final k = modelKey(p.name);
      return v.any((x) => modelKey(x) == k);
    default:
      return false;
  }
}

/// السعر بعد تطبيق الحملة على [price] (لا يقل عن صفر، والتقريب لأقرب وحدة).
int priceAfter(DiscountCampaign c, int price) {
  switch (c.kind) {
    case 'percent':
      final pct = c.value.clamp(0, 100);
      return (price * (100 - pct) / 100).round();
    case 'amount':
      final r = price - c.value;
      return r < 0 ? 0 : r;
    default:
      return price;
  }
}

class AppliedDiscount {
  final DiscountCampaign campaign;
  final int listPrice, netPrice;
  const AppliedDiscount(this.campaign, this.listPrice, this.netPrice);
  int get saving => listPrice - netPrice;

  /// نص مختصر للفاتورة: «تخفيضات الشتاء (30%)».
  String get label => '${campaign.name} (${discountValueText(campaign)})';
}

String discountValueText(DiscountCampaign c) => switch (c.kind) {
      'percent' => '${c.value}%',
      'amount' => money(c.value),
      _ => 'استثناء',
    };

/// أفضل حملة تنطبق على [p]: الأخص نطاقاً أولاً، وعند التساوي الأكبر تخفيضاً، ثم الأحدث.
/// تعيد null إن لم تنطبق حملة، أو كانت الأفضل «استثناء»، أو لم تغيّر السعر.
AppliedDiscount? resolveDiscount(Product p, Iterable<DiscountCampaign> campaigns, DateTime now) {
  final list = p.salePrice;
  DiscountCampaign? best;
  int bestSpec = -1, bestSaving = -1;
  for (final c in campaigns) {
    if (!campaignIsLive(c, now) || !campaignMatches(c, p)) continue;
    final spec = _specificity[c.scopeType] ?? 0;
    final saving = list - priceAfter(c, list);
    final better = spec > bestSpec ||
        (spec == bestSpec && (saving > bestSaving || (saving == bestSaving && best != null && c.id > best.id)));
    if (better) {
      best = c;
      bestSpec = spec;
      bestSaving = saving;
    }
  }
  if (best == null || best.kind == 'none') return null;
  final net = priceAfter(best, list);
  if (net >= list) return null;
  return AppliedDiscount(best, list, net);
}

/// وصف نطاق الحملة للعرض.
String scopeSummary(DiscountCampaign c) {
  final v = decodeScope(c.scopeValues);
  if (c.scopeType == 'all') return 'كل المحل';
  final names = c.scopeType == 'season' ? [for (final x in v) seasonLabel(x)] : v;
  final head = kScopeTypes[c.scopeType] ?? c.scopeType;
  final shown = names.take(3).join('، ');
  return '$head: $shown${names.length > 3 ? ' و${names.length - 3} أخرى' : ''}';
}

/// أثر الحملة على الأصناف: كم صنفاً تشمل وكم منها يصير سعره أقل من التكلفة (للتنبيه).
class DiscountImpact {
  final int affected, belowCost;
  const DiscountImpact(this.affected, this.belowCost);
}

DiscountImpact discountImpact(DiscountCampaign c, Iterable<Product> products) {
  var a = 0, b = 0;
  for (final p in products) {
    if (!campaignMatches(c, p)) continue;
    a++;
    if (c.kind != 'none' && p.costPrice > 0 && priceAfter(c, p.salePrice) < p.costPrice) b++;
  }
  return DiscountImpact(a, b);
}
