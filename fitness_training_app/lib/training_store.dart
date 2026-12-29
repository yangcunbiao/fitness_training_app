import 'dart:convert';

import 'database.dart';
import 'formula.dart';

String localDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String utcNow() => DateTime.now().toUtc().toIso8601String();

extension TrainingRow on RowData {
  String str(String name) => this[name] as String;
  String? optionalText(String name) => this[name] as String?;
  int number(String name) => this[name] as int;
  int? optionalInt(String name) => this[name] as int?;
  bool flag(String name) => number(name) == 1;
}

enum TrainingMode {
  workout(
    'workouts',
    'workout_exercises',
    'workout_sets',
    'workout_set_entries',
    'workout',
  ),
  template(
    'training_templates',
    'template_exercises',
    'template_sets',
    'template_set_slots',
    'template',
  );

  const TrainingMode(
    this.parent,
    this.cards,
    this.groups,
    this.slots,
    this.prefix,
  );
  final String parent, cards, groups, slots, prefix;
  String get cardParent => '${prefix}_id';
  String get groupParent => '${prefix}_exercise_id';
  String get slotParent => '${prefix}_set_id';
  bool get isWorkout => this == workout;
}

typedef TrainingGroup = ({RowData group, List<RowData> slots});

class WorkoutTime {
  const WorkoutTime({this.start, this.end, this.durationOnly, this.source});

  factory WorkoutTime.fromRow(RowData row) => WorkoutTime(
    start: readTime(row, 'started_at'),
    end: row['started_at'] == null ? null : readTime(row, 'finished_at'),
    durationOnly: row['started_at'] == null
        ? row.optionalInt('duration_seconds')
        : null,
    source: row.optionalText('time_source'),
  );

  static DateTime? readTime(RowData row, String key) {
    final value = row.optionalText(key);
    return value == null ? null : DateTime.parse(value).toLocal();
  }

  final DateTime? start, end;
  final int? durationOnly;
  final String? source;

  int? get seconds => start != null && end != null
      ? end!.difference(start!).inSeconds
      : durationOnly;

  void validate() {
    if ((start == null) != (end == null)) {
      throw const FormatException('请同时填写开始和结束时间，或只填写时长');
    }
    if (start != null && end!.isBefore(start!)) {
      throw const FormatException('结束时间不能早于开始时间，跨天请调整日期');
    }
    if (end != null && end!.isAfter(DateTime.now())) {
      throw const FormatException('结束时间不能晚于当前时间');
    }
    if (durationOnly != null && durationOnly! < 0) {
      throw const FormatException('训练时长不能为负数');
    }
  }
}

class WorkoutEnergy {
  const WorkoutEnergy({this.manualKcal, this.weightGrams});

  factory WorkoutEnergy.fromRow(RowData row) => WorkoutEnergy(
    manualKcal: row['energy_source'] == 'manual'
        ? row.optionalInt('active_kcal')
        : null,
    weightGrams: row.optionalInt('energy_weight_g'),
  );

  static const met = 5;
  final int? manualKcal, weightGrams;

  int? activeKcal(int? seconds) {
    final manual = manualKcal;
    if (manual != null) {
      if (manual < 0) throw const FormatException('活动消耗不能为负数');
      return manual;
    }
    final grams = weightGrams;
    if (grams == null || seconds == null || seconds <= 0) return null;
    if (grams <= 0) throw const FormatException('体重必须大于 0');
    // 固定 5 MET，减去静息的 1 MET。按秒计算，最终四舍五入为整千卡。
    return ((met - 1) * 3.5 * grams * seconds / (1000 * 200 * 60)).round();
  }
}

class TrainingStore {
  TrainingStore(this.db);
  final TrainingDatabase db;

