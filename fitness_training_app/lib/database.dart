import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';

typedef RowData = Map<String, Object?>;

class TrainingDatabase extends GeneratedDatabase {
  TrainingDatabase(super.executor);

  factory TrainingDatabase.onDisk(String path) =>
      TrainingDatabase(NativeDatabase.createInBackground(File(path)));

  @override
  int get schemaVersion => 5;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final statement in [..._schema, ..._energySchema]) {
        await customStatement(statement);
      }
      await _addTimestamps(_businessTables);
      await _createBodyTables();
    },
    onUpgrade: (_, from, to) => transaction(() async {
      if (from < 2) {
        for (final statement in _timingSchema) {
          await customStatement(statement);
        }
      }
      if (from < 5) {
        for (final statement in _energySchema) {
          await customStatement(statement);
        }
        if (from >= 3) {
          // 旧触发器只监听建库时已有的字段，需把新增热量列纳入比较。
          await customStatement('DROP TRIGGER workouts_timestamps_update');
          await _createUpdateTrigger('workouts');
        }
      }
      if (from < 3) await _addTimestamps(_businessTables);
      if (from < 4) await _createBodyTables();
    }),
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<void> _createBodyTables() async {
    for (final statement in _bodySchema) {
      await customStatement(statement);
    }
    await _addTimestamps(const ['personal_profile', 'body_measurements']);
  }

  Future<void> _addTimestamps(List<String> tables) async {
    const now = "strftime('%Y-%m-%dT%H:%M:%fZ', 'now')";
    for (final table in tables) {
      // 旧库没有可靠的历史时间，新增列保持为空，不做全表回填。
      if (table != 'workouts') {
        await customStatement('ALTER TABLE $table ADD COLUMN created_at TEXT');
      }
      await customStatement('ALTER TABLE $table ADD COLUMN updated_at TEXT');
      await customStatement('''
CREATE TRIGGER ${table}_timestamps_insert AFTER INSERT ON $table
BEGIN
  UPDATE $table SET created_at=COALESCE(NEW.created_at, $now),
                    updated_at=COALESCE(NEW.created_at, $now)
  WHERE rowid=NEW.rowid;
END''');
      await _createUpdateTrigger(table);
    }
  }

  Future<void> _createUpdateTrigger(String table) async {
    // 只监听业务列，避免触发器自身的时间写入递归触发，也兼容联合主键。
    const now = "strftime('%Y-%m-%dT%H:%M:%fZ', 'now')";
    final columns = await rows('PRAGMA table_info($table)');
    final changes = columns
        .map((column) => column['name'])
        .where((name) => name != 'created_at' && name != 'updated_at')
        .map((name) => 'OLD."$name" IS NOT NEW."$name"')
        .join(' OR ');
    await customStatement('''
CREATE TRIGGER ${table}_timestamps_update AFTER UPDATE ON $table
WHEN $changes
BEGIN
  UPDATE $table SET updated_at=$now WHERE rowid=NEW.rowid;
END''');
  }

  Future<List<RowData>> rows(String sql, [List<Object> args = const []]) async {
    final result = await customSelect(
      sql,
      variables: [for (final arg in args) Variable<Object>(arg)],
    ).get();
    return result.map((row) => row.data).toList();
  }

  Future<RowData> one(String sql, [List<Object> args = const []]) async =>
      (await rows(sql, args)).single;

  Future<void> insert(String table, RowData values) => customStatement(
    'INSERT INTO $table (${values.keys.join(', ')}) '
    'VALUES (${List.filled(values.length, '?').join(', ')})',
    values.values.toList(),
  );

  static String id() => const Uuid().v4();
}

// seed_versions 仅记录初始化版本，不属于业务表。
const _businessTables = [
  'body_parts',
  'exercises',
  'weight_types',
  'set_types',
  'training_templates',
  'template_exercises',
  'template_sets',
  'template_set_slots',
  'workouts',
  'workout_exercises',
  'workout_sets',
  'workout_set_entries',
];

