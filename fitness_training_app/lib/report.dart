import 'dart:typed_data';

import 'package:excel/excel.dart';

import 'body_store.dart';
import 'database.dart';
import 'training_store.dart';

class Reports {
  Reports(this.db);
  final TrainingDatabase db;

  Future<ReportData> load({
    bool includeBody = true,
  }) => db.transaction(() async {
    final sessions = await db.rows(
      'SELECT w.*, p.name AS part, '
      '(SELECT COUNT(*) FROM workout_exercises x WHERE x.workout_id=w.id) AS cards '
      "FROM workouts w JOIN body_parts p ON p.id=w.body_part_id WHERE w.status='completed' "
      'ORDER BY w.training_date, w.finished_at, w.rowid',
    );
    final cards = await db.rows(
      'SELECT x.* FROM workout_exercises x '
      "JOIN workouts w ON w.id=x.workout_id WHERE w.status='completed' "
      'ORDER BY w.training_date, w.finished_at, w.rowid, x.position',
    );
    final entries = await db.rows('''
SELECT w.id AS workout_id, w.training_date, x.id AS card_id, x.position, x.weight_formula_snapshot AS formula,
  g.id AS group_id, g.set_no, g.set_type_name_snapshot AS group_type, g.pair_count,
  g.status AS group_status, e.slot_no, e.exercise_id, e.exercise_name_snapshot AS exercise,
  e.input_weight_g, e.reps, e.total_weight_g, e.weight_scope_status AS scope, e.result_status, e.note
FROM workout_set_entries e
JOIN workout_sets g ON g.id=e.workout_set_id
JOIN workout_exercises x ON x.id=g.workout_exercise_id
JOIN workouts w ON w.id=x.workout_id
WHERE w.status='completed'
ORDER BY w.training_date, w.finished_at, w.rowid, x.position, g.set_no, e.slot_no
''');
    return ReportData(
      sessions,
      cards,
      entries,
      measurements: includeBody ? await BodyStore(db).history() : const [],
    );
  });
}

class PartSummary {
  int sessions = 0;
  final groups = <String>{};
  int calculatedPairs = 0;
  double totalVolume = 0;
}

class ReportData {
  ReportData(
    this.sessions,
    this.cards,
    this.entries, {
    this.measurements = const [],
  });

  final List<RowData> sessions, cards, entries, measurements;

  static bool eligible(RowData row) =>
      row.str('group_status') != 'pending' &&
      (row['reps'] != null ||
          row['input_weight_g'] != null ||
          row['result_status'] == '力竭未记次数');

  static double? volume(RowData row) {
    final total = row.optionalInt('total_weight_g');
    final reps = row.optionalInt('reps');
    if (!eligible(row) ||
        row.str('scope') == '待确认' ||
        row.str('scope') == '自重' ||
        total == null ||
        reps == null) {
      return null;
    }
    return total / 1000 * reps;
  }

  ReportData period(int? days, DateTime now) {
    if (days == null) return this;
    final first = localDate(DateTime(now.year, now.month, now.day - days + 1));
    final last = localDate(now);
    final matching = sessions.where((row) {
      final date = row.optionalText('training_date');
      return date != null &&
          date.compareTo(first) >= 0 &&
          date.compareTo(last) <= 0;
    }).toList();
    final ids = matching.map((row) => row.str('id')).toSet();
    return ReportData(
      matching,
      cards.where((row) => ids.contains(row.str('workout_id'))).toList(),
      entries.where((row) => ids.contains(row.str('workout_id'))).toList(),
      measurements: measurements.where((row) {
        final date = row.str('measurement_date');
        return date.compareTo(first) >= 0 && date.compareTo(last) <= 0;
      }).toList(),
    );
  }

  Map<String, PartSummary> summarize() {
    final output = <String, PartSummary>{};
    final parts = <String, PartSummary>{};
    for (final session in sessions) {
      final part = output.putIfAbsent(session.str('part'), PartSummary.new);
      part.sessions++;
      parts[session.str('id')] = part;
    }
    for (final row in entries.where(eligible)) {
      final part = parts[row.str('workout_id')]!;
      part.groups.add(row.str('group_id'));
      final amount = volume(row);
      if (amount != null) {
        part.calculatedPairs++;
        part.totalVolume += amount;
      }
    }
    return output;
  }

