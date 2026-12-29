import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'body_store.dart';
import 'training_store.dart';

String _two(int value) => value.toString().padLeft(2, '0');

String elapsedText(int seconds) =>
    '${_two(seconds ~/ 3600)}:${_two(seconds ~/ 60 % 60)}:${_two(seconds % 60)}';

String clockText(DateTime time) =>
    '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';

class WorkoutTimer extends StatefulWidget {
  const WorkoutTimer(this.start, {super.key});
  final DateTime start;

  @override
  State<WorkoutTimer> createState() => _WorkoutTimerState();
}

class _WorkoutTimerState extends State<WorkoutTimer> {
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    // 只刷新显示，锁屏、进程重启后仍按持久化的开始时间计算。
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (TickerMode.of(context)) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(widget.start);
    return Text(
      elapsedText(elapsed.isNegative ? 0 : elapsed.inSeconds),
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.bold,
      ),
    );
  }
}

typedef WorkoutSummary = ({WorkoutTime time, WorkoutEnergy energy});

class WorkoutTimeDialog extends StatefulWidget {
  const WorkoutTimeDialog({
    super.key,
    required this.initial,
    required this.date,
    required this.weightForDate,
    this.initialEnergy = const WorkoutEnergy(),
    this.summary,
    this.lastEntry,
  });

  final WorkoutTime initial;
  final WorkoutEnergy initialEnergy;
  final Future<int?> Function(String? date) weightForDate;
  final String? date, summary;
  final DateTime? lastEntry;

  @override
  State<WorkoutTimeDialog> createState() => _WorkoutTimeDialogState();
}

class _WorkoutTimeDialogState extends State<WorkoutTimeDialog> {
  late DateTime? start = widget.initial.start;
  late DateTime? end = widget.initial.end;
  late int? durationOnly = widget.initial.durationOnly;
  late String? source = widget.initial.source;
  String? error;
  late bool manual = widget.initialEnergy.manualKcal != null;
  late String kcalInput = widget.initialEnergy.manualKcal?.toString() ?? '';
  String weightInput = '';
  int? weight;
  bool loadingWeight = false;
  String? weightDate;
  int weightRequest = 0;

  String? get trainingDate => start == null ? widget.date : localDate(start!);

  @override
  void initState() {
    super.initState();
    loadWeight();
  }

  Future<void> loadWeight() async {
    final date = trainingDate;
    final request = ++weightRequest;
    weightDate = date;
    weight = date == widget.date ? widget.initialEnergy.weightGrams : null;
    loadingWeight = weight == null && date != null;
    if (!loadingWeight) return;
    try {
      final grams = await Future.sync(() => widget.weightForDate(date));
      if (mounted && request == weightRequest) setState(() => weight = grams);
    } catch (_) {
      if (mounted && request == weightRequest) {
        setState(() => error = '体重读取失败，请输入本场体重或手填活动消耗。');
      }
    } finally {
      if (mounted && request == weightRequest) {
        setState(() => loadingWeight = false);
      }
    }
  }

  WorkoutTime get time => WorkoutTime(
    start: start,
    end: end,
    durationOnly: durationOnly,
    source: source,
  );

  Future<void> pick(bool isStart, {bool dateOnly = false}) async {
    final now = DateTime.now();
    final day = DateTime.tryParse(widget.date ?? '') ?? now;
    final current =
        (isStart ? start : end) ??
        start ??
        end ??
        DateTime(day.year, day.month, day.day, now.hour, now.minute);
    DateTime chosen;
    if (dateOnly) {
      final date = await showDatePicker(
        context: context,
        initialDate: current.isAfter(now) ? now : current,
        firstDate: DateTime(1900),
        lastDate: now,
      );
      if (!mounted || date == null) return;
      chosen = DateTime(
        date.year,
        date.month,
        date.day,
        current.hour,
        current.minute,
        current.second,
      );
    } else {
      final clock = await showTimePicker(
        context: context,
        initialTime: TimeOfDay.fromDateTime(current),
      );
      if (!mounted || clock == null) return;
      chosen = DateTime(
        current.year,
        current.month,
        current.day,
        clock.hour,
        clock.minute,
      );
    }
    setState(() {
      if (isStart) {
        start = chosen;
        if (end == null && durationOnly != null) {
          end = chosen.add(Duration(seconds: durationOnly!));
        }
      } else {
        end = chosen;
        if (start == null && durationOnly != null) {
          start = chosen.subtract(Duration(seconds: durationOnly!));
        }
      }
      durationOnly = null;
      source = 'manual';
      error = null;
    });
    if (trainingDate != weightDate) loadWeight();
  }

  Future<void> editDuration() async {
    final seconds = await showDialog<int>(
      context: context,
      builder: (_) =>
          _DurationDialog(seconds: time.seconds ?? 0, keepEnd: end != null),
    );
    if (!mounted || seconds == null) return;
    setState(() {
      if (end != null) {
        start = end!.subtract(Duration(seconds: seconds));
      } else if (start != null) {
        end = start!.add(Duration(seconds: seconds));
      } else {
        durationOnly = seconds;
      }
      source = 'manual';
      error = null;
    });
    if (trainingDate != weightDate) loadWeight();
  }

  WorkoutEnergy get energy {
    if (manual) {
      if (!RegExp(r'^\d{1,6}$').hasMatch(kcalInput)) {
        throw const FormatException('请填写非负整数千卡，或选择恢复估算');
      }
      return WorkoutEnergy(manualKcal: int.parse(kcalInput));
    }
    final seconds = time.seconds;
    if (seconds == null || seconds <= 0) return const WorkoutEnergy();
    return WorkoutEnergy(
      weightGrams: weight ?? BodyMetric.weight.parse(weightInput),
    );
  }