// 旧版的创建、提交时间不等于实际训练时间，不回填。
const _timingSchema = [
  'ALTER TABLE workouts ADD COLUMN started_at TEXT',
  'ALTER TABLE workouts ADD COLUMN duration_seconds INTEGER',
  'ALTER TABLE workouts ADD COLUMN time_source TEXT',
  'ALTER TABLE workout_set_entries ADD COLUMN recorded_at TEXT',
  "CREATE UNIQUE INDEX workout_running ON workouts(status) WHERE status='draft' AND started_at IS NOT NULL",
];

const _energySchema = [
  'ALTER TABLE workouts ADD COLUMN active_kcal INTEGER',
  'ALTER TABLE workouts ADD COLUMN energy_source TEXT',
  'ALTER TABLE workouts ADD COLUMN energy_weight_g INTEGER',
];

const _schema = [
  'CREATE TABLE body_parts (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE)',
  '''CREATE TABLE exercises (
    id TEXT PRIMARY KEY NOT NULL, body_part_id TEXT NOT NULL REFERENCES body_parts(id),
    name TEXT NOT NULL, UNIQUE(body_part_id, name))''',
  '''CREATE TABLE weight_types (
    id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE,
    input_label TEXT NOT NULL, formula TEXT NOT NULL)''',
  '''CREATE TABLE set_types (
    id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL UNIQUE, pair_count INTEGER NOT NULL CHECK(pair_count > 0),
    assign_exercise_per_slot INTEGER NOT NULL CHECK(assign_exercise_per_slot IN (0,1)
      AND (assign_exercise_per_slot = 0 OR pair_count >= 2)))''',
  '''CREATE TABLE training_templates (
    id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, body_part_id TEXT NOT NULL REFERENCES body_parts(id),
    UNIQUE(body_part_id,name))''',
  '''CREATE TABLE template_exercises (
    id TEXT PRIMARY KEY NOT NULL, template_id TEXT NOT NULL REFERENCES training_templates(id) ON DELETE CASCADE,
    exercise_id TEXT NOT NULL REFERENCES exercises(id), weight_type_id TEXT NOT NULL REFERENCES weight_types(id),
    position INTEGER NOT NULL, next_set_no INTEGER NOT NULL DEFAULT 1, UNIQUE(template_id,position))''',
  '''CREATE TABLE template_sets (
    id TEXT PRIMARY KEY NOT NULL, template_exercise_id TEXT NOT NULL REFERENCES template_exercises(id) ON DELETE CASCADE,
    set_no INTEGER NOT NULL CHECK(set_no > 0), set_type_id TEXT NOT NULL REFERENCES set_types(id),
    pair_count INTEGER NOT NULL CHECK(pair_count > 0), assign_exercise_per_slot INTEGER NOT NULL,
    UNIQUE(template_exercise_id,set_no))''',
  '''CREATE TABLE template_set_slots (
    template_set_id TEXT NOT NULL REFERENCES template_sets(id) ON DELETE CASCADE,
    slot_no INTEGER NOT NULL CHECK(slot_no > 0), exercise_id TEXT NOT NULL REFERENCES exercises(id),
    PRIMARY KEY(template_set_id,slot_no))''',
  '''CREATE TABLE workouts (
    id TEXT PRIMARY KEY NOT NULL, training_date TEXT, title TEXT NOT NULL,
    body_part_id TEXT NOT NULL REFERENCES body_parts(id), status TEXT NOT NULL CHECK(status IN ('draft','completed')),
    source TEXT NOT NULL CHECK(source IN ('manual','template','workout','import')),
    source_template_id TEXT REFERENCES training_templates(id), source_workout_id TEXT REFERENCES workouts(id),
    created_at TEXT NOT NULL, finished_at TEXT,
    CHECK(training_date IS NOT NULL OR source = 'import'))''',
  '''CREATE TABLE workout_exercises (
    id TEXT PRIMARY KEY NOT NULL, workout_id TEXT NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
    exercise_id TEXT NOT NULL REFERENCES exercises(id), exercise_name_snapshot TEXT NOT NULL,
    position INTEGER NOT NULL, next_set_no INTEGER NOT NULL DEFAULT 1,
    reflection TEXT NOT NULL DEFAULT '' CHECK(length(reflection) <= 1000), import_note TEXT NOT NULL DEFAULT '',
    weight_type_id TEXT NOT NULL REFERENCES weight_types(id), weight_type_name_snapshot TEXT NOT NULL,
    weight_input_label_snapshot TEXT NOT NULL, weight_formula_snapshot TEXT NOT NULL,
    UNIQUE(workout_id,position))''',
  '''CREATE TABLE workout_sets (
    id TEXT PRIMARY KEY NOT NULL, workout_exercise_id TEXT NOT NULL REFERENCES workout_exercises(id) ON DELETE CASCADE,
    set_no INTEGER NOT NULL CHECK(set_no > 0), set_type_id TEXT NOT NULL REFERENCES set_types(id),
    set_type_name_snapshot TEXT NOT NULL, pair_count INTEGER NOT NULL CHECK(pair_count > 0),
    assign_exercise_per_slot INTEGER NOT NULL, status TEXT NOT NULL CHECK(status IN ('pending','confirmed','imported')),
    confirmed_at TEXT, UNIQUE(workout_exercise_id,set_no))''',
  '''CREATE TABLE workout_set_entries (
    workout_set_id TEXT NOT NULL REFERENCES workout_sets(id) ON DELETE CASCADE,
    slot_no INTEGER NOT NULL CHECK(slot_no > 0), exercise_id TEXT NOT NULL REFERENCES exercises(id),
    exercise_name_snapshot TEXT NOT NULL, input_weight_g INTEGER CHECK(input_weight_g >= 0),
    reps INTEGER CHECK(reps >= 0), total_weight_g INTEGER CHECK(total_weight_g >= 0),
    weight_scope_status TEXT NOT NULL DEFAULT '明确', result_status TEXT NOT NULL DEFAULT '未填',
    note TEXT NOT NULL DEFAULT '', PRIMARY KEY(workout_set_id,slot_no))''',
  'CREATE TABLE seed_versions (version INTEGER PRIMARY KEY)',
  'CREATE INDEX workout_recent ON workouts(body_part_id,status,training_date,finished_at)',
  'CREATE INDEX workout_entry_exercise ON workout_set_entries(exercise_id,workout_set_id)',
  'CREATE INDEX workout_source_template ON workouts(source_template_id)',
  'CREATE INDEX workout_source_workout ON workouts(source_workout_id)',
  'CREATE INDEX workout_card_exercise ON workout_exercises(exercise_id)',
  'CREATE INDEX workout_card_weight ON workout_exercises(weight_type_id)',
  'CREATE INDEX workout_group_type ON workout_sets(set_type_id)',
  'CREATE INDEX template_card_exercise ON template_exercises(exercise_id)',
  'CREATE INDEX template_card_weight ON template_exercises(weight_type_id)',
  'CREATE INDEX template_group_type ON template_sets(set_type_id)',
  'CREATE INDEX template_slot_exercise ON template_set_slots(exercise_id)',
  ..._timingSchema,
];

