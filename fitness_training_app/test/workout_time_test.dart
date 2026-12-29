import 'dart:io';

import 'package:drift/native.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:fitness_training_app/workout_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const mode = TrainingMode.workout;
  late TrainingDatabase db;
  late TrainingStore store;
  late String arms;

  setUp(() async {
    db = TrainingDatabase(NativeDatabase.memory());
    store = TrainingStore(db);
    await store.seed(File('assets/training_seed.json').readAsStringSync());
    arms = (await store.exercise('ex-24')).str('body_part_id');
  });
  tearDown(() => db.close());

  test('当天只允许一场计时，补录和历史复制不继承时间', () async {
    final today = localDate(DateTime.now());
    final id = await store.createWorkout(arms, '', today);
    final row = await store.session(mode, id);
    expect(row['started_at'], isNotNull);
    expect(row['started_at'], row['created_at']);
    await expectLater(
      store.createWorkout(arms, '', today),
      throwsFormatException,
    );
    final past = await store.createWorkout(arms, '', '2020-01-01');
    expect((await store.session(mode, past))['started_at'], isNull);
    await store.finish(past);
    expect((await store.session(mode, past))['duration_seconds'], isNull);
    final card = await store.addCard(mode, id, 'ex-24');
    await store.cancelEmptyTimer(id);
    expect((await store.session(mode, id))['started_at'], row['started_at']);
    final group = (await store.groups(mode, card)).single.group.str('id');
    await store.saveEntry(group, 1, weight: 12000, reps: 8);
    await store.finish(id);
    final completed = await store.session(mode, id);
    expect(completed['time_source'], 'auto');
    expect(completed['duration_seconds'], isNotNull);
    final copy = await store.createWorkout(
      arms,
      '',
      today,
      sourceMode: mode,
      sourceId: id,
    );
    expect(await store.lastEntryTime(copy), isNull);
    expect((await store.session(mode, copy))['finished_at'], isNull);
  });

  test('空白训练取消计时后可新开一场，保留原草稿', () async {
    final today = localDate(DateTime.now());
    final empty = await store.createWorkout(arms, '', today);
    await store.cancelEmptyTimer(empty);
    await store.createWorkout(arms, '', today);
    expect((await store.session(mode, empty))['started_at'], isNull);
    expect(await store.drafts(), hasLength(2));
  });

  test('末次录入包含待确认组，忽略确认、心得、未更改的值和已删除组', () async {
    final id = await store.createWorkout(arms, '', localDate(DateTime.now()));
    final card = await store.addCard(mode, id, 'ex-24');
    await store.addGroup(mode, card);
    final groups = await store.groups(mode, card);
    final first = groups.first.group.str('id');
    final second = groups.last.group.str('id');
    final a = DateTime(2025, 7, 1, 19, 30);
    final b = a.add(const Duration(minutes: 5));
    await store.saveEntry(first, 1, weight: 15000, reps: 10, recordedAt: a);
    await store.confirmGroup(first);
    await store.saveEntry(first, 1, weight: 15000, reps: 10);
    await store.reflection(card, '测试心得');
    expect(await store.lastEntryTime(id), a);
    await store.saveEntry(second, 1, weight: null, reps: 5, recordedAt: b);
    expect(await store.lastEntryTime(id), b);
    await store.deleteGroup(mode, second);
    expect(await store.lastEntryTime(id), a);
    await store.saveEntry(first, 1, weight: null, reps: null);
    expect(await store.lastEntryTime(id), isNull);
  });

  test('跨日按实际秒数计算，历史时长允许修正或单独补录', () async {
    final id = await store.createWorkout(arms, '', '2025-12-31');
    final start = DateTime(2025, 12, 31, 23, 30);
    final end = start.add(const Duration(minutes: 80));
    await store.finish(
      id,
      time: WorkoutTime(start: start, end: end, source: 'manual'),
    );
    expect((await store.session(mode, id))['duration_seconds'], 4800);
    await expectLater(
      store.editCompletedTime(id, WorkoutTime(start: end, end: start)),
      throwsFormatException,
    );
    expect((await store.session(mode, id))['duration_seconds'], 4800);
    await store.editCompletedTime(
      id,
      WorkoutTime(
        start: start.add(const Duration(minutes: 40)),
        end: end,
        source: 'manual',
      ),
    );
    final updated = await store.session(mode, id);
    expect(updated['training_date'], '2026-01-01');
    expect(updated['duration_seconds'], 2400);
    final legacy = (await store.completedWorkouts()).last.str('id');
    await store.editCompletedTime(
      legacy,
      const WorkoutTime(durationOnly: 3600, source: 'manual'),
    );
    final old = await store.session(mode, legacy);
    expect(old['training_date'], isNull);
    expect(old['finished_at'], isNull);
    expect(old['duration_seconds'], 3600);
  });

  testWidgets('完成摘要默认当前时间，选择末次录入后更新时长', (tester) async {
    final start = DateTime(2025, 7, 1, 18, 30);
    final last = start.add(const Duration(minutes: 80));
    WorkoutSummary? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<WorkoutSummary>(
                  context: context,
                  builder: (_) => WorkoutTimeDialog(
                    date: localDate(start),
                    weightForDate: (_) async => 75000,
                    summary: '手臂训练',
                    initial: WorkoutTime(
                      start: start,
                      end: start.add(const Duration(hours: 2)),
                      source: 'auto',
                    ),
                    lastEntry: last,
                  ),
                );
              },
              child: const Text('完成训练'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('完成训练'));
    await tester.pumpAndSettle();
    expect(find.textContaining('02:00:00'), findsOneWidget);
    expect(find.textContaining('约 630 千卡'), findsOneWidget);
    final useLast = find.textContaining('使用最后一组时间');
    await tester.ensureVisible(useLast);
    await tester.tap(useLast);
    await tester.pumpAndSettle();
    expect(find.textContaining('01:20:00'), findsOneWidget);
    expect(find.textContaining('约 420 千卡'), findsOneWidget);
    await tester.tap(find.text('确认完成'));
    await tester.pumpAndSettle();
    expect(result?.time.end, last);
    expect(result?.time.source, 'last_entry');
    expect(result?.energy.weightGrams, 75000);
  });
}
