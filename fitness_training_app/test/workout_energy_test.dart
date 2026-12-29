import 'dart:io';

import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:fitness_training_app/body_store.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/report.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:fitness_training_app/workout_time.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const mode = TrainingMode.workout;
  const hour = WorkoutTime(durationOnly: 3600, source: 'manual');
  late TrainingDatabase db;
  late TrainingStore store;
  late BodyStore body;
  late String part;

  setUp(() async {
    db = TrainingDatabase(NativeDatabase.memory());
    store = TrainingStore(db);
    body = BodyStore(db);
    await store.seed(File('assets/training_seed.json').readAsStringSync());
    part = (await store.exercise('ex-24')).str('body_part_id');
  });
  tearDown(() => db.close());

  test('5 MET 扣除静息消耗，缺少体重或时长时不估算', () {
    const energy = WorkoutEnergy(weightGrams: 75000);
    expect(energy.activeKcal(3600), 315);
    expect(energy.activeKcal(0), isNull);
    expect(energy.activeKcal(null), isNull);
    expect(const WorkoutEnergy().activeKcal(3600), isNull);
    expect(const WorkoutEnergy(manualKcal: 400).activeKcal(null), 400);
  });

  test('取训练当日或之前最近体重，并保留本场快照', () async {
    await body.save('2025-03-01', {BodyMetric.weight: '75'});
    await body.save('2025-03-05', {BodyMetric.fat: '18'});
    await body.save('2025-03-10', {BodyMetric.weight: '90'});
    expect(await store.energyWeight('2025-03-06'), 75000);
    expect(await store.energyWeight('2025-02-28'), isNull);

    final id = await store.createWorkout(part, '', '2025-03-06');
    await store.finish(id, time: hour);
    var row = await store.session(mode, id);
    expect(row['active_kcal'], 315);
    expect(row['energy_source'], 'met5');
    expect(row['energy_weight_g'], 75000);

    await body.save('2025-03-01', {BodyMetric.weight: '100'});
    await store.editCompletedTime(
      id,
      const WorkoutTime(durationOnly: 7200, source: 'manual'),
    );
    row = await store.session(mode, id);
    expect(row['active_kcal'], 630);
    expect(row['energy_weight_g'], 75000);

    final copy = await store.createWorkout(
      part,
      '',
      '2025-03-07',
      sourceMode: mode,
      sourceId: id,
    );
    expect((await store.session(mode, copy))['active_kcal'], isNull);
  });

  test('临时体重不写入身体记录，手填值不随时长变化', () async {
    final id = await store.createWorkout(part, '', '2025-04-01');
    await store.finish(
      id,
      time: hour,
      energy: const WorkoutEnergy(weightGrams: 75000),
    );
    expect(await body.history(), isEmpty);
    expect((await store.session(mode, id))['active_kcal'], 315);

    const earlier = '2000-01-01T00:00:00.000Z';
    await db.customStatement('UPDATE workouts SET updated_at=? WHERE id=?', [
      earlier,
      id,
    ]);
    await store.editCompletedTime(
      id,
      hour,
      energy: const WorkoutEnergy(manualKcal: 420),
    );
    var row = await store.session(mode, id);
    expect(row['active_kcal'], 420);
    expect(row['energy_source'], 'manual');
    expect(row['energy_weight_g'], isNull);
    expect(row['updated_at'], isNot(earlier));

    await store.editCompletedTime(
      id,
      const WorkoutTime(durationOnly: 1800, source: 'manual'),
    );
    row = await store.session(mode, id);
    expect(row['active_kcal'], 420);

    final sheet = Excel.decodeBytes(
      (await Reports(db).load()).workbook(),
    )['训练场次'];
    final index = sheet.rows.indexWhere(
      (cells) => cells.first?.value == TextCellValue(id),
    );
    Object? cell(int column) => sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: column, rowIndex: index))
        .value;
    expect(cell(11), IntCellValue(420));
    expect(cell(12), TextCellValue('manual'));
    expect(cell(13), isNull);
  });

  test('跳过消耗时保持为空', () async {
    final id = await store.createWorkout(part, '', '2025-04-01');
    await store.finish(id, time: hour, energy: const WorkoutEnergy());
    final row = await store.session(mode, id);
    expect(row['active_kcal'], isNull);
    expect(row['energy_source'], isNull);
  });

  testWidgets('没有体重时可填本场体重，也可改为手填消耗', (tester) async {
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
                    date: '2025-04-01',
                    summary: '手臂训练',
                    initial: hour,
                    weightForDate: (_) async => null,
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
    final weight = find.byKey(const ValueKey('sessionWeight'));
    await tester.ensureVisible(weight);
    await tester.enterText(weight, '75');
    await tester.pumpAndSettle();
    expect(find.textContaining('约 315 千卡'), findsOneWidget);

    final manual = find.text('手动填写');
    await tester.ensureVisible(manual);
    await tester.tap(manual);
    await tester.pumpAndSettle();
    final kcal = find.byKey(const ValueKey('manualKcal'));
    await tester.ensureVisible(kcal);
    await tester.enterText(kcal, '500');
    await tester.tap(find.text('确认完成'));
    await tester.pumpAndSettle();
    expect(result?.energy.manualKcal, 500);
  });
}