// 身高属于单人的基础资料，不随每日测量记录复制。体脂率以 0.01 个百分点为单位。
const _bodySchema = [
  '''CREATE TABLE personal_profile (
    id INTEGER PRIMARY KEY CHECK(id=1),
    height_mm INTEGER NOT NULL CHECK(height_mm>0))''',
  '''CREATE TABLE body_measurements (
    id TEXT PRIMARY KEY NOT NULL, measurement_date TEXT NOT NULL UNIQUE,
    weight_g INTEGER CHECK(weight_g>0),
    body_fat_rate INTEGER CHECK(body_fat_rate BETWEEN 0 AND 10000),
    chest_mm INTEGER CHECK(chest_mm>0), waist_mm INTEGER CHECK(waist_mm>0),
    hip_mm INTEGER CHECK(hip_mm>0), arm_mm INTEGER CHECK(arm_mm>0),
    thigh_mm INTEGER CHECK(thigh_mm>0), calf_mm INTEGER CHECK(calf_mm>0),
    remark TEXT NOT NULL DEFAULT '',
    CHECK(COALESCE(weight_g,body_fat_rate,chest_mm,waist_mm,hip_mm,arm_mm,thigh_mm,calf_mm) IS NOT NULL))''',
  'CREATE INDEX body_latest_weight ON body_measurements(measurement_date) WHERE weight_g IS NOT NULL',
  'CREATE INDEX body_latest_fat ON body_measurements(measurement_date) WHERE body_fat_rate IS NOT NULL',
];
