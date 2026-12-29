import 'dart:io';

import 'package:drift/native.dart';
import 'package:fitness_training_app/body_store.dart';
import 'package:fitness_training_app/database.dart';
import 'package:fitness_training_app/training_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late TrainingDatabase db;
  late TrainingStore store;
  late String part;
  const earlier = '2000-01-01T00:00:00.000Z';

  setUp(() async {
    db = TrainingDatabase(NativeDatabase.memory());
    store = TrainingStore(db);
    await store.seed(File('assets/training_seed.json').readAsStringSync());
    part = (await store.exercise('ex-24')).str('body_part_id');
  });
  tearDown(() => db.close());

  test('所有业务表的新记录均带 UTC 创建和更新时间', () async {
    final template = await store.createTemplate(part, '时间戳测试');
    await store.addCard(TrainingMode.template, template, 'ex-24');
    final body = BodyStore(db);
    await body.saveHeight('175.5');
    await body.save('2025-01-01', {BodyMetric.weight: '70'});
    final tables = await db.rows(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name NOT LIKE 'sqlite_%' AND name <> 'seed_versions'",
    );
    expect(tables, hasLength(14));
    for (final table in tables) {
      final name = table.str('name');
      final row = await db.one(
        'SELECT created_at, updated_at FROM $name LIMIT 1',
      );
      for (final field in ['created_at', 'updated_at']) {
        expect(DateTime.parse(row.str(field)).isUtc, isTrue, reason: name);
      }
    }
    final version = await db.one('SELECT * FROM seed_versions');
    expect(version.keys, ['version']);
  });

  test('批量更新只刷新实际变化的行，不改创建时间，允许开启递归触发器', () async {
    await db.customStatement('PRAGMA recursive_triggers=ON');
    final parts = await store.parts();
    final first = parts.first;
    final second = parts[1];
    await db.customStatement(
      'UPDATE body_parts SET updated_at=? WHERE id IN (?,?)',
      [earlier, first.str('id'), second.str('id')],
    );
    await db.customStatement(
      'UPDATE body_parts SET name=CASE WHEN id=? THEN ? ELSE name END '
      'WHERE id IN (?,?)',
      [first.str('id'), '改名部位', first.str('id'), second.str('id')],
    );
    final rows = await store.parts();
    expect(rows.first['created_at'], first['created_at']);
    expect(DateTime.parse(rows.first.str('updated_at')).isUtc, isTrue);
    expect(rows.first['updated_at'], isNot(earlier));
    expect(rows[1]['updated_at'], earlier);
  });

  test('联合主键逐对独立更新时间，不改变末次录入或整场结束时间', () async {
    const mode = TrainingMode.workout;
    final id = await store.createWorkout(part, '', localDate(DateTime.now()));
    final card = await store.addCard(mode, id, 'ex-24');
    final group = (await store.groups(mode, card)).single.group.str('id');
    await store.changeType(mode, group, 'drop-2');
    final before = (await store.groups(mode, card)).single.slots;
    await db.customStatement(
      'UPDATE workout_set_entries SET updated_at=? WHERE workout_set_id=?',
      [earlier, group],
    );
    await db.customStatement('UPDATE workouts SET updated_at=? WHERE id=?', [
      earlier,
      id,
    ]);
    await store.saveEntry(group, 1, weight: 15000, reps: 8);
    final after = (await store.groups(mode, card)).single.slots;
    expect(after.first['created_at'], before.first['created_at']);
    expect(after.first['updated_at'], isNot(earlier));
    expect(after.last['updated_at'], earlier);
    expect((await store.session(mode, id))['updated_at'], earlier);
    await store.saveEntry(group, 2, weight: 10000, reps: 6);
    final last = await store.lastEntryTime(id);
    await store.confirmGroup(group);
    expect(await store.lastEntryTime(id), last);
    await store.finish(id);
    final completed = await store.session(mode, id);
    expect(completed['updated_at'], isNot(earlier));
    await db.customStatement('UPDATE workouts SET title=? WHERE id=?', [
      '新标题',
      id,
    ]);
    final renamed = await store.session(mode, id);
    expect(renamed['created_at'], completed['created_at']);
    expect(renamed['finished_at'], completed['finished_at']);
  });
}
