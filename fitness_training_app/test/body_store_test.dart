import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:fitness_training_app/body_entry_page.dart';
import 'package:fitness_training_app/body_store.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/report.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late TrainingDatabase db;
  late BodyStore store;
  const day = '2025-01-02';

  setUp(() {
    db = TrainingDatabase(NativeDatabase.memory());
    store = BodyStore(db);
  });
  tearDown(() => db.close());

  test('身高是独立的单人资料，不要求当天测量，也不影响历史记录', () async {
    expect(await store.height(), isNull);
    await store.saveHeight('175.5');
    expect(await store.height(), 175.5);
    expect(await store.history(), isEmpty);
    await store.save(day, {BodyMetric.waist: '82.1'});
    final before = (await store.onDate(day))!;
    await store.saveHeight('176');
    expect(await store.height(), 176);
    expect(await db.rows('SELECT * FROM personal_profile'), hasLength(1));
    expect(await store.onDate(day), before);
    await store.delete(before.str('id'));
    expect(await store.height(), 176);
    expect(await store.history(), isEmpty);
  });

  test('同日补填不覆盖其他指标，清空单项后停止计算脂肪重量', () async {
    await store.save(day, {
      BodyMetric.weight: '80.000',
      for (final m in BodyMetric.girths) m: '45.7',
    }, remark: '  晨起  ');
    final first = (await store.onDate(day))!;
    expect(first['weight_g'], 80000);
    expect(BodyMetric.fatMass.read(first), isNull);
    await store.save(day, {BodyMetric.fat: '16.25'});
    final updated = (await store.history()).single;
    expect(updated['id'], first['id']);
    expect(updated['created_at'], first['created_at']);
    expect(updated['remark'], '  晨起  ');
    expect(updated['body_fat_rate'], 1625);
    for (final metric in BodyMetric.girths) {
      expect(updated[metric.column], 457);
    }
    expect(BodyMetric.fatMass.read(updated), 13);
    expect(BodyMetric.leanMass.read(updated), 67);
    await store.save(day, {BodyMetric.fat: ''});
    final cleared = (await store.onDate(day))!;
    expect(BodyMetric.leanMass.read(cleared), isNull);
    expect(cleared['weight_g'], 80000);
  });

  test('首页按指标独立取最近两次，不跨日推算；趋势按本地日期切换', () async {
    await store.save('2024-12-01', {BodyMetric.weight: '76'});
    await store.save('2024-12-31', {BodyMetric.weight: '75'});
    await store.save('2025-01-01', {BodyMetric.fat: '16.5'});
    await store.save(day, {BodyMetric.weight: '74.9'});
    final latest = await store.latest();
    expect(latest[BodyMetric.weight]!.map((row) => row['measurement_date']), [
      day,
      '2024-12-31',
    ]);
    expect(latest[BodyMetric.fat]!.single['measurement_date'], '2025-01-01');
    final rows = await store.history();
    final now = DateTime(2025, 1, 2);
    expect(BodyPeriod.all.series(rows, BodyMetric.fatMass, now), isEmpty);
    expect(
      BodyPeriod.year.series(rows, BodyMetric.weight, now).single.value,
      74.9,
    );
    expect(
      BodyPeriod.month.series(rows, BodyMetric.weight, now).map((p) => p.value),
      [75, 74.9],
    );
    expect(
      BodyPeriod.quarter.series(rows, BodyMetric.weight, now),
      hasLength(3),
    );
    expect(BodyMetric.fat.change(16.5, 17.1), '↓ 0.6 个百分点');
  });

  test('拒绝无效日期、空记录、非法数值和过高精度', () async {
    await expectLater(
      store.save(day, {}, remark: '只有备注'),
      throwsFormatException,
    );
    for (final date in ['2025-02-30', '2999-01-01']) {
      await expectLater(
        store.save(date, {BodyMetric.weight: '80'}),
        throwsFormatException,
      );
    }
    for (final value in ['0', '-1', '170.12', 'NaN', ' 175']) {
      await expectLater(store.saveHeight(value), throwsFormatException);
    }
    await expectLater(
      store.save(day, {BodyMetric.fat: '100.01'}),
      throwsFormatException,
    );
    await expectLater(
      store.save(day, {BodyMetric.weight: '0'}),
      throwsFormatException,
    );
    await store.save(day, {BodyMetric.waist: '85'});
    await expectLater(
      store.save(day, {BodyMetric.waist: ''}),
      throwsFormatException,
    );
    expect((await store.history()).single['waist_mm'], 850);
  });

  test('休息日也能导出，Excel 保留数值、空值与原始文本', () async {
    await store.save(day, {
      BodyMetric.weight: '75.5',
      BodyMetric.fat: '20',
    }, remark: '=文字');
    final data = await Reports(db).load();
    expect(data.sessions, isEmpty);
    final sheet = Excel.decodeBytes(data.workbook())['身体数据'];
    expect(sheet.cell(CellIndex.indexByString('A2')).value, TextCellValue(day));
    expect(
      sheet.cell(CellIndex.indexByString('B2')).value,
      DoubleCellValue(75.5),
    );
    expect(sheet.cell(CellIndex.indexByString('D2')).value, isNull);
    expect(
      sheet.cell(CellIndex.indexByString('J2')).value,
      DoubleCellValue(15.1),
    );
    expect(
      sheet.cell(CellIndex.indexByString('L2')).value,
      TextCellValue('=文字'),
    );
  });

  testWidgets('记录页回显当天体重，可展开围度，身高独立设置', (tester) async {
    await tester.runAsync(() => store.save(day, {BodyMetric.weight: '72.5'}));
    await tester.pumpWidget(
      MaterialApp(
        home: BodyEntryPage(store: store, initialDate: day),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.text('72.5'), findsOneWidget);
    expect(find.textContaining('身高 ·'), findsOneWidget);
    await tester.tap(find.text('身体围度'));
    await tester.pumpAndSettle();
    expect(find.text('腰围'), findsOneWidget);
  });
}
