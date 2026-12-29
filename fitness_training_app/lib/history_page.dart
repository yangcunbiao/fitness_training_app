import 'package:material_ui/material_ui.dart';

import 'database.dart';
import 'report.dart';
import 'training_store.dart';
import 'ui_common.dart';
import 'workout_time.dart';

enum HistoryView { list, calendar }

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.store,
    required this.workouts,
    required this.onChanged,
  });

  final TrainingStore store;
  final Future<List<RowData>> workouts;
  final VoidCallback onChanged;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  HistoryView view = HistoryView.list;
  bool undatedOnly = false;
  late DateTime selected = DateUtils.dateOnly(DateTime.now());
  late DateTime month = DateTime(selected.year, selected.month);

  void shiftMonth(int offset, Map<String, int> counts) {
    final target = DateTime(month.year, month.month + offset);
    final prefix = localDate(target).substring(0, 7);
    final firstWorkout = counts.keys
        .where((date) => date.startsWith(prefix))
        .lastOrNull;
    setState(() {
      month = target;
      selected = firstWorkout == null ? target : DateTime.parse(firstWorkout);
    });
  }

  Future<void> open(RowData workout) async {
    final deleted = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _HistoryDetailPage(
          store: widget.store,
          workout: workout,
          onEdited: widget.onChanged,
        ),
      ),
    );
    if (mounted && deleted == true) widget.onChanged();
  }

  @override
  Widget build(BuildContext context) => AsyncContent(widget.workouts, (all) {
    final counts = <String, int>{};
    for (final workout in all) {
      final date = workout.optionalText('training_date');
      if (date != null) {
        counts.update(date, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    final undated = all
        .where((workout) => workout['training_date'] == null)
        .toList();
    final selectedDate = localDate(selected);
    final visible = switch (view) {
      HistoryView.list => undatedOnly ? undated : all,
      HistoryView.calendar =>
        all
            .where((workout) => workout['training_date'] == selectedDate)
            .toList(),
    };
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<HistoryView>(
                  segments: const [
                    ButtonSegment(
                      value: HistoryView.list,
                      icon: Icon(Icons.view_list_outlined),
                      label: Text('列表'),
                    ),
                    ButtonSegment(
                      value: HistoryView.calendar,
                      icon: Icon(Icons.calendar_month_outlined),
                      label: Text('日历'),
                    ),
                  ],
                  selected: {view},
                  onSelectionChanged: (value) => setState(() {
                    view = value.single;
                    undatedOnly = false;
                  }),
                ),
                const SizedBox(height: 12),
                if (view == HistoryView.list && undatedOnly)
                  TextButton(
                    onPressed: () => setState(() => undatedOnly = false),
                    child: const Text('查看全部训练'),
                  ),
                if (view == HistoryView.calendar) ...[
                  calendar(counts),
                  if (undated.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() {
                        view = HistoryView.list;
                        undatedOnly = true;
                      }),
                      child: Text('查看 ${undated.length} 条无日期记录（列表）'),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '${selected.month} 月 ${selected.day} 日 · ${visible.length} 场训练',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
                if (visible.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        view == HistoryView.calendar
                            ? '这一天没有训练记录。'
                            : (undatedOnly ? '没有无日期的训练记录。' : '还没有已完成的训练。'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          sliver: SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final workout = visible[index];
              final date = workout.optionalText('training_date') ?? '日期缺失';
              final seconds = workout.optionalInt('duration_seconds');
              return Card(
                key: ValueKey(workout.str('id')),
                child: ListTile(
                  title: Text(workout.str('title')),
                  subtitle: Text(
                    '$date · ${workout.str('part')} · ${workout.number('exercise_count')} 个动作'
                    '${seconds == null ? '' : ' · ${elapsedText(seconds)}'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(workout),
                ),
              );
            },
          ),
        ),
      ],
    );
  });

  Widget calendar(Map<String, int> counts) {
    final theme = Theme.of(context);
    final firstWeekday = month.weekday - DateTime.monday;
    final days = DateUtils.getDaysInMonth(month.year, month.month);
    final rows = (firstWeekday + days + 6) ~/ 7;
    final today = localDate(DateTime.now());
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '上个月',
                  onPressed: () => shiftMonth(-1, counts),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    '${month.year} 年 ${month.month} 月',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: '下个月',
                  onPressed: () => shiftMonth(1, counts),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            Row(
              children: [
                for (final day in const ['一', '二', '三', '四', '五', '六', '日'])
                  Expanded(
                    child: Center(
                      child: Text(day, style: theme.textTheme.bodySmall),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            for (var row = 0; row < rows; row++)
              Row(
                children: [
                  for (var column = 0; column < 7; column++)
                    Expanded(
                      child: dayCell(
                        row * 7 + column - firstWeekday + 1,
                        days,
                        counts,
                        today,
                      ),
                    ),
                ],
              ),
            if (localDate(month).substring(0, 7) != today.substring(0, 7))
              TextButton(
                onPressed: () => setState(() {
                  selected = DateTime.parse(today);
                  month = DateTime(selected.year, selected.month);
                }),
                child: const Text('回到本月'),
              ),
          ],
        ),
      ),
    );
  }

  Widget dayCell(int day, int days, Map<String, int> counts, String today) {
    if (day < 1 || day > days) return const SizedBox(height: 44);
    final date = DateTime(month.year, month.month, day);
    final key = localDate(date);
    final count = counts[key] ?? 0;
    final active = DateUtils.isSameDay(selected, date);
    final colors = Theme.of(context).colorScheme;
    final foreground = active ? colors.onPrimary : colors.onSurface;
    return Semantics(
      button: true,
      selected: active,
      label: '$key，$count 场训练',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: active
              ? colors.primary
              : (key == today ? colors.primaryContainer : Colors.transparent),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => selected = date),
            child: SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$day', style: TextStyle(color: foreground)),
                  if (count > 0)
                    Text(
                      '$count 场',
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                        fontSize: 9,
                        height: 1.1,
                        color: active ? foreground : colors.primary,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryDetailPage extends StatefulWidget {
  const _HistoryDetailPage({
    required this.store,
    required this.workout,
    required this.onEdited,
  });
  final TrainingStore store;
  final RowData workout;
  final VoidCallback onEdited;

  @override
  State<_HistoryDetailPage> createState() => _HistoryDetailPageState();
}

class _HistoryDetailPageState extends State<_HistoryDetailPage> {
  late final details = widget.store.completedWorkoutDetails(
    widget.workout.str('id'),
  );
  bool deleting = false;
  bool saving = false;
  late WorkoutTime time = WorkoutTime.fromRow(widget.workout);
  late WorkoutEnergy energy = WorkoutEnergy.fromRow(widget.workout);
  late int? kcal = widget.workout.optionalInt('active_kcal');
  late String? date = widget.workout.optionalText('training_date');

  Future<void> editTime() async {
    final result = await showDialog<WorkoutSummary>(
      context: context,
      builder: (_) => WorkoutTimeDialog(
        initial: time,
        initialEnergy: energy,
        weightForDate: widget.store.energyWeight,
        date: date,
      ),
    );
    if (!mounted || result == null) return;
    setState(() => saving = true);
    try {
      final id = widget.workout.str('id');
      await widget.store.editCompletedTime(
        id,
        result.time,
        energy: result.energy,
      );
      final saved = await widget.store.session(TrainingMode.workout, id);
      if (!mounted) return;
      setState(() {
        time = WorkoutTime.fromRow(saved);
        energy = WorkoutEnergy.fromRow(saved);
        kcal = saved.optionalInt('active_kcal');
        date = saved.optionalText('training_date');
      });
      widget.onEdited();
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> saveAsTemplate({required bool skipsEmpty}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SaveTemplateDialog(
        store: widget.store,
        workout: widget.workout,
        skipsEmpty: skipsEmpty,
      ),
    );
    if (!mounted || saved != true) return;
    // 刷新「操作」页里的训练模板列表。
    widget.onEdited();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已保存为模板')));
  }

  Future<void> delete() async {
    final title = widget.workout.str('title');
    if (!await confirmAction(
          context,
          '删除训练记录？',
          '「$title」的成绩和心得将永久删除，首页报表和之后导出的 Excel 会同步更新。',
          action: '删除',
        ) ||
        !mounted) {
      return;
    }
    setState(() => deleting = true);
    try {
      await widget.store.deleteCompletedWorkout(widget.workout.str('id'));
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => deleting = false);
        showError(context, error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final workout = widget.workout;
    final typography = Theme.of(context).textTheme;
    return PopScope(
      canPop: !deleting && !saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('训练详情'),
          actions: [
            IconButton(
              tooltip: '删除训练记录',
              icon: const Icon(Icons.delete_outline),
              onPressed: deleting || saving ? null : delete,
            ),
          ],
        ),
        body: AsyncContent(
          details,
          (cards) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              Text(workout.str('title'), style: typography.headlineSmall),
              const SizedBox(height: 4),
              Text(
                '${date ?? '日期缺失'} · ${workout.str('part')} · ${cards.length} 个动作',
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '训练时长  ${time.seconds == null ? '未记录' : elapsedText(time.seconds!)}',
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (time.start != null)
                      Text(
                        '${clockText(time.start!)} → '
                        '${localDate(time.end!) == date ? '' : '${localDate(time.end!)} '}'
                        '${clockText(time.end!)}',
                      ),
                    Text(
                      kcal == null
                          ? '活动消耗  未记录'
                          : '活动消耗  $kcal 千卡 · ${energy.manualKcal == null ? '估算' : '手填'}',
                    ),
                  ],
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: deleting || saving ? null : editTime,
              ),
              if (cards.any((entry) => entry.groups.isNotEmpty))
                OutlinedButton.icon(
                  onPressed: deleting || saving
                      ? null
                      : () => saveAsTemplate(
                          skipsEmpty: cards.any(
                            (entry) => entry.groups.isEmpty,
                          ),
                        ),
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('保存为模板'),
                ),
              const SizedBox(height: 12),
              if (cards.isEmpty) const Text('这场训练没有动作记录。'),
              for (final entry in cards)
                Card(
                  child: ExpansionTile(
                    title: Text(entry.card.str('exercise_name_snapshot')),
                    subtitle: Text(
                      '${entry.card.str('weight_type_name_snapshot')} · ${entry.groups.length} 组',
                    ),
                    initiallyExpanded: cards.length == 1,
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: [
                      for (final group in entry.groups)
                        groupSummary(group, typography),
                      if (entry.card.str('reflection').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('心得', style: typography.titleSmall),
                        Text(entry.card.str('reflection')),
                      ],
                      if (entry.card.str('import_note').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('历史备注', style: typography.titleSmall),
                        Text(entry.card.str('import_note')),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget groupSummary(TrainingGroup entry, TextTheme typography) {
    final group = entry.group;
    final status = switch (group.str('status')) {
      'confirmed' => '已确认',
      'imported' => '历史导入',
      _ => '待确认',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "第 ${group.number('set_no')} 组 · ${group.str('set_type_name_snapshot')} · $status",
            style: typography.titleSmall,
          ),
          for (final slot in entry.slots) ...[
            Text(slotSummary(slot, numbered: entry.slots.length > 1)),
            if (slot.str('note').isNotEmpty)
              Text(slot.str('note'), style: typography.bodySmall),
          ],
        ],
      ),
    );
  }

  String slotSummary(RowData slot, {required bool numbered}) {
    final number = numbered ? "第 ${slot.number('slot_no')} 对 · " : '';
    final action = slot.str('exercise_name_snapshot');
    final grams = slot.optionalInt('input_weight_g');
    final reps = slot.optionalInt('reps');
    final total = slot.optionalInt('total_weight_g');
    final scope = slot.str('weight_scope_status');
    final weight = grams == null
        ? (scope == '自重' ? '自重' : '重量未记')
        : '${displayWeight(grams)} kg';
    final count = reps == null ? '次数未记' : '$reps 次';
    final converted = total != null && total != grams
        ? '（换算总重 ${displayWeight(total)} kg）'
        : '';
    final scopeLabel = scope != '明确' && weight != scope ? ' · $scope' : '';
    return '$number$action · $weight$converted × $count$scopeLabel';
  }
}

class _SaveTemplateDialog extends StatefulWidget {
  const _SaveTemplateDialog({
    required this.store,
    required this.workout,
    required this.skipsEmpty,
  });

  final TrainingStore store;
  final RowData workout;
  final bool skipsEmpty;

  @override
  State<_SaveTemplateDialog> createState() => _SaveTemplateDialogState();
}

class _SaveTemplateDialogState extends State<_SaveTemplateDialog> {
  late final name = TextEditingController(text: widget.workout.str('title'));
  bool saving = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.store.saveWorkoutAsTemplate(
        widget.workout.str('id'),
        name.text,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: AlertDialog(
      scrollable: true,
      title: const Text('保存为模板'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: name,
            enabled: !saving,
            decoration: InputDecoration(labelText: '模板名称', errorText: error),
            onSubmitted: (_) => save(),
          ),
          const SizedBox(height: 12),
          const Text('只保存动作、重量类型和组结构，不包含重量、次数和心得。'),
          if (widget.skipsEmpty) const Text('没有组的动作不会保存。'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: saving ? null : save,
          child: Text(saving ? '正在保存…' : '保存'),
        ),
      ],
    ),
  );
}