  Future<void> seed(String json) => db.transaction(() async {
    if ((await db.rows('SELECT version FROM seed_versions WHERE version = 1'))
        .isNotEmpty) {
      return;
    }
    final data = jsonDecode(json) as Map<String, dynamic>;
    final catalog = (data['catalog'] as List).cast<Map<String, dynamic>>();
    final parts = <String, String>{};
    for (final part in (data['parts'] as List).cast<String>()) {
      parts[part] = TrainingDatabase.id();
      await db.insert('body_parts', {'id': parts[part], 'name': part});
    }
    for (final item in catalog) {
      await db.insert('exercises', {
        'id': item['id'],
        'name': item['name'],
        'body_part_id': parts[item['part']],
      });
    }
    const weights = [
      ('barbell', '杠铃单边', '杠铃单边重量', '填写重量*2+20'),
      ('side', '单边', '单边重量', '填写重量*2'),
      ('total', '总重', '总重', '填写重量'),
    ];
    for (final (id, name, label, formula) in weights) {
      await db.insert('weight_types', {
        'id': id,
        'name': name,
        'input_label': label,
        'formula': formula,
      });
    }
    final types = <String, String>{'正常组': 'normal', '二重量递减组': 'drop-2'};
    await _insertType('normal', '正常组', 1, false);
    await _insertType('drop-2', '二重量递减组', 2, false);
    for (final history
        in (data['history'] as List).cast<Map<String, dynamic>>()) {
      final date = history['date'] as String;
      final id = history['id'] as String;
      await db.insert('workouts', {
        'id': id,
        'training_date': date.isEmpty ? null : date,
        'title': history['title'],
        'body_part_id': parts[history['part']],
        'status': 'completed',
        'source': 'import',
        'created_at': utcNow(),
      });
      final items = (history['items'] as List).cast<Map<String, dynamic>>();
      for (final (index, item) in items.indexed) {
        final groups = (item['groups'] as List).cast<Map<String, dynamic>>();
        final actionId = item['actionId'] as String;
        final card = await _insertCard(
          TrainingMode.workout,
          id,
          actionId,
          item['weightType'] as String,
          index + 1,
          id: item['id'] as String,
          importNote: (item['note'] as String?) ?? '',
        );
        var nextNumber = 1;
        for (final group in groups) {
          final type = group['type'] as Map<String, dynamic>;
          final name = type['name'] as String;
          final count = type['count'] as int;
          final compound = type['compound'] == true;
          if (!types.containsKey(name)) {
            final typeId = TrainingDatabase.id();
            await _insertType(typeId, name, count, compound);
            types[name] = typeId;
          }
          final segments = (group['segments'] as List)
              .cast<Map<String, dynamic>>();
          final number = group['no'] as int;
          if (number >= nextNumber) nextNumber = number + 1;
          final groupId = await _insertGroup(
            TrainingMode.workout,
            card,
            number,
            types[name]!,
            name,
            count,
            compound,
            status: 'imported',
          );
          for (var index = 0; index < count; index++) {
            final segment = index < segments.length
                ? segments[index]
                : <String, dynamic>{};
            final weight = segment['weight'] is num
                ? ((segment['weight'] as num) * 1000).round()
                : null;
            final reps = segment['reps'] is int ? segment['reps'] as int : null;
            final note = (segment['note'] as String?) ?? '';
            final originalScope = item['sourceScope'] as String;
            final scope = originalScope == '自重／额外负重'
                ? (weight == 0 ? '自重' : '额外负重')
                : originalScope;
            final formula = (await weightType(item['weightType'] as String))
                .str('formula');
            final total = scope == '待确认' || scope == '自重' || weight == null
                ? null
                : (weightInKg(formula, weight / 1000) * 1000).round();
            await _insertSlot(
              TrainingMode.workout,
              groupId,
              index + 1,
              (segment['exerciseId'] as String?) ?? actionId,
              weight: weight,
              reps: reps,
              total: total,
              scope: scope,
              note: note,
              result: note.contains('力竭') && reps == null ? '力竭未记次数' : null,
            );
          }
        }
        await _setNextNumber(TrainingMode.workout, card, nextNumber);
      }
    }
    await db.insert('seed_versions', {'version': 1});
  });

  Future<List<RowData>> parts() =>
      db.rows('SELECT * FROM body_parts ORDER BY rowid');
  Future<List<RowData>> exercises([String? part]) => db.rows(
    part == null
        ? 'SELECT * FROM exercises ORDER BY rowid'
        : 'SELECT * FROM exercises WHERE body_part_id = ? ORDER BY rowid',
    [?part],
  );
  Future<List<RowData>> weights() =>
      db.rows('SELECT * FROM weight_types ORDER BY rowid');
  Future<List<RowData>> types() =>
      db.rows('SELECT * FROM set_types ORDER BY rowid');
  Future<RowData> weightType(String id) =>
      db.one('SELECT * FROM weight_types WHERE id = ?', [id]);
  Future<RowData> setType(String id) =>
      db.one('SELECT * FROM set_types WHERE id = ?', [id]);
  Future<RowData> exercise(String id) =>
      db.one('SELECT * FROM exercises WHERE id = ?', [id]);
  Future<List<RowData>> drafts() => db.rows(
    "SELECT * FROM workouts WHERE status = 'draft' ORDER BY created_at DESC, id DESC",
  );

  Future<List<RowData>> completedWorkouts() => db.rows(
    'SELECT w.*, p.name AS part, '
    '(SELECT COUNT(*) FROM workout_exercises x WHERE x.workout_id=w.id) AS exercise_count '
    "FROM workouts w JOIN body_parts p ON p.id=w.body_part_id WHERE w.status='completed' "
    'ORDER BY w.training_date DESC, w.finished_at DESC, w.rowid DESC, w.id DESC',
  );

  Future<List<({RowData card, List<TrainingGroup> groups})>>
  completedWorkoutDetails(String id) => db.transaction(() async {
    await _requireCompletedWorkout(id);
    const mode = TrainingMode.workout;
    return [
      for (final card in await cards(mode, id))
        (card: card, groups: await groups(mode, card.str('id'))),
    ];
  });

  Future<void> deleteCompletedWorkout(String id) => db.transaction(() async {
    await _requireCompletedWorkout(id);
    // Copies have their own cards and sets. Detach their source before deleting it.
    await db.customStatement(
      'UPDATE workouts SET source_workout_id=NULL WHERE source_workout_id=?',
      [id],
    );
    await db.customStatement(
      "DELETE FROM workouts WHERE id=? AND status='completed'",
      [id],
    );
  });

