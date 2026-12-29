import 'dart:io';

import 'package:drift/native.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/history_page.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const workoutMode = TrainingMode.workout;
  const templateMode = TrainingMode.template;
  late TrainingDatabase db;
  late TrainingStore store;
  late String part;

  setUp(() async {
    db = TrainingDatabase(NativeDatabase.memory());
    store = TrainingStore(db);
    await store.seed(File('assets/training_seed.json').readAsStringSync());
    part = (await store.exercise('ex-24')).str('body_part_id');
  });
  tearDown(() => db.close());

  test('复制训练结构，跳过没有组的动作，且不带成绩', () async {
    final workout = await store.createWorkout(part, '手臂日', '2025-05-01');
    final empty = await store.addCard(workoutMode, workout, 'ex-25');
    await store.deleteGroup(
      workoutMode,
      (await store.groups(workoutMode, empty)).single.group.str('id'),
    );
    final card = await store.addCard(workoutMode, workout, 'ex-24');
    await store.changeCard(workoutMode, card, weightId: 'side');
    final compound = (await store.types())
        .singleWhere((type) => type['name'] == '复合组')
        .str('id');
    final first = (await store.groups(
      workoutMode,
      card,
    )).single.group.str('id');
    await store.changeType(workoutMode, first, compound);
    await store.changeSlotAction(workoutMode, first, 2, 'ex-25');
    await store.saveEntry(first, 1, weight: 20000, reps: 10);
    await store.saveEntry(first, 2, weight: 15000, reps: 10);
    await store.confirmGroup(first);
    await store.addGroup(workoutMode, card);
    await store.addGroup(workoutMode, card);
    await store.deleteGroup(
      workoutMode,
      (await store.groups(workoutMode, card))[1].group.str('id'),
    );
    await store.finish(workout);

    final template = await store.saveWorkoutAsTemplate(workout, '手臂模板');
    final saved = await store.session(templateMode, template);
    expect(saved['name'], '手臂模板');
    expect(saved['body_part_id'], part);
    expect((await store.templates(part)).single['id'], template);

    final copied = (await store.cards(templateMode, template)).single;
    expect(copied['exercise_id'], 'ex-24');
    expect(copied['weight_type_id'], 'side');
    expect(copied['position'], 1);
    expect(copied['next_set_no'], 4);
    final groups = await store.groups(templateMode, copied.str('id'));
    expect(groups.map((entry) => entry.group['set_no']), [1, 3]);
    for (final entry in groups) {
      expect(entry.group['set_type_id'], compound);
      expect(entry.slots.map((slot) => slot['exercise_id']), [
        'ex-24',
        'ex-25',
      ]);
    }

    final next = await store.createWorkout(
      part,
      '',
      '2025-05-02',
      sourceMode: templateMode,
      sourceId: template,
    );
    final nextCard = (await store.cards(workoutMode, next)).single;
    final nextGroups = await store.groups(workoutMode, nextCard.str('id'));
    expect(nextGroups, hasLength(2));
    expect(
      nextGroups
          .expand((entry) => entry.slots)
          .every(
            (slot) => slot['input_weight_g'] == null && slot['reps'] == null,
          ),
      isTrue,
    );
  });

  test('历史导入的训练都能保存为模板', () async {
    for (final (index, workout) in (await store.completedWorkouts()).indexed) {
      final template = await store.saveWorkoutAsTemplate(
        workout.str('id'),
        '导入模板$index',
      );
      expect(
        await store.cards(templateMode, template),
        hasLength(workout.number('exercise_count')),
      );
    }
  });

  test('重名、草稿或没有组时不留下模板', () async {
    final workout = await store.createWorkout(part, '', '2025-05-01');
    await expectLater(
      store.saveWorkoutAsTemplate(workout, '草稿'),
      throwsFormatException,
    );
    await store.finish(workout);
    await expectLater(
      store.saveWorkoutAsTemplate(workout, '空训练'),
      throwsFormatException,
    );
    expect(await db.rows('SELECT id FROM training_templates'), isEmpty);

    final other = await store.createWorkout(part, '', '2025-05-02');
    await store.addCard(workoutMode, other, 'ex-24');
    await store.finish(other);
    await store.saveWorkoutAsTemplate(other, '同名');
    await expectLater(
      store.saveWorkoutAsTemplate(other, '同名'),
      throwsA(anything),
    );
    expect(await store.templates(part), hasLength(1));
  });

  testWidgets('历史详情可保存为模板，重名时留在弹窗', (tester) async {
    late List<RowData> workouts;
    await tester.runAsync(() async {
      final workout = await store.createWorkout(part, '手臂日', '2025-05-01');
      await store.addCard(workoutMode, workout, 'ex-24');
      await store.finish(workout);
      await store.createTemplate(part, '手臂日');
      workouts = await store.completedWorkouts();
    });
    var changed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryPage(
            store: store,
            workouts: Future.value(workouts),
            onChanged: () => changed++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('手臂日'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存为模板'));
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, '手臂日');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('已有同名记录，请换一个名称'), findsOneWidget);
    expect(changed, 0);

    await tester.enterText(field, '新模板');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('已保存为模板'), findsOneWidget);
    expect(changed, 1);
    final templates = await tester.runAsync(() => store.templates(part));
    expect(templates!.single['name'], '新模板');
  });
}
