import 'database.dart';
import 'training_store.dart';

String bodyNumber(double value) =>
    value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

// 使用十进制字符串换算最小单位，避免浮点截断和静默舍入。
int _parseUnits(String text, String label, int decimals) {
  final parts = text.split('.');
  if (!RegExp(r'^\d{1,6}(\.\d+)?$').hasMatch(text) ||
      (parts.length == 2 && parts.last.length > decimals)) {
    throw FormatException('${label}请输入数字，最多 $decimals 位小数');
  }
  final fraction = parts.length == 2 ? parts.last : '';
  return int.parse(parts.first + fraction.padRight(decimals, '0'));
}

enum BodyMetric {
  weight('体重', 'kg', 'weight_g', 'weight_kg'),
  fat('体脂率', '%', 'body_fat_rate', 'body_fat_percent'),
  chest('胸围', 'cm', 'chest_mm', 'chest_cm'),
  waist('腰围', 'cm', 'waist_mm', 'waist_cm'),
  hip('臀围', 'cm', 'hip_mm', 'hip_cm'),
  arm('臂围', 'cm', 'arm_mm', 'arm_cm'),
  thigh('大腿围', 'cm', 'thigh_mm', 'thigh_cm'),
  calf('小腿围', 'cm', 'calf_mm', 'calf_cm'),
  fatMass('脂肪重量', 'kg', null, 'fat_mass_kg'),
  leanMass('去脂体重', 'kg', null, 'lean_mass_kg');

  const BodyMetric(this.label, this.unit, this.column, this.exportName);
  final String label, unit, exportName;
  final String? column;
  static const primary = [weight, fat];
  static const girths = [chest, waist, hip, arm, thigh, calf];
  static const inputs = [...primary, ...girths];

  int? parse(String text) {
    if (text.isEmpty) return null;
    final digits = this == weight ? 3 : (this == fat ? 2 : 1);
    final value = _parseUnits(text, label, digits);
    if (this == fat) {
      if (value > 10000) throw const FormatException('体脂率不能超过 100%');
    } else if (value == 0) {
      throw FormatException('${label}必须大于 0');
    }
    return value;
  }

  double? read(RowData row) {
    final key = column;
    if (key != null) {
      final raw = row.optionalInt(key);
      if (raw == null) return null;
      return raw / (this == weight ? 1000 : (this == fat ? 100 : 10));
    }
    // 只能使用同一天的两项数据，不能拼接首页各自最近的测量。
    final grams = row.optionalInt('weight_g');
    final rate = row.optionalInt('body_fat_rate');
    if (grams == null || rate == null) return null;
    final ratio = this == fatMass ? rate : 10000 - rate;
    return (grams * ratio / 10000).round() / 1000;
  }

  String change(double current, double previous) {
    final delta = current - previous;
    final suffix = this == fat ? '个百分点' : unit;
    if (delta.abs() < 0.0005) return '持平';
    return '${delta > 0 ? '↑' : '↓'} ${bodyNumber(delta.abs())} $suffix';
  }
}

typedef BodySummary = Map<BodyMetric, List<RowData>>;
typedef BodyPoint = ({String date, double value});

enum BodyPeriod {
  month('近 30 天'),
  quarter('近 90 天'),
  year('今年'),
  all('全部');

  const BodyPeriod(this.label);
  final String label;

  // 历史列表按日期倒序展示，趋势按实际测量日正序绘制，不给空值补零。
  List<BodyPoint> series(
    List<RowData> history,
    BodyMetric metric,
    DateTime now,
  ) {
    final from = switch (this) {
      BodyPeriod.month => DateTime(now.year, now.month, now.day - 29),
      BodyPeriod.quarter => DateTime(now.year, now.month, now.day - 89),
      BodyPeriod.year => DateTime(now.year),
      BodyPeriod.all => null,
    };
    final first = from == null ? '' : localDate(from);
    final last = localDate(now);
    final points = <BodyPoint>[];
    for (final row in history) {
      final date = row.str('measurement_date');
      if (date.compareTo(first) < 0) break;
      if (date.compareTo(last) > 0) continue;
      final value = metric.read(row);
      if (value != null) points.add((date: date, value: value));
    }
    return points.reversed.toList();
  }
}

class BodyStore {
  BodyStore(this.db);
  final TrainingDatabase db;

  Future<double?> height() async {
    final rows = await db.rows(
      'SELECT height_mm FROM personal_profile WHERE id=1',
    );
    return rows.isEmpty ? null : rows.single.number('height_mm') / 10;
  }

  Future<void> saveHeight(String text) async {
    final mm = _parseUnits(text, '身高', 1);
    if (mm == 0) throw const FormatException('身高必须大于 0');
    await db.customStatement(
      'INSERT INTO personal_profile(id,height_mm) VALUES(1,?) '
      'ON CONFLICT(id) DO UPDATE SET height_mm=excluded.height_mm',
      [mm],
    );
  }

  Future<RowData?> onDate(String date) async => (await db.rows(
    'SELECT * FROM body_measurements WHERE measurement_date=?',
    [date],
  )).firstOrNull;

  Future<List<RowData>> history() =>
      db.rows('SELECT * FROM body_measurements ORDER BY measurement_date DESC');

  Future<BodySummary> latest() async => {
    for (final metric in BodyMetric.primary)
      metric: await db.rows(
        'SELECT measurement_date, ${metric.column} FROM body_measurements '
        'WHERE ${metric.column} IS NOT NULL ORDER BY measurement_date DESC LIMIT 2',
      ),
  };

  // 未提供的字段沿用原值，显式传空字符串可清除对应指标。
  Future<void> save(
    String date,
    Map<BodyMetric, String> input, {
    String? remark,
  }) => db.transaction(() async {
    final day = DateTime.tryParse(date);
    if (day == null ||
        day.year < 1900 ||
        localDate(day) != date ||
        day.isAfter(DateTime.now())) {
      throw const FormatException('请选择今天或之前的有效日期');
    }
    final previous = await onDate(date);
    final fields = <String, Object?>{
      for (final metric in BodyMetric.inputs)
        metric.column!: input.containsKey(metric)
            ? metric.parse(input[metric]!)
            : previous?[metric.column],
    };
    if (fields.values.every((value) => value == null)) {
      throw const FormatException('请至少填写一项测量数据');
    }
    fields['remark'] = remark ?? previous?['remark'] ?? '';
    if (previous == null) {
      await db.insert('body_measurements', {
        'id': TrainingDatabase.id(),
        'measurement_date': date,
        ...fields,
      });
    } else {
      await db.customStatement(
        'UPDATE body_measurements SET ${fields.keys.map((key) => '$key=?').join(', ')} WHERE id=?',
        [...fields.values, previous.str('id')],
      );
    }
  });

  Future<void> delete(String id) =>
      db.customStatement('DELETE FROM body_measurements WHERE id=?', [id]);
}