  Future<void> _requireCompletedWorkout(String id) async {
    final rows = await db.rows(
      "SELECT id FROM workouts WHERE id=? AND status='completed'",
      [id],
    );
    if (rows.isEmpty) throw const FormatException('这条历史训练记录已不存在');
  }

  Future<List<RowData>> history(String part) => db.rows(
    "SELECT * FROM workouts WHERE body_part_id = ? AND status = 'completed' "
    'ORDER BY training_date DESC, finished_at DESC, rowid DESC, id DESC',
    [part],
  );
  Future<List<RowData>> templates(String part) => db.rows(
    'SELECT t.* FROM training_templates t WHERE t.body_part_id = ? '
    'AND EXISTS (SELECT 1 FROM template_exercises x WHERE x.template_id=t.id) '
    'AND NOT EXISTS (SELECT 1 FROM template_exercises x WHERE x.template_id=t.id AND NOT EXISTS '
    '(SELECT 1 FROM template_sets g WHERE g.template_exercise_id=x.id)) ORDER BY t.name',
    [part],
  );
  Future<RowData> session(TrainingMode mode, String id) => db.one(
    'SELECT s.*, p.name AS part FROM ${mode.parent} s '
    'JOIN body_parts p ON p.id=s.body_part_id WHERE s.id=?',
    [id],
  );
  Future<List<RowData>> cards(TrainingMode mode, String id) => db.rows(
    'SELECT x.*, e.name exercise_name, '
    '(SELECT COUNT(*) FROM ${mode.groups} g WHERE g.${mode.groupParent}=x.id) AS group_count, '
    "${mode.isWorkout ? "(SELECT COUNT(*) FROM workout_sets g WHERE g.workout_exercise_id=x.id AND g.status='confirmed')" : '0'} AS confirmed_count "
    'FROM ${mode.cards} x JOIN exercises e ON e.id = x.exercise_id '
    'WHERE x.${mode.cardParent} = ? ORDER BY x.position',
    [id],
  );
  Future<List<TrainingGroup>> groups(TrainingMode mode, String id) async {
    final groups = await db.rows(
      'SELECT * FROM ${mode.groups} WHERE ${mode.groupParent} = ? ORDER BY set_no',
      [id],
    );
    return [
      for (final group in groups)
        (
          group: group,
          slots: await db.rows(
            'SELECT * FROM ${mode.slots} WHERE ${mode.slotParent} = ? ORDER BY slot_no',
            [group.str('id')],
          ),
        ),
    ];
  }

  String _required(String value) {
    value = value.trim();
    if (value.isEmpty) throw const FormatException('请填写名称');
    return value;
  }

  Future<void> addPart(String name) => db.insert('body_parts', {
    'id': TrainingDatabase.id(),
    'name': _required(name),
  });
  Future<void> addExercise(String part, String name) => db.insert('exercises', {
    'id': TrainingDatabase.id(),
    'body_part_id': part,
    'name': _required(name),
  });
  Future<void> addWeight(String name, String label, String formula) async {
    validateFormula(formula);
    await db.insert('weight_types', {
      'id': TrainingDatabase.id(),
      'name': _required(name),
      'input_label': _required(label),
      'formula': formula.trim(),
    });
  }

  Future<void> addType(String name, int count, bool compound) {
    if (count < (compound ? 2 : 1) || count > 100) {
      throw FormatException(compound ? '复合组需要 2 至 100 对' : '请输入 1 至 100 对');
    }
    return _insertType(TrainingDatabase.id(), _required(name), count, compound);
  }

  Future<void> _insertType(String id, String name, int count, bool compound) =>
      db.insert('set_types', {
        'id': id,
        'name': name,
        'pair_count': count,
        'assign_exercise_per_slot': compound ? 1 : 0,
      });

  Future<String> createTemplate(String part, String name) async {
    final id = TrainingDatabase.id();
    await db.insert('training_templates', {
      'id': id,
      'name': _required(name),
      'body_part_id': part,
    });
    return id;
  }

  /// 将已完成训练的结构另存为新模板，不带重量、次数和心得。
  Future<String> saveWorkoutAsTemplate(String workout, String name) =>
      db.transaction(() async {
        await _requireCompletedWorkout(workout);
        const origin = TrainingMode.workout;
        const target = TrainingMode.template;
        final part = (await session(origin, workout)).str('body_part_id');
        final id = await createTemplate(part, name);
        var position = 0;
        for (final old in await cards(origin, workout)) {
          final sourceGroups = await groups(origin, old.str('id'));
          // 模板要求每个动作至少一组，没有组的动作不复制。
          if (sourceGroups.isEmpty) continue;
          final card = await _insertCard(
            target,
            id,
            old.str('exercise_id'),
            old.str('weight_type_id'),
            ++position,
          );
          for (final source in sourceGroups) {
            final group = source.group;
            final groupId = await _insertGroup(
              target,
              card,
              group.number('set_no'),
              group.str('set_type_id'),
              group.str('set_type_name_snapshot'),
              group.number('pair_count'),
              group.flag('assign_exercise_per_slot'),
            );
            for (final slot in source.slots) {
              await _insertSlot(
                target,
                groupId,
                slot.number('slot_no'),
                slot.str('exercise_id'),
              );
            }
          }
          await _setNextNumber(target, card, old.number('next_set_no'));
        }
        if (position == 0) throw const FormatException('这场训练没有可保存的组');
        await validateTemplate(id);
        return id;
      });

