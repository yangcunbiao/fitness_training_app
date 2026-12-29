import 'package:material_ui/material_ui.dart';

import 'body_store.dart';
import 'database.dart';
import 'training_store.dart';
import 'ui_common.dart';

class BodyEntryPage extends StatefulWidget {
  const BodyEntryPage({super.key, required this.store, this.initialDate});
  final BodyStore store;
  final String? initialDate;

  @override
  State<BodyEntryPage> createState() => _BodyEntryPageState();
}

class _BodyEntryPageState extends State<BodyEntryPage> {
  late String date = widget.initialDate ?? localDate(DateTime.now());
  late Future<RowData> record = load();
  final changes = <BodyMetric, String>{};
  String? remark;
  bool saving = false;

  Future<RowData> load() async => await widget.store.onDate(date) ?? {};

  Future<void> selectDate() async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(date),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
    );
    if (!mounted || chosen == null || localDate(chosen) == date) return;
    if ((changes.isNotEmpty || remark != null) &&
        !await confirmAction(
          context,
          '切换测量日期？',
          '将加载所选日期的记录，当前未保存的修改会丢失。',
          action: '切换日期',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() {
      date = localDate(chosen);
      changes.clear();
      remark = null;
      record = load();
    });
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await widget.store.save(date, changes, remark: remark);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => saving = false);
      showError(context, error);
    }
  }

  Widget field(BodyMetric metric, RowData row) {
    final value = metric.read(row);
    return TextFormField(
      initialValue: changes[metric] ?? (value == null ? '' : bodyNumber(value)),
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: metric.label,
        suffixText: metric.unit,
      ),
      onChanged: (input) => changes[metric] = input,
    );
  }

  Widget pair(BodyMetric left, BodyMetric right, RowData row) => Row(
    children: [
      Expanded(child: field(left, row)),
      const SizedBox(width: 12),
      Expanded(child: field(right, row)),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('记录身体数据')),
    body: AbsorbPointer(
      absorbing: saving,
      child: AsyncContent(
        record,
        (row) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined),
              onPressed: selectDate,
              label: Text(date),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                row.isEmpty ? '至少填写一项，没测的指标可以留空。' : '已加载当天记录，保存后更新这一天的数据。',
              ),
            ),
            pair(BodyMetric.weight, BodyMetric.fat, row),
            const SizedBox(height: 12),
            ExpansionTile(
              title: const Text('身体围度'),
              subtitle: const Text('胸、腰、臀、臂、大腿、小腿'),
              tilePadding: EdgeInsets.zero,
              maintainState: true,
              initiallyExpanded: BodyMetric.girths.any(
                (m) => m.read(row) != null,
              ),
              children: [
                for (var i = 0; i < BodyMetric.girths.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 10),
                    child: pair(
                      BodyMetric.girths[i],
                      BodyMetric.girths[i + 1],
                      row,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: remark ?? row.optionalText('remark') ?? '',
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: '备注（选填）',
                hintText: '例如：晨起空腹',
              ),
              onChanged: (value) => remark = value,
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: saving ? null : save,
              child: Text(saving ? '正在保存…' : '保存身体数据'),
            ),
            const SizedBox(height: 12),
            HeightSetting(store: widget.store),
          ],
        ),
        key: ValueKey(date),
      ),
    ),
  );
}

class HeightSetting extends StatefulWidget {
  const HeightSetting({super.key, required this.store});
  final BodyStore store;

  @override
  State<HeightSetting> createState() => _HeightSettingState();
}

class _HeightSettingState extends State<HeightSetting> {
  late Future<double?> height = widget.store.height();

  Future<void> edit(double? cm) async {
    var value = cm == null ? '' : bodyNumber(cm);
    String? error;
    var saving = false;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            title: const Text('设置身高'),
            content: TextFormField(
              autofocus: true,
              initialValue: value,
              enabled: !saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '身高',
                suffixText: 'cm',
                errorText: error,
              ),
              onChanged: (input) => value = input,
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        refresh(() => saving = true);
                        try {
                          await widget.store.saveHeight(value);
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (e) {
                          if (context.mounted) {
                            refresh(() {
                              saving = false;
                              error = errorText(e);
                            });
                          }
                        }
                      },
                child: const Text('保存身高'),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && saved == true) {
      setState(() => height = widget.store.height());
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<double?>(
    future: height,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => height = widget.store.height()),
          child: const Text('身高读取失败，点击重试'),
        );
      }
      final cm = snapshot.data;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.straighten),
        title: Text('身高 · ${cm == null ? '未设置' : '${bodyNumber(cm)} cm'}'),
        subtitle: const Text('个人基础信息，单独保存'),
        trailing: const Icon(Icons.edit_outlined),
        onTap: snapshot.connectionState == ConnectionState.done
            ? () => edit(cm)
            : null,
      );
    },
  );
}
