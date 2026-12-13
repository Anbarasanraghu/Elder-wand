import 'package:home_widget/home_widget.dart';

/// Pushes a rich Scalp Terminal snapshot to the Android home-screen widget.
/// Free, offline — just writes shared data the native widget reads.
class ElderWidget {
  static const _android = 'ElderWidgetProvider';

  static Future<void> push(Map<String, String> data) async {
    try {
      for (final e in data.entries) {
        await HomeWidget.saveWidgetData<String>(e.key, e.value);
      }
      await HomeWidget.updateWidget(androidName: _android);
    } catch (_) {
      // widget not added / plugin unavailable — ignore silently
    }
  }
}