  Future<String> createWorkout(
    String part,
    String title,
    String date, {
    TrainingMode? sourceMode,
    String? sourceId,
  }) => db.transaction(() async {
    final now = DateTime.now();
    final timed = date == localDate(now);
    if (timed) {
      final running = await db.rows(
        "SELECT title FROM workouts WHERE status='draft' AND started_at IS NOT NULL LIMIT 1",
      );
      if (running.isNotEmpty) {
        throw FormatException('「${running.first.str('title')}」正在计时，请从首页进入并完成训练');
      }
    }
    final id = TrainingDatabase.id();
    final partName = (await db.one('SELECT name FROM body_parts WHERE id = ?', [
      part,
    ])).str('name');
    await db.insert('workouts', {
      'id': id,
      'training_date': date,
      'title': title.trim().isEmpty ? '$partName训练' : title.trim(),
      'body_part_id': part,
      'status': 'draft',
      'source': 'manual',
      'created_at': now.toUtc().toIso8601String(),
      if (timed) 'started_at': now.toUtc().toIso8601String(),
    });
    if (sourceMode != null && sourceId != null) {
      await _replaceWorkoutSource(id, part, sourceMode, sourceId);
    }
    return id;
  });

  Future<void> reviseWorkout(
    String id,
    String part,
    String title,
    String date, {
    required bool replace,
    TrainingMode? sourceMode,
    String? sourceId,
  }) => db.transaction(() async {
    final current = await session(TrainingMode.workout, id);
    if (current.str('status') != 'draft') throw const FormatException('训练已完成');
    if (current.str('body_part_id') != part && !replace) {
      throw const FormatException('切换部位需要重新选择来源');
    }
    final partName = (await db.one('SELECT name FROM body_parts WHERE id = ?', [
      part,
    ])).str('name');
    await db.customStatement(
      'UPDATE workouts SET body_part_id=?, title=?, training_date=?, started_at=? WHERE id=?',
      [
        part, title.trim().isEmpty ? '$partName训练' : title.trim(), date,
        date == current['training_date'] ? current['started_at'] : null,
        id,
      ],
    );
    if (replace) await _replaceWorkoutSource(id, part, sourceMode, sourceId);
  });

  Future<void> _replaceWorkoutSource(
    String id,
    String part,
    TrainingMode? origin,
    String? originId,
  ) async {
    await db.customStatement(
      'DELETE FROM workout_exercises WHERE workout_id = ?',
      [id],
    );
    await db.customStatement(
      'UPDATE workouts SET source=?, source_template_id=?, source_workout_id=? WHERE id=?',
      [
        origin?.prefix ?? 'manual',
        origin == TrainingMode.template ? originId : null,
        origin == TrainingMode.workout ? originId : null,
        id,
      ],
    );
    if (origin == null || originId == null) return;
    final parent = await session(origin, originId);
    if (parent.str('body_part_id') != part ||
        (origin.isWorkout && parent.str('status') != 'completed')) {
      throw const FormatException('请选择同部位的模板或已完成训练');
    }
    if (!origin.isWorkout) await validateTemplate(originId);
    for (final old in await cards(origin, originId)) {
      const target = TrainingMode.workout;
      final card = await _insertCard(
        target,
        id,
        old.str('exercise_id'),
        old.str('weight_type_id'),
        old.number('position'),
        snapshot: origin.isWorkout ? old : null,
      );
      for (final source in await groups(origin, old.str('id'))) {
        final group = source.group;
        final typeId = group.str('set_type_id');
        final name = origin.isWorkout
            ? group.str('set_type_name_snapshot')
            : (await setType(typeId)).str('name');
        final groupId = await _insertGroup(
          target,
          card,
          group.number('set_no'),
          typeId,
          name,
          group.number('pair_count'),
          group.flag('assign_exercise_per_slot'),
        );
        for (final slot in source.slots) {
          await _insertSlot(
            target,
            groupId,
            slot.number('slot_no'),
            slot.str('exercise_id'),
            weight: origin.isWorkout
                ? slot.optionalInt('input_weight_g')
                : null,
            reps: origin.isWorkout ? slot.optionalInt('reps') : null,
            scope: origin.isWorkout ? slot.str('weight_scope_status') : '明确',
            exerciseName: origin.isWorkout
                ? slot.str('exercise_name_snapshot')
                : null,
          );
        }
      }
      await _setNextNumber(target, card, old.number('next_set_no'));
    }
  }

