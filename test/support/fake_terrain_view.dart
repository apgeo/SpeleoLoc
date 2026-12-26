import 'package:flutter/widgets.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_host.dart';

/// Stands in for the 3D terrain widget: keeps every view that was built, what
/// each was told, and says what a test wants the page to have said.
class FakeTerrainView {
  final List<FakeTerrainPage> pages = [];

  FakeTerrainPage get page => pages.last;

  /// Those in the widget tree now.
  int get shown => pages.where((page) => page.isShown).length;

  Key keyOf(FakeTerrainPage page) => ValueKey(page);

  Widget build({
    required TerrainViewController controller,
    required ValueChanged<TerrainSceneEvent> onEvent,
  }) => _Page(this, controller, onEvent);
}

class FakeTerrainPage implements TerrainViewHost {
  FakeTerrainPage(this._say);

  final ValueChanged<TerrainSceneEvent> _say;
  final List<TerrainSceneCommand> sent = [];
  bool isShown = true;

  /// Called before a command is kept.
  ValueChanged<TerrainSceneCommand>? onSend;

  void say(TerrainSceneEvent event) => _say(event);

  Iterable<T> all<T extends TerrainSceneCommand>() => sent.whereType<T>();

  @override
  Future<void> send(TerrainSceneCommand command) async {
    onSend?.call(command);
    sent.add(command);
  }
}

class _Page extends StatefulWidget {
  const _Page(this.view, this.controller, this.onEvent);

  final FakeTerrainView view;
  final TerrainViewController controller;
  final ValueChanged<TerrainSceneEvent> onEvent;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final _page = FakeTerrainPage((event) => widget.onEvent(event));

  @override
  void initState() {
    super.initState();
    widget.view.pages.add(_page);
    widget.controller.attach(_page);
  }

  @override
  void dispose() {
    _page.isShown = false;
    widget.controller.detach(_page);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SizedBox.expand(key: widget.view.keyOf(_page));
}
