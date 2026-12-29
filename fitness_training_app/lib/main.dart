import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'body_entry_page.dart';
import 'body_page.dart';
import 'body_store.dart';
import 'database.dart';
import 'history_page.dart';
import 'report.dart';
import 'setup_page.dart';
import 'training_page.dart';
import 'training_store.dart';
import 'ui_common.dart';
import 'workout_time.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FitnessApp());
}

class FitnessApp extends StatelessWidget {
  const FitnessApp({super.key, this.store});
  final TrainingStore? store;

  @override
  Widget build(BuildContext context) {
    const brand = Color(0xff5141b4);
    const paper = Color(0xfff8f8fc);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '训练记录',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: brand, surface: paper),
        scaffoldBackgroundColor: paper,
        appBarTheme: const AppBarTheme(
          backgroundColor: paper,
          scrolledUnderElevation: 0,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xffe2e2ed)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: store == null ? const _OpenDatabase() : HomePage(store: store!),
    );
  }
}

class _OpenDatabase extends StatefulWidget {
  const _OpenDatabase();
  @override
  State<_OpenDatabase> createState() => _OpenDatabaseState();
}

class _OpenDatabaseState extends State<_OpenDatabase> {
  late Future<TrainingStore> ready;
  TrainingDatabase? database;

  @override
  void initState() {
    super.initState();
    ready = open();
  }

