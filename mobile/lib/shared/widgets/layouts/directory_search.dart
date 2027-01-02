import 'package:material_ui/material_ui.dart';

/// Only the foreground directory can own the desktop search box.
/// The same controller is used by the inline phone field after a resize.
class DirectoryTarget {
  const DirectoryTarget(this.controller, this.hint, this.onChanged);

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
}

class DirectoryBus extends ValueNotifier<DirectoryTarget?> {
  DirectoryBus() : super(null);
  bool _closed = false;

  void release(DirectoryTarget target) {
    if (!_closed && identical(value, target)) value = null;
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

class DirectoryScope extends InheritedWidget {
  const DirectoryScope({
    super.key,
    required this.active,
    required this.inline,
    required super.child,
  });

  final DirectoryBus active;
  final bool inline;

  static DirectoryScope? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DirectoryScope>();

  @override
  bool updateShouldNotify(DirectoryScope oldWidget) =>
      inline != oldWidget.inline || active != oldWidget.active;
}

mixin DirectorySearch<T extends StatefulWidget> on State<T> {
  final directoryController = TextEditingController();
  String get searchHint;
  void searchDirectory(String value);

  late final _target = DirectoryTarget(
    directoryController, searchHint, searchDirectory,
  );
  DirectoryBus? _owner;
  bool get inlineSearch => DirectoryScope.of(context)?.inline ?? true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = DirectoryScope.of(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final next = current ? scope?.active : null;
    if (identical(next, _owner)) return;
    _detach();
    _owner = next;
    if (next == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(next, _owner)) next.value = _target;
    });
  }

  void _detach() {
    final previous = _owner;
    _owner = null;
    if (previous == null) return;
    final target = _target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previous.release(target);
    });
  }

  @override
  void dispose() {
    _detach();
    // Allow the header's EditableText to detach before disposing the controller.
    final controller = directoryController;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
      WidgetsBinding.instance.scheduleFrame();
    });
    super.dispose();
  }
}
