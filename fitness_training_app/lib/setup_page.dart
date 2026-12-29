import 'package:material_ui/material_ui.dart';

import 'database.dart';
import 'training_store.dart';
import 'ui_common.dart';

enum SetupKind {
  workout('新建训练'),
  part('添加训练部位'),
  exercise('添加动作'),
  weight('添加动作重量类型'),
  group('添加组类型'),
  template('添加训练模板');

  const SetupKind(this.title);
  final String title;
}

class SetupPage extends StatefulWidget {
  const SetupPage({
    super.key,
    required this.store,
    required this.kind,
    this.workoutId,
  });
  final TrainingStore store;
  final SetupKind kind;
  final String? workoutId;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  final name = TextEditingController();
  final label = TextEditingController();
  final formula = TextEditingController(text: '填写重量');
  final count = TextEditingController(text: '1');
  late final Future<({List<RowData> parts, List<RowData>? existing})> initial;
  Future<(List<RowData>, List<RowData>)>? sources;
  String? part;
  String? originalPart;
  var source = 'manual';
  var date = DateTime.now();
  String? timedDate;
  var compound = false;
  var saving = false;

  bool get isWorkout => widget.kind == SetupKind.workout;
  bool get needsPart =>
      isWorkout ||
      widget.kind == SetupKind.template ||
      widget.kind == SetupKind.exercise;
  bool get editing => widget.workoutId != null;

  @override
  void initState() {
    super.initState();
    initial = load();
  }

  Future<({List<RowData> parts, List<RowData>? existing})> load() async {
    final parts = await widget.store.parts();
    final existing = switch (widget.kind) {
      SetupKind.part => parts,
      SetupKind.exercise => await widget.store.exercises(),
      SetupKind.group => await widget.store.types(),
      _ => null,
    };
    if (editing) {
      final workout = await widget.store.session(
        TrainingMode.workout,
        widget.workoutId!,
      );
      if (!mounted) return (parts: parts, existing: existing);
      part = originalPart = workout.str('body_part_id');
      date = DateTime.parse(workout.str('training_date'));
      if (workout['started_at'] != null) timedDate = localDate(date);
      name.text = workout.str('title');
      source = 'keep';
      sources = getSources(part!);
    }
    return (parts: parts, existing: existing);
  }

  Future<(List<RowData>, List<RowData>)> getSources(String id) async =>
      (await widget.store.templates(id), await widget.store.history(id));

