import 'package:material_ui/material_ui.dart';

import 'database.dart';
import 'training_store.dart';

String errorText(Object error) {
  if (error is FormatException) return error.message;
  if (error.toString().contains('UNIQUE constraint failed')) {
    return '已有同名记录，请换一个名称';
  }
  return '操作失败，请重试。';
}

void showError(BuildContext context, Object error) {
  debugPrint(error.toString());
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(errorText(error))));
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String message, {
  String action = '确认',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

DropdownMenuItem<String> menuItem(String value, String label) =>
    DropdownMenuItem(
      value: value,
      child: Text(label, overflow: TextOverflow.ellipsis),
    );

List<DropdownMenuItem<String>> namedItems(List<RowData> rows) =>
    rows.map((row) => menuItem(row.str('id'), row.str('name'))).toList();

class ChoiceField extends StatelessWidget {
  const ChoiceField({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });
  final String label;
  final String? value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        value: value,
        isDense: true,
        isExpanded: true,
        hint: const Text('请选择'),
        items: items,
        onChanged: onChanged,
      ),
    ),
  );
}

class AsyncContent<T> extends StatelessWidget {
  const AsyncContent(this.future, this.builder, {super.key});
  final Future<T> future;
  final Widget Function(T) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: future,
    builder: (context, state) {
      if (state.hasError) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text('载入失败。', semanticsLabel: state.error.toString()),
          ),
        );
      }
      if (!state.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return builder(state.data as T);
    },
  );
}

Future<String?> chooseExercise(BuildContext context, List<RowData> exercises) =>
    showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: exercises.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Text('该部位还没有动作，请先在「操作」中添加动作。'),
              )
            : ListView.builder(
                itemCount: exercises.length,
                itemBuilder: (context, index) {
                  final exercise = exercises[index];
                  return ListTile(
                    title: Text(exercise.str('name')),
                    onTap: () => Navigator.pop(context, exercise.str('id')),
                  );
                },
              ),
      ),
    );