  Future<String> _insertCard(
    TrainingMode mode,
    String parent,
    String exerciseId,
    String weightId,
    int position, {
    String? id,
    RowData? snapshot,
    String importNote = '',
  }) async {
    id ??= TrainingDatabase.id();
    final exerciseRow = await exercise(exerciseId);
    final weight = await weightType(weightId);
    await db.insert(mode.cards, {
      'id': id,
      mode.cardParent: parent,
      'exercise_id': exerciseId,
      'weight_type_id': weightId,
      'position': position,
      if (mode.isWorkout) ...{
        'exercise_name_snapshot':
            snapshot?.str('exercise_name_snapshot') ?? exerciseRow.str('name'),
        'weight_type_name_snapshot':
            snapshot?.str('weight_type_name_snapshot') ?? weight.str('name'),
        'weight_input_label_snapshot':
            snapshot?.str('weight_input_label_snapshot') ??
            weight.str('input_label'),
        'weight_formula_snapshot':
            snapshot?.str('weight_formula_snapshot') ?? weight.str('formula'),
        'import_note': importNote,
      },
    });
    return id;
  }

  Future<void> _setNextNumber(TrainingMode mode, String card, int next) =>
      db.customStatement(
        'UPDATE ${mode.cards} SET next_set_no = ? WHERE id = ?',
        [next, card],
      );

  Future<String> _insertGroup(
    TrainingMode mode,
    String card,
    int number,
    String typeId,
    String typeName,
    int count,
    bool compound, {
    String status = 'pending',
  }) async {
    final id = TrainingDatabase.id();
    await db.insert(mode.groups, {
      'id': id,
      mode.groupParent: card,
      'set_no': number,
      'set_type_id': typeId,
      'pair_count': count,
      'assign_exercise_per_slot': compound ? 1 : 0,
      if (mode.isWorkout) ...{
        'set_type_name_snapshot': typeName,
        'status': status,
      },
    });
    return id;
  }

  Future<void> _insertSlot(
    TrainingMode mode,
    String group,
    int slot,
    String exerciseId, {
    int? weight,
    int? reps,
    int? total,
    String scope = '明确',
    String note = '',
    String? result,
    String? exerciseName,
  }) async {
    await db.insert(mode.slots, {
      mode.slotParent: group,
      'slot_no': slot,
      'exercise_id': exerciseId,
      if (mode.isWorkout) ...{
        'exercise_name_snapshot':
            exerciseName ?? (await exercise(exerciseId)).str('name'),
        'input_weight_g': weight,
        'reps': reps,
        'total_weight_g': total,
        'weight_scope_status': scope,
        'result_status': result ?? _result(weight, reps),
        'note': note,
      },
    });
  }

  String _result(int? weight, int? reps) =>
      reps != null ? '有次数' : (weight != null ? '部分填写' : '未填');

  Future<RowData> _editableCard(TrainingMode mode, String id) async {
    final row = await db.one(
      'SELECT x.*, p.body_part_id ${mode.isWorkout ? ', p.status AS parent_status' : ''} '
      'FROM ${mode.cards} x JOIN ${mode.parent} p ON p.id=x.${mode.cardParent} WHERE x.id=?',
      [id],
    );
    if (mode.isWorkout && row.str('parent_status') != 'draft') {
      throw const FormatException('训练已完成');
    }
    return row;
  }

  Future<RowData> _editableGroup(TrainingMode mode, String id) async {
    final group = await db.one('SELECT * FROM ${mode.groups} WHERE id=?', [id]);
    await _editableCard(mode, group.str(mode.groupParent));
    return group;
  }

  Future<void> _checkExercise(String exerciseId, String part) async {
    if ((await exercise(exerciseId)).str('body_part_id') != part) {
      throw const FormatException('动作必须属于当前训练部位');
    }
  }

  Future<String> addCard(
    TrainingMode mode,
    String parent,
    String exerciseId,
  ) => db.transaction(() async {
    final record = await session(mode, parent);
    if (mode.isWorkout && record.str('status') != 'draft') {
      throw const FormatException('训练已完成');
    }
    await _checkExercise(exerciseId, record.str('body_part_id'));
    final pos = (await db.one(
      'SELECT COALESCE(MAX(position),0)+1 AS pos FROM ${mode.cards} WHERE ${mode.cardParent} = ?',
      [parent],
    )).number('pos');
    final id = await _insertCard(mode, parent, exerciseId, 'total', pos);
    await _appendGroup(mode, id);
    return id;
  });

  Future<void> addGroup(TrainingMode mode, String card) =>
      db.transaction(() => _appendGroup(mode, card));

  Future<void> _appendGroup(TrainingMode mode, String cardId) async {
    final card = await _editableCard(mode, cardId);
    final existing = await groups(mode, cardId);
    final previous = existing.isEmpty ? null : existing.last;
    final typeId = previous?.group.str('set_type_id') ?? 'normal';
    final type = await setType(typeId);
    final count =
        previous?.group.number('pair_count') ?? type.number('pair_count');
    final compound =
        previous?.group.flag('assign_exercise_per_slot') ??
        type.flag('assign_exercise_per_slot');
    final name = mode.isWorkout
        ? previous?.group.optionalText('set_type_name_snapshot') ??
              type.str('name')
        : type.str('name');
    final number = card.number('next_set_no');
    final id = await _insertGroup(
      mode,
      cardId,
      number,
      typeId,
      name,
      count,
      compound,
    );
    for (var index = 0; index < count; index++) {
      await _insertSlot(
        mode,
        id,
        index + 1,
        previous?.slots[index].str('exercise_id') ?? card.str('exercise_id'),
      );
    }
    await _setNextNumber(mode, cardId, number + 1);
  }