  Future<TrainingStore> open() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final db = TrainingDatabase.onDisk(
      '${directory.path}${Platform.pathSeparator}fitness_training.sqlite',
    );
    if (!mounted) {
      await db.close();
      throw StateError('数据库页面已关闭');
    }
    database = db;
    final store = TrainingStore(db);
    try {
      await store.seed(
        await rootBundle.loadString('assets/training_seed.json'),
      );
      return store;
    } catch (_) {
      if (identical(db, database)) {
        database = null;
        await db.close();
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    database?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: ready,
    builder: (context, snapshot) {
      if (snapshot.hasData) return HomePage(store: snapshot.data!);
      return Scaffold(
        body: Center(
          child: snapshot.hasError
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('训练数据库打开失败。'),
                    TextButton(
                      onPressed: () => setState(() => ready = open()),
                      child: const Text('重试'),
                    ),
                  ],
                )
              : const CircularProgressIndicator(),
        ),
      );
    },
  );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});
  final TrainingStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;
  int? days = 28;
  String? tracked;
  bool exporting = false;
  late final BodyStore bodyStore = BodyStore(store.db);
  late Future<BodySummary> bodySummary;
  late Future<ReportData> report;
  late Future<List<RowData>> history;
  late Future<({List<RowData> drafts, List<RowData> templates})> operations;

  TrainingStore get store => widget.store;
  @override
  void initState() {
    super.initState();
    bodySummary = bodyStore.latest();
    refresh();
  }

  void refresh() {
    report = Reports(store.db).load(includeBody: false);
    history = store.completedWorkouts();
    operations = loadOperations();
  }

  Future<({List<RowData> drafts, List<RowData> templates})>
  loadOperations() async => (
    drafts: await store.db.rows(
      "SELECT w.*, p.name AS part FROM workouts w JOIN body_parts p ON p.id=w.body_part_id WHERE w.status='draft' ORDER BY w.created_at DESC",
    ),
    templates: await store.db.rows(
      'SELECT t.*, p.name AS part FROM training_templates t JOIN body_parts p ON p.id=t.body_part_id ORDER BY p.rowid,t.name',
    ),
  );

  Future<void> setup(SetupKind kind) async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => SetupPage(store: store, kind: kind),
      ),
    );
    if (result == null || !mounted) return;
    if (kind == SetupKind.workout || kind == SetupKind.template) {
      await openTraining(
        kind == SetupKind.workout
            ? TrainingMode.workout
            : TrainingMode.template,
        result,
      );
    } else {
      setState(refresh);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已保存')));
    }
  }

  Future<void> openTraining(TrainingMode mode, String id) async {
    final completed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TrainingPage(store: store, mode: mode, id: id),
      ),
    );
    if (!mounted) return;
    setState(() {
      if (completed == true && mode.isWorkout) tab = 0;
      refresh();
    });
  }

  Future<void> openBody({bool entry = false}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => entry
            ? BodyEntryPage(store: bodyStore)
            : BodyPage(store: bodyStore),
      ),
    );
    if (!mounted) return;
    setState(() => bodySummary = bodyStore.latest());
    if (saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('身体数据已保存')),
      );
    }
  }

  Future<void> export(BuildContext anchor) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('导出包含全部已完成训练及身体测量记录（含备注）。'),
            ),
            ListTile(
              leading: const Icon(Icons.download),
              title: const Text('保存 Excel 文件'),
              onTap: () => Navigator.pop(context, 'save'),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: const Text('分享 Excel 文件'),
              onTap: () => Navigator.pop(context, 'share'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    setState(() => exporting = true);
    try {
      final bytes = (await Reports(store.db).load()).workbook();
      final filename = '训练记录-${localDate(DateTime.now())}.xlsx';
      if (!mounted) return;
      if (action == 'save') {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: '保存训练记录',
          fileName: filename,
          type: FileType.custom,
          allowedExtensions: ['xlsx'],
          bytes: bytes,
        );
        if (mounted && path != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Excel 已保存')));
        }
      } else {
        final box = anchor.mounted
            ? anchor.findRenderObject() as RenderBox?
            : null;
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(
                bytes,
                mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              ),
            ],
            fileNameOverrides: [filename],
            sharePositionOrigin: box == null
                ? null
                : box.localToGlobal(Offset.zero) & box.size,
          ),
        );
      }
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xff2d2456),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Text(
              '训',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 11),
          const Text('训练记录'),
        ],
      ),
      actions: [
        if (tab == 0)
          Builder(
            builder: (anchor) => TextButton.icon(
              onPressed: exporting ? null : () => export(anchor),
              icon: const Icon(Icons.file_download_outlined),
              label: Text(exporting ? '导出中…' : '导出 Excel'),
            ),
          ),
        const SizedBox(width: 8),
      ],
    ),
    body: IndexedStack(
      index: tab,
      children: [
        AsyncContent(report, dashboard),
        HistoryPage(
          store: store,
          workouts: history,
          onChanged: () => setState(refresh),
        ),
        AsyncContent(operations, actions),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (index) => setState(() => tab = index),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.bar_chart_outlined),
          label: '首页',
        ),
        NavigationDestination(icon: Icon(Icons.history), label: '历史'),
        NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: '操作'),
      ],
    ),
  );

  Widget panel(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  String metric(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

  Widget dashboard(ReportData all) {
    final now = DateTime.now();
    final current = all.period(days, now);
    final parts = current.summarize();
    final groups = parts.values.fold(
      0,
      (total, part) => total + part.groups.length,
    );
    final volume = parts.values.fold(
      0.0,
      (total, part) => total + part.totalVolume,
    );
    final pairs = parts.values.fold(
      0,
      (total, part) => total + part.calculatedPairs,
    );
    final frequencies = current.weeklyFrequency(now);
    final largestWeek = frequencies.reduce((a, b) => a > b ? a : b);
    final maxGroups = parts.values.fold(
      0,
      (max, part) => part.groups.length > max ? part.groups.length : max,
    );
    final exercises = current.trackedExercises;
    final selected = exercises.containsKey(tracked)
        ? tracked
        : exercises.keys.firstOrNull;
    final best = selected == null
        ? <RowData>[]
        : current.bestPerSession(selected);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
      children: [
        FutureBuilder(
          future: operations,
          builder: (context, snapshot) {
            final active = snapshot.data?.drafts
                .where((row) => row['started_at'] != null)
                .firstOrNull;
            if (active == null) return const SizedBox.shrink();
            final start = WorkoutTime.readTime(active, 'started_at')!;
            return Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('训练中 · ${active.str('title')}'),
                subtitle: Text('${localDate(start)} ${clockText(start)} 开始'),
                trailing: WorkoutTimer(start),
                onTap: () => openTraining(TrainingMode.workout, active.str('id')),
              ),
            );
          },
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xff2d2456),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '训练概览',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final (choice, label) in <(int?, String)>[
                    (28, '近 28 天'),
                    (90, '近 90 天'),
                    (null, '全部'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: days == choice,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => days = choice),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  number('${current.sessions.length}', '训练场次'),
                  number('$groups', '已记录组数'),
                  number(pairs == 0 ? '—' : metric(volume), '训练量 kg·次'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        AsyncContent(
          bodySummary,
          (data) => BodySummaryCard(data: data, open: () => openBody()),
        ),
        panel('部位分布', [
          if (parts.isEmpty) const Text('这段时间还没有已完成的训练。'),
          for (final part in parts.entries)
            bar(
              part.key,
              part.value.groups.length,
              maxGroups,
              '${part.value.sessions} 场 · ${part.value.groups.length} 组',
            ),
        ]),
        panel('近四周训练频率', [
          for (final (index, count) in frequencies.indexed)
            bar(
              index == 3
                  ? '最近 7 天'
                  : '${(3 - index) * 7 + 1}–${(4 - index) * 7} 天前',
              count,
              largestWeek,
              '$count 场',
            ),
        ]),
        panel('单动作表现', [
          if (selected == null) const Text('完成训练后，这里会显示每场的最佳成绩。'),
          if (selected != null) ...[
            ChoiceField(
              label: '选择动作',
              value: selected,
              items: [
                for (final exercise in exercises.entries)
                  menuItem(exercise.key, exercise.value),
              ],
              onChanged: (value) => setState(() => tracked = value),
            ),
            const SizedBox(height: 8),
            if (best.isEmpty) const Text('该动作暂无可比较成绩。'),
            for (final row in best.take(12))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  row.str('scope') == '自重'
                      ? '${row.number('reps')} 次'
                      : '${displayWeight(row.optionalInt('total_weight_g'))} kg × ${row.number('reps')} 次',
                ),
                subtitle: Text(
                  '${row['training_date'] ?? '日期缺失'} · ${row.str('scope')}'
                  '${row.str('scope') == '自重' ? '' : ' · ${row.str('formula')}'}',
                ),
              ),
          ],
        ]),
      ],
    );
  }

  Widget number(String value, String label) => Expanded(
    child: Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            label,
            style: const TextStyle(color: Color(0xffdfd7fa), fontSize: 12),
          ),
        ],
      ),
    ),
  );

  Widget bar(String label, int value, int max, String trailing) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 86,
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
        Expanded(
          child: LinearProgressIndicator(
            value: max == 0 ? 0 : value / max,
            minHeight: 8,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        SizedBox(
          width: 92,
          child: Text(
            trailing,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ],
    ),
  );

  Widget actions(({List<RowData> drafts, List<RowData> templates}) data) =>
      ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 22),
        children: [
          FilledButton.icon(
            onPressed: () => setup(SetupKind.workout),
            icon: const Icon(Icons.add),
            label: const Text('新建训练'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: const Icon(Icons.monitor_weight_outlined),
              title: const Text('记录身体数据'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openBody(entry: true),
            ),
          ),
          for (final (kind, icon) in const [
            (SetupKind.exercise, Icons.fitness_center),
            (SetupKind.group, Icons.layers_outlined),
            (SetupKind.template, Icons.content_copy),
            (SetupKind.weight, Icons.scale_outlined),
            (SetupKind.part, Icons.category_outlined),
          ])
            Card(
              child: ListTile(
                leading: Icon(icon),
                title: Text(kind.title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => setup(kind),
              ),
            ),
          if (data.drafts.isNotEmpty)
            panel('继续训练', [
              for (final draft in data.drafts)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(draft.str('title')),
                  subtitle: Text(
                    '${draft.str('part')} · ${draft.str('training_date')}',
                  ),
                  trailing: draft['started_at'] == null
                      ? const Icon(Icons.chevron_right)
                      : WorkoutTimer(WorkoutTime.readTime(draft, 'started_at')!),
                  onTap: () =>
                      openTraining(TrainingMode.workout, draft.str('id')),
                ),
            ]),
          if (data.templates.isNotEmpty)
            panel('训练模板', [
              for (final template in data.templates)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(template.str('name')),
                  subtitle: Text(template.str('part')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      openTraining(TrainingMode.template, template.str('id')),
                ),
            ]),
        ],
      );
}