  List<int> weeklyFrequency(DateTime now) {
    final current = DateTime.utc(now.year, now.month, now.day);
    final counts = List<int>.filled(4, 0);
    for (final session in sessions) {
      final date = session.optionalText('training_date');
      if (date == null) continue;
      final difference = current
          .difference(DateTime.parse('${date}T00:00:00Z'))
          .inDays;
      if (difference >= 0 && difference < 28) counts[3 - difference ~/ 7]++;
    }
    return counts;
  }

  Map<String, String> get trackedExercises => {
    for (final row in entries.where(eligible))
      row.str('exercise_id'): row.str('exercise'),
  };

  List<RowData> bestPerSession(String exercise) {
    final best = <(String, String, String), RowData>{};
    for (final row in entries) {
      final reps = row.optionalInt('reps');
      final scope = row.str('scope');
      final weight = row.optionalInt('total_weight_g');
      if (!eligible(row) ||
          reps == null ||
          scope == '待确认' ||
          (scope != '自重' && weight == null) ||
          row.str('exercise_id') != exercise) {
        continue;
      }
      final key = (
        row.str('workout_id'),
        scope,
        scope == '自重' ? '' : row.str('formula'),
      );
      final old = best[key];
      final oldWeight = old?.optionalInt('total_weight_g') ?? 0;
      if (old == null ||
          (weight ?? 0) > oldWeight ||
          ((weight ?? 0) == oldWeight && reps > old.number('reps'))) {
        best[key] = row;
      }
    }
    return best.values.toList().reversed.toList();
  }

