import 'package:material_ui/material_ui.dart';

import 'database.dart';
import 'detail_page.dart';
import 'setup_page.dart';
import 'training_store.dart';
import 'ui_common.dart';
import 'workout_time.dart';

class TrainingPage extends StatefulWidget {
  const TrainingPage({
    super.key,
    required this.store,
    required this.mode,
    required this.id,
  });
  final TrainingStore store;
  final TrainingMode mode;
  final String id;

  @override
  State<TrainingPage> createState() => _TrainingPageState();
}

class _TrainingPageState extends State<TrainingPage> {
  late Future<({RowData session, List<RowData> cards})> data;
  var busy = false;

  TrainingStore get store => widget.store;
  TrainingMode get mode => widget.mode;

  @override
  void initState() {
    super.initState();
    data = load();
  }

  Future<({RowData session, List<RowData> cards})> load() async => (
    session: await store.session(mode, widget.id),
    cards: await store.cards(mode, widget.id),
  );

  Future<void> edit(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          data = load();
        });
      }
    }
  }

  Future<void> addCard(String part) async {
    final options = await store.exercises(part);
    if (!mounted) return;
    final chosen = await chooseExercise(context, options);
    if (chosen != null) await store.addCard(mode, widget.id, chosen);
  }

  Future<void> finish(RowData session, List<RowData> cards) async {
    if (cards.isEmpty) throw const FormatException('请先添加动作');
    if (mode.isWorkout) {
      final now = DateTime.now();
      final start = WorkoutTime.readTime(session, 'started_at');
      final last = start == null ? null : await store.lastEntryTime(widget.id);
      final pending = await store.pendingCount(widget.id);
      final confirmed = cards.fold<int>(
        0,
        (total, card) => total + card.number('confirmed_count'),
      );
      if (!mounted) return;
      final result = await showDialog<WorkoutSummary>(
        context: context,
        builder: (_) => WorkoutTimeDialog(
          initial: start == null
              ? const WorkoutTime()
              : WorkoutTime(start: start, end: now, source: 'auto'),
          date: session.optionalText('training_date'),
          weightForDate: store.energyWeight,
          lastEntry: last,
          summary:
              '训练部位：${session.str('part')} · 已确认 $confirmed 组'
              '${pending > 0 ? '\n还有 $pending 组待确认，保留明细但不计入成绩。' : ''}',
        ),
      );
      if (result == null || !mounted) return;
      await store.finish(widget.id, time: result.time, energy: result.energy);
    } else {
      await store.validateTemplate(widget.id);
    }
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> remove(RowData card) async {
    final id = card.str('id');
    final hasContent =
        mode.isWorkout &&
        (card.str('reflection').isNotEmpty ||
            (await store.groups(mode, id)).any(
              (group) => group.slots.any(
                (slot) =>
                    slot['reps'] != null || slot['input_weight_g'] != null,
              ),
            ));
    if (!mounted) return;
    if (hasContent &&
        !await confirmAction(
          context,
          '删除该动作？',
          '该动作的成绩和心得也会被删除。',
          action: '删除',
        )) {
      return;
    }
    await store.deleteCard(mode, id);
  }

  Future<void> reflect(RowData card) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _ReflectionDialog(initial: card.str('reflection')),
    );
    if (text != null) await store.reflection(card.str('id'), text);
  }

  @override
  Widget build(BuildContext context) => AsyncContent(data, (value) {
    final title = value.session.str(mode.isWorkout ? 'title' : 'name');
    final part = value.session.str('body_part_id');
    final start = WorkoutTime.readTime(value.session, 'started_at');
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (start != null) WorkoutTimer(start),
          if (mode.isWorkout)
            IconButton(
              tooltip: '调整训练日期、部位或来源',
              icon: const Icon(Icons.tune),
              onPressed: busy
                  ? null
                  : () => edit(() async {
                      await Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SetupPage(
                            store: store,
                            kind: SetupKind.workout,
                            workoutId: widget.id,
                          ),
                        ),
                      );
                    }),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  mode.isWorkout ? value.session.str('training_date') : '模板动作',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (mode.isWorkout) const Chip(label: Text('草稿自动保存')),
            ],
          ),
          if (value.cards.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Text('添加第一个动作开始配置训练。'),
              ),
            ),
          if (value.cards.isEmpty && start != null)
            TextButton(
              onPressed: busy
                  ? null
                  : () => edit(() async {
                      if (await confirmAction(
                        context,
                        '取消本场计时？',
                        '保留空白草稿，之后可手动填写时长。',
                        action: '取消计时',
                      )) {
                        await store.cancelEmptyTimer(widget.id);
                        if (mounted) Navigator.pop(context);
                      }
                    }),
              child: const Text('取消计时并保留草稿'),
            ),
          for (final (index, card) in value.cards.indexed)
            Card(
              child: ListTile(
                title: Text(
                  card.str(
                    mode.isWorkout ? 'exercise_name_snapshot' : 'exercise_name',
                  ),
                ),
                subtitle: Text(
                  mode.isWorkout
                      ? "${card.str('weight_type_name_snapshot')} · ${card.number('confirmed_count')}/${card.number('group_count')} 组已确认"
                      : "${card.number('group_count')} 组",
                ),
                onTap: busy
                    ? null
                    : () => edit(() async {
                        await Navigator.push<void>(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailPage(
                              store: store,
                              mode: mode,
                              card: card,
                              part: part,
                              parentId: widget.id,
                              startedAt: start,
                            ),
                          ),
                        );
                      }),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PopupMenuButton<String>(
                      tooltip: '动作选项',
                      enabled: !busy,
                      onSelected: (action) => edit(() async {
                        if (action == 'note') {
                          await reflect(card);
                        } else {
                          await store.moveCard(
                            mode,
                            widget.id,
                            card.str('id'),
                            action == 'up' ? -1 : 1,
                          );
                        }
                      }),
                      itemBuilder: (context) => [
                        if (mode.isWorkout)
                          const PopupMenuItem(value: 'note', child: Text('心得')),
                        PopupMenuItem(
                          value: 'up',
                          enabled: index > 0,
                          child: const Text('上移'),
                        ),
                        PopupMenuItem(
                          value: 'down',
                          enabled: index + 1 < value.cards.length,
                          child: const Text('下移'),
                        ),
                      ],
                    ),
                    IconButton(
                      tooltip: '删除动作',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: busy ? null : () => edit(() => remove(card)),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: busy ? null : () => edit(() => addCard(part)),
            icon: const Icon(Icons.add),
            label: const Text('添加动作'),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: FilledButton(
            onPressed: busy
                ? null
                : () => edit(() => finish(value.session, value.cards)),
            child: Text(mode.isWorkout ? '完成训练' : '保存模板'),
          ),
        ),
      ),
    );
  });
}

class _ReflectionDialog extends StatefulWidget {
  const _ReflectionDialog({required this.initial});
  final String initial;
  @override
  State<_ReflectionDialog> createState() => _ReflectionDialogState();
}

class _ReflectionDialogState extends State<_ReflectionDialog> {
  late final controller = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('本场动作心得'),
    content: TextField(
      controller: controller,
      autofocus: true,
      minLines: 3,
      maxLines: 6,
      maxLength: 1000,
      decoration: const InputDecoration(hintText: '记录动作感受和调整'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, controller.text),
        child: const Text('保存'),
      ),
    ],
  );
}
