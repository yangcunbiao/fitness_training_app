import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'database.dart';
import 'formula.dart';
import 'report.dart';
import 'training_store.dart';
import 'ui_common.dart';
import 'workout_time.dart';

typedef DetailData = ({
  RowData card,
  List<RowData> actions,
  List<RowData> weights,
  List<RowData> types,
  List<TrainingGroup> groups,
  RowData? last,
  List<TrainingGroup> previous,
});

class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.store,
    required this.mode,
    required this.card,
    required this.part,
    required this.parentId,
    this.startedAt,
  });
  final TrainingStore store;
  final TrainingMode mode;
  final RowData card;
  final String part, parentId;
  final DateTime? startedAt;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  late Future<DetailData> data;
  Future<void> queued = Future.value();
  final saveErrors = <(String, int), Object>{};
  bool busy = false;
  final pending = <String>{};
  final input = <(String, int), (String, String)>{};
  final focus = <(String, int, bool), FocusNode>{};
  final inputOrder = <(String, int, bool)>[];

  TrainingStore get store => widget.store;
  TrainingMode get mode => widget.mode;
  String get cardId => widget.card.str('id');

  @override
  void initState() {
    super.initState();
    data = load();
  }

  @override
  void dispose() {
    for (final node in focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  Future<DetailData> load() async {
    final card = (await store.cards(
      mode,
      widget.parentId,
    )).singleWhere((row) => row.str('id') == cardId);
    final last = mode.isWorkout
        ? await store.lastAction(
            widget.parentId,
            widget.part,
            card.str('exercise_id'),
          )
        : null;
    return (
      card: card,
      actions: await store.exercises(widget.part),
      weights: await store.weights(),
      types: await store.types(),
      groups: await store.groups(mode, cardId),
      last: last,
      previous: last == null
          ? <TrainingGroup>[]
          : await store.groups(mode, last.str('id')),
    );
  }

  Future<void> mutate(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await queued;
      if (saveErrors.values.firstOrNull case final error?) throw error;
      await action();
      final updated = await load();
      if (mounted) {
        setState(() {
          pending.clear();
          data = Future.value(updated);
        });
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int? weightGrams(String value) {
    final number = double.tryParse(value);
    return number == null ? null : (number * 1000).round();
  }

  void editInput(String group, RowData slot, bool isWeight, String value) {
    final no = slot.number('slot_no');
    final existing =
        input[(group, no)] ??
        (
          displayWeight(slot.optionalInt('input_weight_g')),
          slot['reps']?.toString() ?? '',
        );
    final next = isWeight ? (value, existing.$2) : (existing.$1, value);
    final recordedAt = DateTime.now();
    input[(group, no)] = next;
    setState(() => pending.add(group));
    queued = queued.then((_) async {
      try {
        await store.saveEntry(
          group,
          no,
          weight: weightGrams(next.$1),
          reps: int.tryParse(next.$2),
          recordedAt: recordedAt,
        );
        saveErrors.remove((group, no));
      } catch (error) {
        saveErrors[(group, no)] = error;
        if (mounted) showError(context, error);
      }
    });
  }

  void nextInput((String, int, bool) key) {
    final index = inputOrder.indexOf(key);
    if (index >= 0 && index + 1 < inputOrder.length) {
      focus[inputOrder[index + 1]]?.requestFocus();
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  Future<void> changeType(TrainingGroup entry, RowData type) async {
    final count = type.number('pair_count');
    if (mode.isWorkout &&
        entry.slots.any((row) {
          final number = row.number('slot_no');
          final edited = input[(entry.group.str('id'), number)];
          return number > count &&
              (edited == null
                  ? (row['input_weight_g'] != null || row['reps'] != null)
                  : edited.$1.isNotEmpty || edited.$2.isNotEmpty);
        })) {
      if (!await confirmAction(
        context,
        '减少输入对数？',
        '超出新对数的重量和次数会被删除。',
        action: '更换组型',
      )) {
        return;
      }
    }
    final id = entry.group.str('id');
    await store.changeType(mode, id, type.str('id'));
    input.removeWhere((key, _) => key.$1 == id && key.$2 > count);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('动作详情'),
        actions: [
          if (widget.startedAt case final start?)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: WorkoutTimer(start),
            ),
        ],
      ),
      body: AsyncContent(data, (value) {
        inputOrder.clear();
        if (mode.isWorkout) {
          for (final item in value.groups) {
            for (final slot in item.slots) {
              for (final isWeight in [true, false]) {
                final key = (
                  item.group.str('id'),
                  slot.number('slot_no'),
                  isWeight,
                );
                inputOrder.add(key);
                focus.putIfAbsent(key, FocusNode.new);
              }
            }
          }
        }
        final card = value.card;
        return AbsorbPointer(
          absorbing: busy,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ChoiceField(
                  label: '动作',
                  value: card.str('exercise_id'),
                  items: namedItems(value.actions),
                  onChanged: (id) {
                    if (id != null) {
                      mutate(
                        () => store.changeCard(mode, cardId, exerciseId: id),
                      );
                    }
                  },
                ),
                const SizedBox(height: 12),
                ChoiceField(
                  label: '重量类型',
                  value: card.str('weight_type_id'),
                  items: namedItems(value.weights),
                  onChanged: (id) {
                    if (id != null) {
                      mutate(
                        () => store.changeCard(mode, cardId, weightId: id),
                      );
                    }
                  },
                ),
                if (mode.isWorkout) ...[
                  const SizedBox(height: 8),
                  Text(card.str('weight_formula_snapshot')),
                  if (value.last != null) historyCard(value),
                ],
                const SizedBox(height: 12),
                for (final entry in value.groups) groupCard(value, entry),
                OutlinedButton.icon(
                  onPressed: () => mutate(() => store.addGroup(mode, cardId)),
                  icon: const Icon(Icons.add),
                  label: const Text('添加一组'),
                ),
              ],
            ),
          ),
        );
      }),
      bottomNavigationBar: mode.isWorkout
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: busy
                            ? null
                            : () async {
                                await queued;
                                if (context.mounted) {
                                  if (saveErrors.values.firstOrNull
                                      case final error?) {
                                    showError(context, error);
                                  } else {
                                    Navigator.pop(context);
                                  }
                                }
                              },
                        child: const Text('返回动作列表'),
                      ),
                    ),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: busy
                            ? null
                            : () {
                                final current = inputOrder
                                    .where(
                                      (key) => focus[key]?.hasFocus ?? false,
                                    )
                                    .firstOrNull;
                                if (current != null) {
                                  nextInput(current);
                                } else if (inputOrder.isNotEmpty) {
                                  focus[inputOrder.first]?.requestFocus();
                                }
                              },
                        child: const Text('下一项'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    ),
  );

  Widget historyCard(DetailData value) {
    final card = value.last!;
    final rows = <String>[];
    for (final item in value.previous) {
      final status = item.group.str('status');
      final segments = [
        for (final row in item.slots)
          if (row['input_weight_g'] != null ||
              row['reps'] != null ||
              row.str('note').isNotEmpty)
            '${row.str('exercise_name_snapshot')} ${row['input_weight_g'] == null ? '—' : '${displayWeight(row.optionalInt('input_weight_g'))} kg'}'
                ' × ${row['reps'] ?? '—'}${row.str('note').isEmpty ? '' : '（${row.str('note')}）'}',
      ];
      if (segments.isNotEmpty) {
        rows.add(
          '第 ${item.group.number('set_no')} 组${status == 'pending' ? '（待确认）' : ''}  ${segments.join(' / ')}',
        );
      }
    }
    return Card(
      child: ExpansionTile(
        title: const Text('上次成绩与心得'),
        subtitle: Text(
          '${card.str('title')} · ${card.optionalText('training_date') ?? '日期缺失'}',
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                [
                  '重量类型：${card.str('weight_type_name_snapshot')}',
                  ...rows,
                  if (card.str('reflection').isNotEmpty)
                    '心得：${card.str('reflection')}',
                  if (card.str('import_note').isNotEmpty)
                    '历史备注：${card.str('import_note')}',
                ].join('\n'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget groupCard(DetailData value, TrainingGroup entry) {
    final group = entry.group;
    final id = group.str('id');
    final compound = group.flag('assign_exercise_per_slot');
    final confirmed =
        mode.isWorkout &&
        !pending.contains(id) &&
        group.str('status') == 'confirmed';
    return Card(
      key: ValueKey(id),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '第 ${group.number('set_no')} 组',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (mode.isWorkout)
                  Chip(label: Text(confirmed ? '已确认' : '待确认')),
                IconButton(
                  tooltip: '删除该组',
                  onPressed: () => mutate(() async {
                    if (mode.isWorkout &&
                        entry.slots.any(
                          (row) =>
                              row['reps'] != null ||
                              row['input_weight_g'] != null ||
                              input.containsKey((id, row.number('slot_no'))),
                        )) {
                      if (!await confirmAction(
                        context,
                        '删除该组？',
                        '该组录入的重量和次数会被删除。',
                        action: '删除',
                      )) {
                        return;
                      }
                    }
                    await store.deleteGroup(mode, id);
                    input.removeWhere((key, _) => key.$1 == id);
                  }),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ChoiceField(
              label: '组类型',
              value: group.str('set_type_id'),
              items: namedItems(value.types),
              onChanged: (type) {
                if (type != null && type != group.str('set_type_id')) {
                  mutate(
                    () => changeType(
                      entry,
                      value.types.singleWhere((row) => row.str('id') == type),
                    ),
                  );
                }
              },
            ),
            for (final slot in entry.slots) ...[
              const SizedBox(height: 12),
              if (compound)
                ChoiceField(
                  label: '第 ${slot.number('slot_no')} 对动作',
                  value: slot.str('exercise_id'),
                  items: namedItems(value.actions),
                  onChanged: (action) {
                    if (action != null && action != slot.str('exercise_id')) {
                      mutate(
                        () => store.changeSlotAction(
                          mode,
                          id,
                          slot.number('slot_no'),
                          action,
                        ),
                      );
                    }
                  },
                )
              else if (entry.slots.length > 1)
                Text('第 ${slot.number('slot_no')} 段'),
              if (mode.isWorkout) ...[
                const SizedBox(height: 6),
                pairInputs(id, value.card, slot),
              ],
            ],
            if (mode.isWorkout && !confirmed) ...[
              const SizedBox(height: 10),
              FilledButton.tonal(
                onPressed: () => mutate(() => store.confirmGroup(id)),
                child: const Text('确认本组'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget pairInputs(String group, RowData card, RowData slot) {
    final no = slot.number('slot_no');
    final values =
        input[(group, no)] ??
        (
          displayWeight(slot.optionalInt('input_weight_g')),
          slot['reps']?.toString() ?? '',
        );
    final scope = slot.str('weight_scope_status');
    String? preview;
    if (scope == '待确认') {
      preview = '重量口径待确认';
    } else if (scope == '自重') {
      preview = '按次数统计';
    } else if (weightGrams(values.$1) != null) {
      try {
        final total = weightInKg(
          card.str('weight_formula_snapshot'),
          (weightGrams(values.$1) ?? 0) / 1000,
        );
        preview = '换算总重 ${displayWeight((total * 1000).round())} kg';
      } on FormatException catch (error) {
        preview = error.message;
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (final isWeight in [true, false]) ...[
              if (!isWeight) const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  key: ValueKey((group, no, isWeight)),
                  initialValue: isWeight ? values.$1 : values.$2,
                  focusNode: focus[(group, no, isWeight)],
                  decoration: InputDecoration(
                    labelText: isWeight
                        ? card.str('weight_input_label_snapshot')
                        : '次数',
                    suffixText: isWeight ? 'kg' : '次',
                  ),
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: isWeight,
                  ),
                  inputFormatters: [
                    if (isWeight)
                      TextInputFormatter.withFunction((old, next) {
                        final normalized = next.text.replaceAll(',', '.');
                        return RegExp(
                              r'^\d{0,9}(\.\d{0,3})?$',
                            ).hasMatch(normalized)
                            ? next.copyWith(text: normalized)
                            : old;
                      })
                    else ...[
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(9),
                    ],
                  ],
                  textInputAction: inputOrder.last == (group, no, isWeight)
                      ? TextInputAction.done
                      : TextInputAction.next,
                  onEditingComplete: () => nextInput((group, no, isWeight)),
                  onChanged: (value) => editInput(group, slot, isWeight, value),
                ),
              ),
            ],
          ],
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            PopupMenuButton<String>(
              tooltip: '重量口径',
              onSelected: (selected) =>
                  mutate(() => store.changeScope(group, no, selected)),
              itemBuilder: (context) => [
                for (final item in const ['明确', '待确认', '自重', '额外负重'])
                  PopupMenuItem(
                    value: item,
                    enabled: scope != item,
                    child: Text(item),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '口径：$scope ▾',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
            if (preview != null && scope != '待确认')
              Text(preview, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ],
    );
  }
}