  void save() {
    try {
      time.validate();
      final WorkoutSummary result = (time: time, energy: energy);
      Navigator.pop(context, result);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget energyField() {
    final seconds = time.seconds;
    final hasTime = seconds != null && seconds > 0;
    int? estimate;
    if (!manual && hasTime) {
      try {
        estimate = energy.activeKcal(seconds);
      } on FormatException {
        // 输入过程中允许未完成的小数，提交时再提示校验错误。
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('活动消耗'),
            TextButton(
              onPressed: () => setState(() {
                if (!manual && kcalInput.isEmpty && estimate != null) {
                  kcalInput = '$estimate';
                }
                manual = !manual;
                error = null;
              }),
              child: Text(manual ? '恢复估算' : '手动填写'),
            ),
          ],
        ),
        if (manual)
          TextFormField(
            key: const ValueKey('manualKcal'),
            initialValue: kcalInput,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '手填活动消耗',
              suffixText: '千卡',
              helperText: '不含静息消耗，修改时长不会覆盖手填值',
              helperMaxLines: 2,
            ),
            onChanged: (value) => kcalInput = value,
          )
        else if (!hasTime)
          const Text('填写训练时长后可自动估算。')
        else if (loadingWeight)
          const Text('正在读取体重…')
        else ...[
          if (weight == null)
            TextFormField(
              key: const ValueKey('sessionWeight'),
              initialValue: weightInput,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: '本场体重（选填）',
                suffixText: 'kg',
                helperText: '仅用于本场估算，不写入身体记录',
                helperMaxLines: 2,
              ),
              onChanged: (value) => setState(() {
                weightInput = value;
                error = null;
              }),
            ),
          if (estimate != null)
            Text(
              '约 $estimate 千卡 · ${WorkoutEnergy.met} MET',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          if (weight != null)
            Text('按 ${bodyNumber(weight! / 1000)} kg 估算，已扣除静息消耗。'),
          if (weight == null && weightInput.isEmpty)
            const Text('没有训练当日或之前的体重记录，可填写本场体重、手填消耗或跳过。'),
        ],
      ],
    );
  }

  Widget timeField(bool isStart) {
    final value = isStart ? start : end;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(isStart ? '开始时间' : '结束时间'),
        Wrap(
          children: [
            TextButton(
              onPressed: () => pick(isStart, dateOnly: true),
              child: Text(
                value == null ? widget.date ?? '选择日期' : localDate(value),
              ),
            ),
            TextButton(
              onPressed: () => pick(isStart),
              child: Text(value == null ? '选择时间' : clockText(value)),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final completing = widget.summary != null;
    final seconds = time.seconds;
    final last = widget.lastEntry;
    return AlertDialog(
      scrollable: true,
      title: Text(completing ? '本次训练总结' : '修改训练时间与消耗'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.summary != null) ...[
            Text(widget.summary!),
            const Divider(),
          ],
          timeField(true),
          timeField(false),
          if (last != null)
            TextButton(
              onPressed: () => setState(() {
                end = last;
                source = 'last_entry';
                error = null;
              }),
              child: Text('使用最后一组时间 · ${clockText(last)}'),
            ),
          const Divider(),
          TextButton.icon(
            onPressed: editDuration,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(
              '训练时长  ${seconds == null || seconds < 0 ? '未记录' : elapsedText(seconds)}',
            ),
          ),
          if (widget.initial.start == null) const Text('可只填时长。留空不计入时长统计。'),
          if (start != null && localDate(start!) != widget.date)
            Text('训练日期将更新为 ${localDate(start!)}'),
          energyField(),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(completing ? '继续训练' : '取消'),
        ),
        FilledButton(
          onPressed: loadingWeight && !manual ? null : save,
          child: Text(completing ? '确认完成' : '保存'),
        ),
      ],
    );
  }
}

class _DurationDialog extends StatefulWidget {
  const _DurationDialog({required this.seconds, required this.keepEnd});
  final int seconds;
  final bool keepEnd;

  @override
  State<_DurationDialog> createState() => _DurationDialogState();
}

class _DurationDialogState extends State<_DurationDialog> {
  late final values =
      (widget.seconds > 0 ? elapsedText(widget.seconds) : '00:00:00').split(
        ':',
      );
  String? error;

  void save() {
    final hours = int.tryParse(values[0]);
    final minutes = int.tryParse(values[1]);
    final seconds = int.tryParse(values[2]);
    if (hours == null ||
        hours < 0 ||
        hours > 999 ||
        minutes == null ||
        minutes < 0 ||
        minutes > 59 ||
        seconds == null ||
        seconds < 0 ||
        seconds > 59) {
      setState(() => error = '小时应为 0–999，分、秒应为 0–59');
      return;
    }
    Navigator.pop(context, hours * 3600 + minutes * 60 + seconds);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('修改时长'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.keepEnd) const Text('保持结束时间不变，自动调整开始时间。'),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (i, label) in const ['时', '分', '秒'].indexed)
              Expanded(
                child: TextFormField(
                  initialValue: values[i],
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: label),
                  onChanged: (value) => values[i] = value,
                ),
              ),
          ],
        ),
        if (error != null) Text(error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('确定')),
    ],
  );
}