  Uint8List workbook() {
    final book = Excel.createExcel();
    final defaultSheet = book.getDefaultSheet()!;
    void sheet(
      String name,
      List<String> columns,
      Iterable<List<Object?>> rows,
    ) {
      final output = book[name];
      output.appendRow(columns.map(TextCellValue.new).toList());
      for (final row in rows) {
        output.appendRow([
          for (final cell in row)
            switch (cell) {
              null => null,
              int n => IntCellValue(n),
              double n => DoubleCellValue(n),
              _ => TextCellValue(cell.toString()),
            },
        ]);
      }
    }

    final summary = summarize();
    sheet(
      '部位汇总',
      [
        'body_part',
        'workout_count',
        'unique_set_count',
        'volume_kg_reps',
        'calculable_pair_count',
      ],
      summary.entries.map(
        (entry) => [
          entry.key,
          entry.value.sessions,
          entry.value.groups.length,
          entry.value.calculatedPairs == 0 ? null : entry.value.totalVolume,
          entry.value.calculatedPairs,
        ],
      ),
    );
    sheet(
      '训练场次',
      [
        'workout_id',
        'training_date',
        'title',
        'body_part',
        'status',
        'source',
        'exercise_card_count',
        'started_at',
        'finished_at',
        'duration_seconds',
        'time_source',
        'active_kcal',
        'energy_source',
        'energy_weight_kg',
      ],
      sessions.map(
        (row) => [
          row['id'],
          row['training_date'],
          row['title'],
          row['part'],
          row['status'],
          row['source'],
          row['cards'],
          row['started_at'],
          row['started_at'] == null ? null : row['finished_at'],
          row['duration_seconds'],
          row['time_source'],
          row['active_kcal'],
          row['energy_source'],
          kg(row.optionalInt('energy_weight_g')),
        ],
      ),
    );
    sheet(
      '逐对明细',
      [
        'workout_id',
        'card_id',
        'position',
        'set_id',
        'set_no',
        'set_type',
        'pair_count',
        'set_status',
        'slot_no',
        'exercise_id',
        'exercise_name',
        'input_weight_kg',
        'weight_scope',
        'weight_formula',
        'total_weight_kg',
        'reps',
        'volume_kg_reps',
        'result_status',
        'note',
      ],
      entries.map(
        (row) => [
          row['workout_id'],
          row['card_id'],
          row['position'],
          row['group_id'],
          row['set_no'],
          row['group_type'],
          row['pair_count'],
          row['group_status'],
          row['slot_no'],
          row['exercise_id'],
          row['exercise'],
          kg(row.optionalInt('input_weight_g')),
          row['scope'],
          row['formula'],
          kg(row.optionalInt('total_weight_g')),
          row['reps'],
          volume(row),
          row['result_status'],
          row['note'],
        ],
      ),
    );
    sheet(
      '动作与心得',
      [
        'workout_id',
        'card_id',
        'exercise_id',
        'exercise_name',
        'reflection',
        'import_note',
      ],
      cards.map(
        (row) => [
          row['workout_id'],
          row['id'],
          row['exercise_id'],
          row['exercise_name_snapshot'],
          row['reflection'],
          row['import_note'],
        ],
      ),
    );
    sheet(
      '身体数据',
      [
        'measurement_date',
        for (final metric in BodyMetric.values) metric.exportName,
        'remark',
      ],
      measurements.reversed.map(
        (row) => [
          row['measurement_date'],
          for (final metric in BodyMetric.values) metric.read(row),
          row['remark'],
        ],
      ),
    );
    sheet(
      '字段说明',
      ['field', 'definition'],
      const [
        ['body_part', '训练场次所属的部位名称'],
        ['workout_count', '已完成场次数，包含旧数据'],
        ['unique_set_count', '按 set_id 去重；未确认组和只有空占位的旧组跳过'],
        ['calculable_pair_count', '具有可计算训练量的逐对记录数'],
        ['workout_id / card_id / set_id', '文本关联键。场次含多张卡片，卡片含多组，组含多对'],
        ['training_date', '本地日期 YYYY-MM-DD；无日期旧数据留空'],
        ['started_at / finished_at', '实际开始、结束时间，UTC 时间戳；未记录留空'],
        ['duration_seconds', '实际训练时长（秒），含组间休息；空值不参与时长统计'],
        ['time_source', 'auto 自动计时；last_entry 最后一次录入；manual 手动填写或修正'],
        ['active_kcal', '活动消耗（千卡），不含静息消耗；未记录留空'],
        ['energy_source', 'met5 按 5 MET 估算；manual 手动填写'],
        ['energy_weight_kg', '估算时使用的体重快照（kg）；手填或未估算时留空'],
        [
          'title / status / source',
          '场次标题、状态和来源。来源为 manual、template、workout 或 import',
        ],
        ['exercise_card_count / position', '场次动作卡片数、卡片在场次内的位置'],
        ['set_no / set_type / pair_count / slot_no', '组号、组型、实际对数、组内对序号'],
        ['set_status', 'confirmed 和有实录数据的 imported 计入成绩；pending 仅保留明细'],
        ['exercise_id / exercise_name', '逐对明细使用该对实际动作，心得表使用卡片主动作'],
        ['input_weight_kg / total_weight_kg', '原始输入和换算总重，单位 kg；空白为缺失，0 为真实值'],
        ['weight_scope / weight_formula', '重量口径和公式；只在相同口径及公式内比较负重，纯自重按次数比较'],
        ['reps', '非负整数次数；空白为缺失，0 为真实值'],
        ['volume_kg_reps', '有效组内总重 kg × 次数；待确认、纯自重和缺失数据留空'],
        ['result_status / note', '结果完整度和原始逐对备注，例如力竭未记次数'],
        ['reflection / import_note', '本场动作心得和历史导入备注'],
        ['measurement_date / remark', '测量日期和备注，每日一条，与训练场次无关'],
        ['weight_kg / body_fat_percent', '体重（kg）和体脂率（16.5 表示 16.5%）'],
        [
          'chest_cm / waist_cm / hip_cm / arm_cm / thigh_cm / calf_cm',
          '胸、腰、臀、臂、大腿、小腿围度（cm）',
        ],
        ['fat_mass_kg / lean_mass_kg', '仅由同日体重和体脂率计算脂肪重量和去脂体重（kg）'],
        ['AI 分析', '按实际动作 ID 比较，按组 ID 去重，不填补缺失值，不把待确认重量纳入训练量'],
      ],
    );
    book.setDefaultSheet('部位汇总');
    book.delete(defaultSheet);
    return Uint8List.fromList(book.encode()!);
  }
}

double? kg(int? grams) => grams == null ? null : grams / 1000;
String displayWeight(int? grams) => grams == null
    ? ''
    : (grams / 1000).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