  @override
  void dispose() {
    name.dispose();
    label.dispose();
    formula.dispose();
    count.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      if (needsPart && part == null) throw const FormatException('请选择训练部位');
      String? id;
      final store = widget.store;
      switch (widget.kind) {
        case SetupKind.workout:
          final key = source.split(':');
          final mode = switch (key.first) {
            'template' => TrainingMode.template,
            'workout' => TrainingMode.workout,
            _ => null,
          };
          final sourceId = key.length == 2 ? key[1] : null;
          if (editing) {
            id = widget.workoutId!;
            if (timedDate != null && timedDate != localDate(date)) {
              if (!mounted ||
                  !await confirmAction(
                    context,
                    '改为手动补录？',
                    '修改训练日期会取消本场自动计时。训练内容保留，完成时可手动填写时长。',
                    action: '修改日期',
                  )) {
                return;
              }
            }
            final replace = source != 'keep';
            if (replace &&
                (await store.cards(TrainingMode.workout, id)).isNotEmpty) {
              if (!mounted ||
                  !await confirmAction(
                    context,
                    '替换当前训练内容？',
                    '现有动作、录入成绩和心得将被移除。',
                    action: '替换',
                  )) {
                return;
              }
            }
            await store.reviseWorkout(
              id,
              part!,
              name.text,
              localDate(date),
              replace: replace,
              sourceMode: mode,
              sourceId: sourceId,
            );
          } else {
            id = await store.createWorkout(
              part!,
              name.text,
              localDate(date),
              sourceMode: mode,
              sourceId: sourceId,
            );
          }
        case SetupKind.template:
          id = await store.createTemplate(part!, name.text);
        case SetupKind.part:
          await store.addPart(name.text);
        case SetupKind.exercise:
          await store.addExercise(part!, name.text);
        case SetupKind.weight:
          await store.addWeight(name.text, label.text, formula.text);
        case SetupKind.group:
          await store.addType(
            name.text,
            int.tryParse(count.text) ?? 0,
            compound,
          );
      }
      if (mounted) Navigator.pop(context, id ?? 'saved');
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget existingList(
    BuildContext context,
    List<RowData> rows,
    List<RowData> parts,
  ) {
    final partNames = {
      for (final part in parts) part.str('id'): part.str('name'),
    };
    final title = switch (widget.kind) {
      SetupKind.part => '已有训练部位',
      SetupKind.exercise => '已有动作',
      _ => '已有组类型',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('暂无数据'),
          )
        else
          for (final row in rows)
            Card(
              child: ListTile(
                title: Text(row.str('name')),
                subtitle: switch (widget.kind) {
                  SetupKind.exercise => Text(
                    partNames[row.str('body_part_id')] ?? '部位未记录',
                  ),
                  SetupKind.group => Text(
                    "${row.number('pair_count')} 对${row.flag('assign_exercise_per_slot') ? ' · 复合组' : ''}",
                  ),
                  _ => null,
                },
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(editing ? '调整训练' : widget.kind.title)),
    body: AsyncContent(
      initial,
      (data) => SafeArea(
        child: AbsorbPointer(
          absorbing: saving,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (isWorkout) ...[
                OutlinedButton.icon(
                  onPressed: () async {
                    final today = DateTime.now();
                    final chosen = await showDatePicker(
                      context: context,
                      firstDate: DateTime(1900),
                      lastDate: DateTime(today.year + 2, 12, 31),
                      initialDate: date,
                    );
                    if (mounted && chosen != null) {
                      setState(() => date = chosen);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(localDate(date)),
                ),
                if (!editing && localDate(date) != localDate(DateTime.now()))
                  const Text('非当天训练不自动计时，完成时可手动填写时长。'),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: isWorkout ? '训练标题（选填）' : '名称',
                ),
              ),
              if (needsPart) ...[
                const SizedBox(height: 16),
                ChoiceField(
                  label: '训练部位',
                  value: part,
                  items: namedItems(data.parts),
                  onChanged: (value) {
                    setState(() {
                      part = value;
                      source = editing && part == originalPart
                          ? 'keep'
                          : 'manual';
                      sources = isWorkout && value != null
                          ? getSources(value)
                          : null;
                    });
                  },
                ),
              ],
              if (isWorkout && sources != null) ...[
                const SizedBox(height: 16),
                AsyncContent(
                  sources!,
                  (data) => ChoiceField(
                    label: '训练来源',
                    value: source,
                    items: [
                      if (editing && part == originalPart)
                        menuItem('keep', '保留当前训练内容'),
                      menuItem('manual', '从空白开始'),
                      for (final template in data.$1)
                        menuItem(
                          'template:${template.str('id')}',
                          '模板 · ${template.str('name')}',
                        ),
                      for (final (index, session) in data.$2.indexed)
                        menuItem(
                          'workout:${session.str('id')}',
                          '${index == 0 ? '上一次训练' : '历史训练'} · ${session.str('title')} · ${session.optionalText('training_date') ?? '日期缺失'}',
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => source = value ?? 'manual'),
                  ),
                ),
              ],
              if (widget.kind == SetupKind.weight) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: label,
                  decoration: const InputDecoration(labelText: '重量输入标签'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: formula,
                  decoration: const InputDecoration(
                    labelText: '总重公式',
                    helperText: '用「填写重量」表示输入值，单位 kg',
                  ),
                ),
              ],
              if (widget.kind == SetupKind.group) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: count,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '重量与次数的对数'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('每对可选择不同动作'),
                  value: compound,
                  onChanged: (value) => setState(() => compound = value),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: saving ? null : save,
                child: Text(
                  saving ? '正在保存…' : (isWorkout && !editing ? '开始训练' : '保存'),
                ),
              ),
              if (data.existing case final rows?) ...[
                const SizedBox(height: 24),
                existingList(context, rows, data.parts),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
