import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/business.dart';
import '../core/discounts.dart';
import '../core/format.dart';
import '../data/database.dart';
import 'common.dart';

/// حملات التخفيض: كل المحل، أو تصنيف، أو ماركة، أو موسم، أو أصناف محددة.
/// الأخص يغلب الأعم: «كل المحل 10%» و«زارا 30%» تعني زارا 30% والباقي 10%.
class DiscountsScreen extends StatelessWidget {
  const DiscountsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final now = context.app.effectiveNow;
    return Scaffold(
      appBar: AppBar(title: const Text('التخفيضات')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => canWrite(context) ? Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscountFormPage())) : null,
        icon: const Icon(Icons.add),
        label: const Text('حملة جديدة'),
      ),
      body: StreamBuilder<List<DiscountCampaign>>(
        stream: context.repo.watchCampaigns(),
        builder: (ctx, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final list = snap.data!;
          return Centered(
            maxWidth: 720,
            child: ListView(padding: const EdgeInsets.only(bottom: 96), children: [
              Card(
                margin: const EdgeInsets.all(12),
                color: Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: .5),
                child: const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('الأخص يغلب الأعم: أصناف محددة ← ماركة ← تصنيف ← موسم ← كل المحل. '
                      'فإن كان «كل المحل 10%» و«زارا 30%» فزارا 30% وبقية المحل 10% (لا يتراكمان). '
                      'ولإلغاء التخفيض عن ماركة أو صنف أضف حملة من نوع «استثناء». يُطبَّق التخفيض تلقائياً في الفاتورة ويمكن تعديله يدوياً.'),
                ),
              ),
              if (list.isEmpty) const Padding(padding: EdgeInsets.all(32), child: EmptyState(Icons.local_offer_outlined, 'لا توجد حملات بعد.\nأضف «تخفيضات الشتاء» مثلاً.')),
              for (final c in list) _tile(context, c, now),
            ]),
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, DiscountCampaign c, DateTime now) {
    final st = campaignStatus(c, now);
    final color = switch (st) {
      'live' => Colors.green.shade700,
      'upcoming' => Colors.blue.shade700,
      'ended' => Colors.grey,
      _ => Colors.orange.shade800,
    };
    final dates = [if (c.startsAt != null) 'من ${dateFmt(c.startsAt)}', if (c.endsAt != null) 'إلى ${dateFmt(c.endsAt)}'].join(' ');
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        title: Text('${c.name} • ${discountValueText(c)}', style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(scopeSummary(c)),
          if (dates.isNotEmpty) Text(dates),
          Text(campaignStatusLabel(st), style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 12)),
        ]),
        isThreeLine: dates.isNotEmpty,
        trailing: Switch(
          value: c.active,
          onChanged: (v) async {
            if (!canWrite(context)) return;
            await context.repo.setCampaignActive(c.id, v);
          },
        ),
        onTap: () => canWrite(context) ? Navigator.push(context, MaterialPageRoute(builder: (_) => DiscountFormPage(campaign: c))) : null,
      ),
    );
  }
}

class DiscountFormPage extends StatefulWidget {
  final DiscountCampaign? campaign;
  const DiscountFormPage({super.key, this.campaign});
  @override
  State<DiscountFormPage> createState() => _DiscountFormPageState();
}

class _DiscountFormPageState extends State<DiscountFormPage> {
  final _form = GlobalKey<FormState>();
  late final name = TextEditingController(text: widget.campaign?.name);
  late final value = TextEditingController(text: widget.campaign == null || widget.campaign!.kind == 'none' ? '' : '${widget.campaign!.value}');
  late String _kind = widget.campaign?.kind ?? 'percent';
  late String _scope = widget.campaign?.scopeType ?? 'all';
  late Set<String> _values = decodeScope(widget.campaign?.scopeValues ?? '[]').toSet();
  late DateTime? _from = widget.campaign?.startsAt;
  late DateTime? _to = widget.campaign?.endsAt;
  late bool _active = widget.campaign?.active ?? true;
  List<Product> _products = [];