  Future<void> deleteGroup(TrainingMode mode, String id) =>
      db.transaction(() async {
        await _editableGroup(mode, id);
        await db.customStatement('DELETE FROM ${mode.groups} WHERE id=?', [id]);
      });

  Future<void> changeType(
    TrainingMode mode,
    String id,
    String typeId,
  ) => db.transaction(() async {
    final group = await _editableGroup(mode, id);
    final card = await _editableCard(mode, group.str(mode.groupParent));
    final type = await setType(typeId);
    final count = type.number('pair_count');
    final compound = type.flag('assign_exercise_per_slot');
    final oldCount = group.number('pair_count');
    if (count < oldCount) {
      await db.customStatement(
        'DELETE FROM ${mode.slots} WHERE ${mode.slotParent}=? AND slot_no>?',
        [id, count],
      );
    }
    for (var index = oldCount + 1; index <= count; index++) {
      await _insertSlot(mode, id, index, card.str('exercise_id'));
    }
    if (!compound) {
      await db.customStatement(
        'UPDATE ${mode.slots} SET exercise_id=? '
        "${mode.isWorkout ? ', exercise_name_snapshot=?' : ''} WHERE ${mode.slotParent}=?",
        [
          card.str('exercise_id'),
          if (mode.isWorkout) card.str('exercise_name_snapshot'),
          id,
        ],
      );
    }
    await db.customStatement(
      'UPDATE ${mode.groups} SET set_type_id=?, pair_count=?, assign_exercise_per_slot=? '
      "${mode.isWorkout ? ', set_type_name_snapshot=?' : ''} WHERE id=?",
      [
        typeId,
        count,
        compound ? 1 : 0,
        if (mode.isWorkout) type.str('name'),
        id,
      ],
    );
    if (mode.isWorkout) await _markPending(id);
  });

  Future<void> changeSlotAction(
    TrainingMode mode,
    String groupId,
    int number,
    String exerciseId,
  ) => db.transaction(() async {
    final group = await _editableGroup(mode, groupId);
    if (!group.flag('assign_exercise_per_slot')) {
      throw const FormatException('该组使用主动作');
    }
    final card = await _editableCard(mode, group.str(mode.groupParent));
    await _checkExercise(exerciseId, card.str('body_part_id'));
    await db.customStatement(
      'UPDATE ${mode.slots} SET exercise_id=? '
      "${mode.isWorkout ? ', exercise_name_snapshot=?' : ''} WHERE ${mode.slotParent}=? AND slot_no=?",
      [
        exerciseId,
        if (mode.isWorkout) (await exercise(exerciseId)).str('name'),
        groupId,
        number,
      ],
    );
    if (mode.isWorkout) await _markPending(groupId);
  });

  Future<void> changeCard(
    TrainingMode mode,
    String cardId, {
    String? exerciseId,
    String? weightId,
  }) => db.transaction(() async {
    final card = await _editableCard(mode, cardId);
    if (exerciseId != null && exerciseId != card.str('exercise_id')) {
      await _checkExercise(exerciseId, card.str('body_part_id'));
      final name = (await exercise(exerciseId)).str('name');
      await db.customStatement(
        'UPDATE ${mode.cards} SET exercise_id=? '
        "${mode.isWorkout ? ', exercise_name_snapshot=?' : ''} WHERE id=?",
        [exerciseId, if (mode.isWorkout) name, cardId],
      );
      for (final entry in await groups(mode, cardId)) {
        final group = entry.group;
        final groupId = group.str('id');
        if (group.flag('assign_exercise_per_slot')) continue;
        await db.customStatement(
          'UPDATE ${mode.slots} SET exercise_id=? '
          "${mode.isWorkout ? ', exercise_name_snapshot=?' : ''} WHERE ${mode.slotParent}=?",
          [exerciseId, if (mode.isWorkout) name, groupId],
        );
        if (mode.isWorkout) await _markPending(groupId);
      }
    }
    if (weightId != null && weightId != card.str('weight_type_id')) {
      final weight = await weightType(weightId);
      await db.customStatement(
        'UPDATE ${mode.cards} SET weight_type_id=? '
        "${mode.isWorkout ? ', weight_type_name_snapshot=?, weight_input_label_snapshot=?, weight_formula_snapshot=?' : ''} WHERE id=?",
        [
          weightId,
          if (mode.isWorkout) ...[
            weight.str('name'),
            weight.str('input_label'),
            weight.str('formula'),
          ],
          cardId,
        ],
      );
      if (mode.isWorkout) {
        for (final entry in await groups(mode, cardId)) {
          final groupId = entry.group.str('id');
          await db.customStatement(
            "UPDATE workout_set_entries SET weight_scope_status='明确' "
            "WHERE workout_set_id=? AND weight_scope_status NOT IN ('自重','额外负重')",
            [groupId],
          );
          await _markPending(groupId);
        }
      }
    }
  });

