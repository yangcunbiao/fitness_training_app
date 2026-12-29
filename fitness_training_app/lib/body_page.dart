import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'body_entry_page.dart';
import 'body_store.dart';
import 'database.dart';
import 'training_store.dart';
import 'ui_common.dart';

class BodySummaryCard extends StatelessWidget {
  const BodySummaryCard({super.key, required this.data, required this.open});
  final BodySummary data;
  final VoidCallback open;

  Widget metricTile(BuildContext context, BodyMetric metric) {
    final rows = data[metric]!;
    final current = rows.isEmpty ? null : metric.read(rows.first);
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(metric.label, style: theme.textTheme.bodyMedium),
          Text(
            current == null ? '未测量' : '${bodyNumber(current)} ${metric.unit}',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
          if (current != null) ...[
            Text(
              rows.first.str('measurement_date'),
              style: theme.textTheme.bodySmall,
            ),
            if (rows.length > 1)
              Text(
                '较上次 ${metric.change(current, metric.read(rows[1])!)}',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: open,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '身体数据',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const Text('查看身体变化'),
                const Icon(Icons.chevron_right),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final metric in BodyMetric.primary)
                  metricTile(context, metric),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

class BodyPage extends StatefulWidget {
  const BodyPage({super.key, required this.store});
  final BodyStore store;

  @override
  State<BodyPage> createState() => _BodyPageState();
}

class _BodyPageState extends State<BodyPage> {
  late Future<List<RowData>> history = widget.store.history();
  int profileRevision = 0;
  BodyMetric metric = BodyMetric.weight;
  BodyPeriod period = BodyPeriod.month;

  Future<void> edit([String? date]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BodyEntryPage(store: widget.store, initialDate: date),
      ),
    );
    if (!mounted) return;
    setState(() {
      // 身高可独立保存，即便没有提交当日测量也要重新读取。
      profileRevision++;
      if (saved == true) history = widget.store.history();
    });
  }

  Future<void> remove(RowData row) async {
    if (!await confirmAction(
          context,
          '删除身体记录？',
          '将删除 ${row.str('measurement_date')} 的全部测量数据和备注，身高不受影响。',
          action: '删除',
        ) ||
        !mounted) {
      return;
    }
    try {
      await widget.store.delete(row.str('id'));
      if (mounted) setState(() => history = widget.store.history());
    } catch (error) {
      if (mounted) showError(context, error);
    }
  }

  Widget record(RowData row) {
    final date = row.str('measurement_date');
    final remark = row.str('remark');
    return Card(
      key: ValueKey(date),
      child: ListTile(
        onTap: () => edit(date),
        title: Text(date),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                for (final m in BodyMetric.values)
                  if (m.read(row) case final value?)
                    Text('${m.label} ${bodyNumber(value)} ${m.unit}'),
              ],
            ),
            if (remark.isNotEmpty)
              Text(remark, maxLines: 3, overflow: TextOverflow.ellipsis),
          ],
        ),
        trailing: PopupMenuButton<String>(
          tooltip: '记录选项',
          onSelected: (action) {
            if (action == 'edit') {
              edit(date);
            } else {
              remove(row);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('修改')),
            PopupMenuItem(value: 'delete', child: Text('删除')),
          ],
        ),
      ),
    );
  }

  Widget trend(List<RowData> rows) {
    final points = period.series(rows, metric, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChoiceField(
          label: '趋势指标',
          value: metric.name,
          items: [
            for (final m in BodyMetric.values)
              menuItem(m.name, '${m.label}（${m.unit}）'),
          ],
          onChanged: (name) {
            if (name != null) {
              setState(() => metric = BodyMetric.values.byName(name));
            }
          },
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          children: [
            for (final option in BodyPeriod.values)
              ChoiceChip(
                label: Text(option.label),
                showCheckmark: false,
                selected: option == period,
                onSelected: (_) => setState(() => period = option),
              ),
          ],
        ),
        if (metric.column == null) const Text('脂肪重量和去脂体重仅根据同一天的体重、体脂率计算。'),
        if (points.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Text('这段时间还没有${metric.label}记录。'),
          )
        else
          _TrendChart(points: points, metric: metric),
        HeightSetting(key: ValueKey(profileRevision), store: widget.store),
        const Divider(),
        Text(
          '全部记录 · ${rows.length} 天',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (rows.isEmpty) const Text('休息日也可以记录，点击右上角添加第一次测量。'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('身体变化'),
      actions: [
        TextButton.icon(
          onPressed: () => edit(),
          icon: const Icon(Icons.add),
          label: const Text('记录'),
        ),
      ],
    ),
    body: AsyncContent(
      history,
      (rows) => ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: rows.length + 1,
        itemBuilder: (_, index) =>
            index == 0 ? trend(rows) : record(rows[index - 1]),
      ),
    ),
  );
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.points, required this.metric});
  final List<BodyPoint> points;
  final BodyMetric metric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final values = points.map((point) => point.value);
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final change = points.length < 2
        ? '—'
        : metric.change(points.last.value, points.first.value);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                Text('最低 ${bodyNumber(low)} ${metric.unit}'),
                Text('最高 ${bodyNumber(high)} ${metric.unit}'),
                Text('变化 $change'),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 148,
              child: Row(
                children: [
                  Column(
                    mainAxisAlignment: high == low
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.spaceBetween,
                    children: [
                      Text(bodyNumber(high), style: theme.textTheme.bodySmall),
                      if (high != low)
                        Text(bodyNumber(low), style: theme.textTheme.bodySmall),
                    ],
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _TrendPainter(
                          points,
                          low,
                          high,
                          theme.colorScheme.primary,
                          theme.dividerColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(points.first.date, style: theme.textTheme.bodySmall),
                if (points.length > 1)
                  Text(points.last.date, style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.points, this.low, this.high, this.color, this.grid);
  final List<BodyPoint> points;
  final double low, high;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final rule = Paint()..color = grid;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    // 按日历日间隔定位，避免把隔天测量与间隔几个月画成等距。
    DateTime day(BodyPoint point) => DateTime.parse('${point.date}T00:00:00Z');
    final first = day(points.first);
    final days = day(points.last).difference(first).inDays;
    final line = Paint()
      ..color = color
      ..strokeWidth = 2;
    Offset? previous;
    for (final point in points) {
      final x = days == 0
          ? size.width / 2
          : size.width * day(point).difference(first).inDays / days;
      final y = high == low
          ? size.height / 2
          : size.height * (high - point.value) / (high - low);
      final current = Offset(x, y);
      if (previous != null) canvas.drawLine(previous, current, line);
      if (points.length <= 45 ||
          point == points.first ||
          point == points.last) {
        canvas.drawCircle(current, 3, line);
      }
      previous = current;
    }
  }

  @override
  bool shouldRepaint(_TrendPainter oldDelegate) =>
      points != oldDelegate.points ||
      color != oldDelegate.color ||
      grid != oldDelegate.grid;
}