  @override
  void initState() {
    super.initState();
    context.repoRead.allActiveProducts().then((p) {
      if (mounted) setState(() => _products = p);
    });
  }

  DiscountCampaign _draft() => DiscountCampaign(
        id: widget.campaign?.id ?? 0,
        name: name.text.trim(),
        kind: _kind,
        value: _kind == 'none' ? 0 : (parseInt(value.text) ?? 0),
        scopeType: _scope,
        scopeValues: encodeScope(_values),
        startsAt: _from,
        endsAt: _to,
        active: _active,
        createdAt: widget.campaign?.createdAt ?? DateTime.now(),
      );

  Future<List<String>> _options() async {
    final repo = context.repoRead;
    return switch (_scope) {
      'category' => await repo.categories(),
      'brand' => await repo.brands(),
      'season' => kSeasons.keys.toList(),
      'products' => await repo.modelNames(),
      _ => <String>[],
    };
  }

  String _optionLabel(String v) => _scope == 'season' ? seasonLabel(v) : v;

  Future<void> _pickValues() async {
    final opts = await _options();
    if (!mounted) return;
    final res = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ValuesPicker(options: opts, selected: _values, label: _optionLabel, empty: switch (_scope) {
        'brand' => 'لا توجد ماركات بعد. أضف ماركة عند إنشاء الأصناف.',
        'category' => 'لا توجد تصنيفات بعد.',
        _ => 'لا توجد أصناف بعد.',
      }),
    );
    if (res != null) setState(() => _values = res);
  }

  Future<void> _pickDate(bool from) async {
    final d = await showDatePicker(
      context: context,
      initialDate: (from ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => from ? _from = d : _to = d);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_scope != 'all' && _values.isEmpty) {
      snack(context, 'اختر ${kScopeTypes[_scope]} واحداً على الأقل', error: true);
      return;
    }
    if (_from != null && _to != null && _to!.isBefore(_from!)) {
      snack(context, 'تاريخ النهاية قبل تاريخ البداية', error: true);
      return;
    }
    final repo = context.repoRead;
    final nav = Navigator.of(context);
    final d = _draft();
    await repo.saveCampaign(DiscountCampaignsCompanion(
      id: widget.campaign == null ? const Value.absent() : Value(widget.campaign!.id),
      name: Value(d.name),
      kind: Value(d.kind),
      value: Value(d.value),
      scopeType: Value(d.scopeType),
      scopeValues: Value(d.scopeValues),
      startsAt: Value(d.startsAt),
      endsAt: Value(d.endsAt),
      active: Value(d.active),
      createdAt: Value(d.createdAt),
    ));
    if (mounted) nav.pop();
  }

  Future<void> _delete() async {
    if (!await confirm(context, 'حذف الحملة؟', body: 'لا تتأثر الفواتير السابقة.', danger: true, ok: 'حذف')) return;
    if (!mounted) return;
    final nav = Navigator.of(context);
    await context.repoRead.deleteCampaign(widget.campaign!.id);
    if (mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft();
    final impact = discountImpact(draft, _products);
    return Scaffold(
      appBar: AppBar(title: Text(widget.campaign == null ? 'حملة جديدة' : 'تعديل الحملة'), actions: [
        if (widget.campaign != null) IconButton(icon: const Icon(Icons.delete_outline), onPressed: _delete),
        TextButton.icon(onPressed: _save, icon: const Icon(Icons.check), label: const Text('حفظ')),
      ]),
      body: Centered(
        maxWidth: 640,
        child: SafeArea(
          top: false,
          child: Form(
            key: _form,
            child: ListView(padding: const EdgeInsets.all(16), children: [
              formField('اسم الحملة *', name, required: true, onChanged: (_) => setState(() {})),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DropdownButtonFormField<String>(
                  initialValue: _kind,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'نوع التخفيض', border: OutlineInputBorder()),
                  items: [for (final e in kDiscountKinds.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => _kind = v ?? 'percent'),
                ),
              ),
              if (_kind != 'none')
                formField(_kind == 'percent' ? 'النسبة % *' : 'المبلغ المخصوم من سعر القطعة *', value,
                    type: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    validator: (v) {
                      final n = parseInt(v);
                      if (n == null || n <= 0) return 'أدخل رقماً أكبر من صفر';
                      if (_kind == 'percent' && n > 100) return 'النسبة لا تزيد على 100';
                      return null;
                    }),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: DropdownButtonFormField<String>(
                  initialValue: _scope,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'تُطبَّق على', border: OutlineInputBorder()),
                  items: [for (final e in kScopeTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() {
                    _scope = v ?? 'all';
                    _values = {};
                  }),
                ),
              ),
              if (_scope != 'all')
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 6),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text('${kScopeTypes[_scope]} المشمولة', style: Theme.of(context).textTheme.titleSmall)),
                        OutlinedButton.icon(onPressed: _pickValues, icon: const Icon(Icons.checklist), label: const Text('اختيار')),
                      ]),
                      if (_values.isEmpty) const Text('لم يُختر شيء بعد') else Wrap(spacing: 6, children: [for (final v in _values) Chip(label: Text(_optionLabel(v)), visualDensity: VisualDensity.compact)]),
                    ]),
                  ),
                ),
              Row(children: [
                Expanded(child: _dateTile('من تاريخ (اختياري)', _from, () => _pickDate(true), () => setState(() => _from = null))),
                const SizedBox(width: 8),
                Expanded(child: _dateTile('إلى تاريخ (اختياري)', _to, () => _pickDate(false), () => setState(() => _to = null))),
              ]),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('مفعّلة'), value: _active, onChanged: (v) => setState(() => _active = v)),
              if (_products.isNotEmpty)
                Card(
                  color: impact.belowCost > 0 ? Colors.orange.shade50 : null,
                  child: ListTile(
                    leading: Icon(impact.belowCost > 0 ? Icons.warning_amber : Icons.info_outline, color: impact.belowCost > 0 ? Colors.orange.shade800 : null),
                    title: Text('تشمل ${impact.affected} صنفاً حالياً'),
                    subtitle: impact.belowCost > 0
                        ? Text('تنبيه: ${impact.belowCost} منها سيُباع بأقل من التكلفة (يمكنك المتابعة، فهو تنبيه فقط).')
                        : null,
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _dateTile(String label, DateTime? d, VoidCallback pick, VoidCallback clear) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: InkWell(
          onTap: pick,
          child: InputDecorator(
            decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), suffixIcon: d == null ? const Icon(Icons.calendar_today, size: 18) : IconButton(icon: const Icon(Icons.close, size: 18), onPressed: clear)),
            child: Text(d == null ? '—' : dateFmt(d)),
          ),
        ),
      );
}

class _ValuesPicker extends StatefulWidget {
  final List<String> options;
  final Set<String> selected;
  final String Function(String) label;
  final String empty;
  const _ValuesPicker({required this.options, required this.selected, required this.label, required this.empty});
  @override
  State<_ValuesPicker> createState() => _ValuesPickerState();
}

class _ValuesPickerState extends State<_ValuesPicker> {
  late final Set<String> _sel = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = widget.options.where((o) => normKey(widget.label(o)).contains(normKey(_q))).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .8,
      child: Column(children: [
        if (widget.options.length > 8) SearchBox(onChanged: (v) => setState(() => _q = v), hint: 'بحث'),
        Expanded(
          child: widget.options.isEmpty
              ? EmptyState(Icons.search_off, widget.empty)
              : ListView(children: [
                  for (final o in list)
                    CheckboxListTile(
                      value: _sel.contains(o),
                      title: Text(widget.label(o)),
                      onChanged: (v) => setState(() => v == true ? _sel.add(o) : _sel.remove(o)),
                    ),
                ]),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              onPressed: () => Navigator.pop(context, _sel),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              child: Text('تم (${_sel.length})'),
            ),
          ),
        ),
      ]),
    );
  }
}