  Future<void> _markPending(String groupId) async {
    await db.customStatement(
      "UPDATE workout_sets SET status='pending', confirmed_at=NULL WHERE id=?",
      [groupId],
    );
    await db.customStatement(
      'UPDATE workout_set_entries SET total_weight_g=NULL WHERE workout_set_id=?',
      [groupId],
    );
  }

  Future<void> saveEntry(
    String group,
    int slot, {
    required int? weight,
    required int? reps,
    DateTime? recordedAt,
  }) => db.transaction(() async {
    await _editableGroup(TrainingMode.workout, group);
    final previous = await db.one(
      'SELECT input_weight_g,reps FROM workout_set_entries '
      'WHERE workout_set_id=? AND slot_no=?',
      [group, slot],
    );
    if (weight == previous.optionalInt('input_weight_g') &&
        reps == previous.optionalInt('reps')) {
      return;
    }
    await db.customStatement(
      'UPDATE workout_set_entries SET input_weight_g=?, reps=?, result_status=?, recorded_at=? '
      'WHERE workout_set_id=? AND slot_no=?',
      [
        weight, reps, _result(weight, reps),
        weight == null && reps == null
            ? null
            : (recordedAt ?? DateTime.now()).toUtc().toIso8601String(),
        group, slot,
      ],
    );
    await _markPending(group);
  });

  Future<void> confirmGroup(String id) => db.transaction(() async {
    final group = await _editableGroup(TrainingMode.workout, id);
    final card = await _editableCard(
      TrainingMode.workout,
      group.str('workout_exercise_id'),
    );
    final slots = await db.rows(
      'SELECT * FROM workout_set_entries WHERE workout_set_id=? ORDER BY slot_no',
      [id],
    );
    await _validateGroup(group, slots, card, card.str('body_part_id'));
    for (final (index, slot) in slots.indexed) {
      final weight = slot.optionalInt('input_weight_g');
      final reps = slot.optionalInt('reps');
      final scope = slot.str('weight_scope_status');
      if (reps == null || (weight == null && scope != '自重')) {
        throw const FormatException('请填写这一组每对的重量与次数');
      }
      final total = scope == '待确认' || scope == '自重' || weight == null
          ? null
          : (weightInKg(card.str('weight_formula_snapshot'), weight / 1000) *
                    1000)
                .round();
      await db.customStatement(
        'UPDATE workout_set_entries SET total_weight_g=? WHERE workout_set_id=? AND slot_no=?',
        [total, id, index + 1],
      );
    }
    await db.customStatement(
      "UPDATE workout_sets SET status='confirmed', confirmed_at=? WHERE id=?",
      [utcNow(), id],
    );
  });

  Future<void> validateTemplate(String id) => db.transaction(() async {
    const mode = TrainingMode.template;
    final part = (await session(mode, id)).str('body_part_id');
    final templateCards = await cards(mode, id);
    if (templateCards.isEmpty) throw const FormatException('请先添加动作');
    for (final card in templateCards) {
      await _checkExercise(card.str('exercise_id'), part);
      final cardGroups = await groups(mode, card.str('id'));
      if (cardGroups.isEmpty) {
        throw const FormatException('请给每个模板动作配置至少一组');
      }
      for (final entry in cardGroups) {
        await _validateGroup(entry.group, entry.slots, card, part);
      }
    }
  });

  Future<void> _validateGroup(
    RowData group,
    List<RowData> slots,
    RowData card,
    String part,
  ) async {
    if (slots.length != group.number('pair_count')) {
      throw const FormatException('组配置不完整');
    }
    for (final (index, slot) in slots.indexed) {
      final exerciseId = slot.str('exercise_id');
      await _checkExercise(exerciseId, part);
      if (slot.number('slot_no') != index + 1 ||
          (!group.flag('assign_exercise_per_slot') &&
              exerciseId != card.str('exercise_id'))) {
        throw const FormatException('组内动作配置不完整');
      }
    }
  }

  Future<void> changeScope(String group, int slot, String scope) =>
      db.transaction(() async {
        const scopes = {'明确', '待确认', '自重', '额外负重'};
        if (!scopes.contains(scope)) throw const FormatException('请选择重量口径');
        await _editableGroup(TrainingMode.workout, group);
        await db.customStatement(
          'UPDATE workout_set_entries SET weight_scope_status=? WHERE workout_set_id=? AND slot_no=?',
          [scope, group, slot],
        );
        await _markPending(group);
      });

  Future<void> reflection(String cardId, String text) => db.transaction(
    () async {
      await _editableCard(TrainingMode.workout, cardId);
      if (text.runes.length > 1000) throw const FormatException('心得最多 1,000 字');
      await db.customStatement(
        'UPDATE workout_exercises SET reflection=? WHERE id=?',
        [text, cardId],
      );
    },
  );

  Future<void> deleteCard(TrainingMode mode, String cardId) =>
      db.transaction(() async {
        await _editableCard(mode, cardId);
        await db.customStatement('DELETE FROM ${mode.cards} WHERE id=?', [
          cardId,
        ]);
      });

