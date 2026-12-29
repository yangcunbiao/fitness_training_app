import 'dart:io';

import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/detail_page.dart';
import 'package:fitness_training_app/formula.dart';
import 'package:fitness_training_app/main.dart';
import 'package:fitness_training_app/report.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late TrainingDatabase db;
  late TrainingStore store;
  late String seed;
  late String arms;

  setUpAll(() => seed = File('assets/training_seed.json').readAsStringSync());
  setUp(() async {
    db = TrainingDatabase(NativeDatabase.memory());
    store = TrainingStore(db);
    await store.seed(seed);
    arms = (await store.parts())
        .singleWhere((row) => row['name'] == '手臂')
        .str('id');
  });

  tearDown(() => db.close());

  test('bootstrap is idempotent and keeps missing legacy data', () async {
    await store.seed(seed);
    final reports = await Reports(db).load();
    expect(
      (await db.one('SELECT COUNT(*) AS total FROM exercises'))['total'],
      45,
    );
    expect(reports.sessions, hasLength(6));
    expect(
      reports.sessions.every((row) => row['training_date'] == null),
      isTrue,
    );
    final failure = reports.entries.firstWhere(
      (row) => row['result_status'] == '力竭未记次数',
    );
    expect(failure['reps'], isNull);
    expect(ReportData.volume(failure), isNull);
    final marked = reports.entries.firstWhere(
      (row) => row['scope'] == '自重' && row['input_weight_g'] == 0,
    );
    expect(marked['input_weight_g'], 0);
    expect(ReportData.volume(marked), isNull);
    final added = reports.entries.firstWhere((row) => row['scope'] == '额外负重');
    expect(ReportData.volume(added), greaterThan(0));
    expect(reports.weeklyFrequency(DateTime.now()), [0, 0, 0, 0]);
  });

  test('templates inherit compound action slots; workout drafts reopen and edits reset confirmation', () async {
    const templateMode = TrainingMode.template;
    const workoutMode = TrainingMode.workout;
    final template = await store.createTemplate(arms, '手臂模板');
    final card = await store.addCard(templateMode, template, 'ex-24');
    final type = (await store.types()).singleWhere(
      (type) => type['name'] == '复合组',
    );
    final first = (await store.groups(
      templateMode,
      card,
    )).single.group.str('id');
    await store.changeType(templateMode, first, type.str('id'));
    await store.changeSlotAction(templateMode, first, 2, 'ex-25');
    await store.addGroup(templateMode, card);
    final templateGroups = await store.groups(templateMode, card);
    expect(templateGroups.last.slots.map((e) => e['exercise_id']), [
      'ex-24',
      'ex-25',
    ]);

    final workout = await store.createWorkout(
      arms,
      '',
      '2026-11-30',
      sourceMode: templateMode,
      sourceId: template,
    );
    final workoutCard = (await store.cards(
      workoutMode,
      workout,
    )).single.str('id');
    final entries = await store.groups(workoutMode, workoutCard);
    expect(entries, hasLength(2));
    expect(
      entries.first.slots.every(
        (e) => e['input_weight_g'] == null && e['reps'] == null,
      ),
      isTrue,
    );
    final group = entries.first.group.str('id');
    await store.saveEntry(group, 1, weight: 40000, reps: 8);
    await store.saveEntry(group, 2, weight: 0, reps: 0);
    expect((await store.drafts()).single['id'], workout);
    await store.confirmGroup(group);
    expect(
      (await store.groups(workoutMode, workoutCard)).first.group['status'],
      'confirmed',
    );
    await store.saveEntry(group, 1, weight: 41000, reps: 8);
    expect(
      (await store.groups(workoutMode, workoutCard)).first.group['status'],
      'pending',
    );
    await store.confirmGroup(group);
    await store.addGroup(workoutMode, workoutCard);
    final latest = (await store.groups(workoutMode, workoutCard)).last;
    expect(latest.group['set_no'], 3);
    expect(latest.slots.map((e) => e['exercise_id']), ['ex-24', 'ex-25']);
    expect(
      latest.slots.every(
        (e) => e['input_weight_g'] == null && e['reps'] == null,
      ),
      isTrue,
    );
    await store.reflection(workoutCard, '=测试文字\n下一行');
    expect((await Reports(db).load()).sessions, hasLength(6));
    await store.finish(workout);
    final report = (await Reports(
      db,
    ).load()).period(28, DateTime(2026, 11, 30));
    expect(report.summarize()['手臂']!.groups, hasLength(1));
    expect(report.bestPerSession('ex-25').single['reps'], 0);
    final saved = report.workbook();
    final book = Excel.decodeBytes(Uint8List.fromList(saved));
    expect(
      book.tables.keys,
      unorderedEquals(['部位汇总', '训练场次', '逐对明细', '动作与心得', '身体数据', '字段说明']),
    );
    expect(
      book['动作与心得'].cell(CellIndex.indexByString('E2')).value,
      TextCellValue('=测试文字\n下一行'),
    );
    expect(
      book['逐对明细'].cell(CellIndex.indexByString('P3')).value,
      IntCellValue(0),
    );
    expect(book['逐对明细'].cell(CellIndex.indexByString('Q4')).value, isNull);

    final copied = await store.createWorkout(
      arms,
      '',
      '2026-12-01',
      sourceMode: workoutMode,
      sourceId: workout,
    );
    final copiedCard = (await store.cards(workoutMode, copied)).single;
    final copiedGroups = await store.groups(workoutMode, copiedCard.str('id'));
    expect(copiedCard['reflection'], '');
    expect(copiedGroups.first.group['status'], 'pending');
    expect(copiedGroups.first.slots.first['input_weight_g'], 41000);
    expect(copiedGroups.first.slots.last['reps'], 0);
    expect(copiedGroups.first.slots.last['exercise_id'], 'ex-25');
  });

  test('formula parser checks syntax, division and result', () {
    expect(weightInKg('填写重量 * 2 + 20', 40), 100);
    expect(weightInKg('填写重量 * 2', 40), 80);
    expect(() => validateFormula('填写重量 / (2-2)'), throwsFormatException);
    expect(() => validateFormula('别的变量 * 2'), throwsFormatException);
    expect(() => weightInKg('填写重量 / (填写重量 - 40)', 40), throwsFormatException);
    expect(() => weightInKg('填写重量-100', 40), throwsFormatException);
  });

  test('draft data persists when reopened from a SQLite file', () async {
    final dir = await Directory.current.createTemp('test-sqlite-');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}${Platform.pathSeparator}workouts.sqlite';
    final first = TrainingDatabase.onDisk(path);
    final firstStore = TrainingStore(first);
    late String groupId;
    late String cardId;
    late String startedAt;
    try {
      await firstStore.seed(seed);
      final part = (await firstStore.parts()).first.str('id');
      final workout = await firstStore.createWorkout(
        part,
        '胸部草稿',
        localDate(DateTime.now()),
      );
      startedAt = (await firstStore.drafts()).single.str('started_at');
      cardId = await firstStore.addCard(TrainingMode.workout, workout, 'ex-1');
      groupId = (await firstStore.groups(
        TrainingMode.workout,
        cardId,
      )).single.group.str('id');
      await firstStore.saveEntry(groupId, 1, weight: 40500, reps: 0);
    } finally {
      await first.close();
    }
    final second = TrainingDatabase.onDisk(path);
    try {
      final secondStore = TrainingStore(second);
      await secondStore.seed(seed);
      final draft = (await secondStore.drafts()).single;
      expect(draft['title'], '胸部草稿');
      expect(draft['started_at'], startedAt);
      expect(await secondStore.lastEntryTime(draft.str('id')), isNotNull);
      final group = (await secondStore.groups(
        TrainingMode.workout,
        cardId,
      )).single;
      expect(group.group['status'], 'pending');
      expect(group.slots.single['input_weight_g'], 40500);
      expect(group.slots.single['reps'], 0);
      expect(
        (await second.rows('PRAGMA foreign_keys')).single['foreign_keys'],
        1,
      );
    } finally {
      await second.close();
    }
  });

  testWidgets(
    'numeric keyboard advances between pairs and then the next group',
    (tester) async {
      const mode = TrainingMode.workout;
      final page = await tester.runAsync(() async {
        final workout = await store.createWorkout(arms, '', '2026-11-30');
        final cardId = await store.addCard(mode, workout, 'ex-24');
        final first = (await store.groups(mode, cardId)).single.group.str('id');
        await store.changeType(mode, first, 'drop-2');
        await store.addGroup(mode, cardId);
        final card = (await store.cards(mode, workout)).single;
        return DetailPage(
          store: store,
          mode: mode,
          card: card,
          part: arms,
          parentId: workout,
        );
      });
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      final fields = find.byType(EditableText);
      expect(fields, findsNWidgets(8));
      await tester.ensureVisible(fields.at(0));
      await tester.tap(fields.at(0));
      await tester.pump();
      expect(
        tester.widget<EditableText>(fields.at(0)).focusNode.hasFocus,
        isTrue,
      );
      for (var index = 1; index <= 4; index++) {
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
        expect(
          tester.widget<EditableText>(fields.at(index)).focusNode.hasFocus,
          isTrue,
        );
      }
    },
  );

  test(
    'deleting history removes descendants and retains independent copies',
    () async {
      const mode = TrainingMode.workout;
      final workout = await store.createWorkout(arms, '可删除记录', '2026-11-30');
      final card = await store.addCard(mode, workout, 'ex-24');
      final group = (await store.groups(mode, card)).single.group.str('id');
      await store.saveEntry(group, 1, weight: 20000, reps: 8);
      await store.confirmGroup(group);
      await store.reflection(card, '原场心得');
      await store.finish(workout);
      final draft = await store.createWorkout(
        arms,
        '后续草稿',
        '2026-12-01',
        sourceMode: mode,
        sourceId: workout,
      );

      expect(
        (await store.completedWorkoutDetails(workout))
            .single
            .card['reflection'],
        '原场心得',
      );
      await expectLater(
        store.deleteCompletedWorkout(draft),
        throwsFormatException,
      );
      await store.deleteCompletedWorkout(workout);
      expect(
        (await store.completedWorkouts()).any((row) => row['id'] == workout),
        isFalse,
      );
      expect(await store.cards(mode, workout), isEmpty);
      expect(await store.groups(mode, card), isEmpty);
      expect(
        await db.rows(
          'SELECT * FROM workout_set_entries WHERE workout_set_id=?',
          [group],
        ),
        isEmpty,
      );
      expect((await store.session(mode, draft))['source_workout_id'], isNull);
      final draftCard = (await store.cards(mode, draft)).single.str('id');
      expect(
        (await store.groups(mode, draftCard)).single.slots.single['reps'],
        8,
      );
      expect(
        (await Reports(db).load()).sessions.any((row) => row['id'] == workout),
        isFalse,
      );
    },
  );

  testWidgets(
    'history lists sessions, shows calendar dates and confirms deletion',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 930);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(() async {
        final today = localDate(DateTime.now());
        final workout = await store.createWorkout(arms, '测试今天', today);
        final card = await store.addCard(
          TrainingMode.workout,
          workout,
          'ex-24',
        );
        await store.reflection(card, '日历测试心得');
        await store.finish(workout);
      });
      await tester.pumpWidget(FitnessApp(store: store));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 45));
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史'));
      await tester.pumpAndSettle();
      expect(find.text('测试今天'), findsOneWidget);
      expect(find.textContaining('日期缺失'), findsWidgets);

      await tester.tap(find.text('日历'));
      await tester.pumpAndSettle();
      expect(find.text('查看 6 条无日期记录（列表）'), findsOneWidget);
      expect(find.text('测试今天'), findsOneWidget);
      await tester.tap(find.text('查看 6 条无日期记录（列表）'));
      await tester.pumpAndSettle();
      expect(find.text('测试今天'), findsNothing);
      expect(find.textContaining('日期缺失'), findsWidgets);
      await tester.tap(find.text('查看全部训练'));
      await tester.pumpAndSettle();
      expect(find.text('测试今天'), findsOneWidget);
      await tester.tap(find.text('日历'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('上个月'));
      await tester.pumpAndSettle();
      expect(find.text('这一天没有训练记录。'), findsOneWidget);
      await tester.tap(find.text('回到本月'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('测试今天'));
      await tester.tap(find.text('测试今天'));
      await tester.pumpAndSettle();
      expect(find.text('训练详情'), findsOneWidget);
      expect(find.text('日历测试心得'), findsOneWidget);
      await tester.tap(find.byTooltip('删除训练记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('日历测试心得'), findsOneWidget);
      await tester.tap(find.byTooltip('删除训练记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('这一天没有训练记录。'), findsOneWidget);
      expect(find.text('测试今天'), findsNothing);
    },
  );

  testWidgets('configuration pages show existing rows with their metadata', (
    tester,
  ) async {
    await store.addPart('自定义部位');
    await tester.pumpWidget(FitnessApp(store: store));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 45));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('操作'));
    await tester.pumpAndSettle();

    for (final (entry, section, row, description) in const [
      ('添加动作', '已有动作', '上斜哑铃卧推', '胸'),
      ('添加组类型', '已有组类型', '二重量递减组', '2 对'),
      ('添加训练部位', '已有训练部位', '自定义部位', null),
    ]) {
      final operation = find.text(entry);
      await tester.ensureVisible(operation);
      await tester.tap(operation);
      await tester.pumpAndSettle();
      expect(find.text(section), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      final tile = find.ancestor(
        of: find.text(row),
        matching: find.byType(ListTile),
      );
      expect(tile, findsOneWidget);
      if (description != null) {
        expect(
          find.descendant(of: tile, matching: find.text(description)),
          findsOneWidget,
        );
      }
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('dashboard and operation entries appear', (tester) async {
    await tester.pumpWidget(FitnessApp(store: store));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('训练概览'), findsOneWidget);
    expect(find.text('导出 Excel'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pump();
    expect(find.text('6'), findsOneWidget);
    await tester.tap(find.text('操作'));
    await tester.pumpAndSettle();
    expect(find.text('新建训练'), findsOneWidget);
    expect(find.text('添加训练模板'), findsOneWidget);
  });
}
