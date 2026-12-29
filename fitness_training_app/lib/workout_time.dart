import 'dart:async';

import 'package:material_ui/material_ui.dart';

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

class WorkoutTimeDialog extends StatefulWidget {
  const WorkoutTimeDialog({
    super.key,
    required this.initial,
    required this.date,
    this.summary,
    this.lastEntry,
  });

  final WorkoutTime initial;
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
  }

  void save() {
    try {
      time.validate();
      Navigator.pop(context, time);
    } on FormatException catch (e) {
      setState(() => error = e.message);
    }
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
      title: Text(completing ? '本次训练总结' : '修改训练时间'),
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
        FilledButton(onPressed: save, child: Text(completing ? '确认完成' : '保存')),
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