  Future<void> moveCard(
    TrainingMode mode,
    String parent,
    String cardId,
    int direction,
  ) => db.transaction(() async {
    await _editableCard(mode, cardId);
    final ordered = await cards(mode, parent);
    final index = ordered.indexWhere((row) => row.str('id') == cardId);
    final otherIndex = index + direction;
    if (index < 0 || otherIndex < 0 || otherIndex >= ordered.length) return;
    final other = ordered[otherIndex];
    final position = ordered[index].number('position');
    final otherPosition = other.number('position');
    final sql = 'UPDATE ${mode.cards} SET position=? WHERE id=?';
    await db.customStatement(sql, [0, cardId]);
    await db.customStatement(sql, [position, other.str('id')]);
    await db.customStatement(sql, [otherPosition, cardId]);
  });

  Future<int> pendingCount(String workout) async => (await db.one(
    "SELECT COUNT(*) AS count FROM workout_sets g JOIN workout_exercises x "
    "ON x.id=g.workout_exercise_id WHERE x.workout_id=? AND g.status='pending'",
    [workout],
  )).number('count');

  Future<void> cancelEmptyTimer(String workout) => db.customStatement(
    "UPDATE workouts SET started_at=NULL WHERE id=? AND status='draft' "
    'AND NOT EXISTS (SELECT 1 FROM workout_exercises WHERE workout_id=workouts.id)',
    [workout],
  );

  Future<DateTime?> lastEntryTime(String workout) async {
    final row = await db.one(
      'SELECT MAX(e.recorded_at) AS last_entry FROM workout_exercises x '
      'JOIN workout_sets g ON g.workout_exercise_id=x.id '
      'JOIN workout_set_entries e ON e.workout_set_id=g.id WHERE x.workout_id=?',
      [workout],
    );
    return WorkoutTime.readTime(row, 'last_entry');
  }

  Future<int?> energyWeight(String? date) async {
    if (date == null) return null;
    final rows = await db.rows(
      'SELECT weight_g FROM body_measurements '
      'WHERE weight_g IS NOT NULL AND measurement_date<=? '
      'ORDER BY measurement_date DESC LIMIT 1',
      [date],
    );
    return rows.firstOrNull?.optionalInt('weight_g');
  }

  Future<void> finish(
    String workout, {
    WorkoutTime? time,
    WorkoutEnergy? energy,
  }) =>
      db.transaction(() async {
        final row = await session(TrainingMode.workout, workout);
        if (row['status'] != 'draft') throw const FormatException('训练已完成');
        final start = WorkoutTime.readTime(row, 'started_at');
        final result = time ?? (start == null
            ? const WorkoutTime()
            : WorkoutTime(start: start, end: DateTime.now(), source: 'auto'));
        await _saveSummary(row, result, energy);
      });

  Future<void> editCompletedTime(
    String workout,
    WorkoutTime time, {
    WorkoutEnergy? energy,
  }) =>
      db.transaction(() async {
        await _requireCompletedWorkout(workout);
        final row = await session(TrainingMode.workout, workout);
        await _saveSummary(row, time, energy);
      });

  Future<void> _saveSummary(
    RowData row,
    WorkoutTime time,
    WorkoutEnergy? energy,
  ) async {
    time.validate();
    final date = time.start == null
        ? row.optionalText('training_date')
        : localDate(time.start!.toLocal());
    final previous = WorkoutEnergy.fromRow(row);
    // 同一天改时长时使用保存的体重快照，手填热量不随时长变化。
    final manual = energy == null ? previous.manualKcal : energy.manualKcal;
    final snapshot = date == row['training_date'] ? previous.weightGrams : null;
    final grams = manual != null || time.seconds == null
        ? null
        : energy != null
        ? energy.weightGrams
        : snapshot ?? await energyWeight(date);
    final kcal = WorkoutEnergy(
      manualKcal: manual,
      weightGrams: grams,
    ).activeKcal(time.seconds);
    await db.customStatement(
      "UPDATE workouts SET status='completed', started_at=?, finished_at=?, "
      'duration_seconds=?, time_source=?, training_date=?, '
      'active_kcal=?, energy_source=?, energy_weight_g=? WHERE id=?',
      [
        time.start?.toUtc().toIso8601String(),
        time.end?.toUtc().toIso8601String(),
        time.seconds,
        time.seconds == null ? null : time.source,
        date,
        kcal,
        kcal == null ? null : (manual == null ? 'met5' : 'manual'),
        kcal == null ? null : grams,
        row.str('id'),
      ],
    );
  }

  Future<RowData?> lastAction(
    String workout,
    String part,
    String exerciseId,
  ) async {
    final rows = await db.rows(
      'SELECT x.*, w.title, w.training_date FROM workout_exercises x '
      "JOIN workouts w ON w.id=x.workout_id WHERE w.status='completed' AND w.body_part_id=? "
      'AND w.id<>? AND x.exercise_id=? ORDER BY w.training_date DESC, w.finished_at DESC, w.rowid DESC, x.position LIMIT 1',
      [part, workout, exerciseId],
    );
    return rows.firstOrNull;
  }
}
