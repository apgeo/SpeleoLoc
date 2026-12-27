import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_message.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_host.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_web_view.dart'
    show PostToTerrainPage;

/// Builds what shows the page at [pageUri]. It hands over the way to post to
/// that page through [onPage], once, before the page can say anything.
typedef TerrainPageBuilder =
    Widget Function({
      required Key key,
      required Uri pageUri,
      required ValueChanged<PostToTerrainPage> onPage,
      required ValueChanged<String> onMessage,
      required ValueChanged<TerrainSceneFailed> onFailed,
    });

/// The 3D terrain on Android and iOS: the page in a WebView, and the server
/// it draws from, which lives and ends with this widget.
///
/// While the app is out of sight the page draws nothing. When it comes back
/// and the system has closed the server meanwhile, server and page start
/// anew: [TerrainPageReopened] is reported, and [TerrainSceneReady] again.
class TerrainView extends StatefulWidget {
  const TerrainView({
    super.key,
    required this.createServer,
    required this.controller,
    required this.onEvent,
    required this.buildPage,
  });

  final TerrainSceneServer Function() createServer;
  final TerrainViewController controller;
  final ValueChanged<TerrainSceneEvent> onEvent;
  final TerrainPageBuilder buildPage;

  @override
  State<TerrainView> createState() => _TerrainViewState();
}

class _TerrainViewState extends State<TerrainView>
    with WidgetsBindingObserver
    implements TerrainViewHost {
  late final TerrainSceneServer _server = widget.createServer();
  late final _messages = TerrainSceneMessages(_server);
  Uri? _pageUri;
  PostToTerrainPage? _post;

  /// The page has said that it is ready, and can be given commands.
  bool _ready = false;
  bool _away = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.attach(this);
    unawaited(_openPage());
  }

  Future<void> _openPage() async {
    final Uri page;
    try {
      page = await _server.start();
    } on SocketException catch (e) {
      if (mounted) {
        widget.onEvent(
          TerrainSceneFailed(TerrainSceneFailure.page, message: '$e'),
        );
      }
      return;
    }
    if (!mounted) {
      // Closed while the port was being opened, after dispose had stopped it.
      await _server.stop();
      return;
    }
    setState(() {
      _pageUri = page;
      _ready = false;
    });
  }

  void _onMessage(String text) {
    if (!mounted) return;
    final event = TerrainSceneEvent.decode(text);
    switch (event) {
      case null:
        return;
      case TerrainSceneReady():
        _ready = true;
        if (_away) unawaited(send(const SuspendTerrain()));
      case TerrainCaveDrawn(:final cave) ||
              TerrainCaveWaits(:final cave) ||
              TerrainSceneFailed(:final cave?)
          when !_server.isCurrentCave(cave):
        // Said just before the page was given another cave.
        return;
      default:
    }
    widget.onEvent(event);
  }

  @override
  Future<void> send(TerrainSceneCommand command) async {
    if (!_ready) return;
    await _post?.call(_messages.of(command));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_away) return;
        _away = true;
        unawaited(send(const SuspendTerrain()));
      case AppLifecycleState.resumed:
        if (!_away) return;
        _away = false;
        unawaited(_comeBack());
      case AppLifecycleState.inactive || AppLifecycleState.detached:
    }
  }

  Future<void> _comeBack() async {
    // Still being opened; it goes on by itself.
    if (_pageUri == null) return;
    final answering = await _server.isAnswering();
    if (!mounted || _away) return;
    if (answering) {
      await send(const ResumeTerrain());
    } else {
      widget.onEvent(const TerrainPageReopened());
      await _openPage();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.detach(this);
    unawaited(_server.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_pageUri) {
    null => const SizedBox.expand(),
    // A page of its own for each address: the one before is parked and let
    // go of as when the view closes.
    final page => widget.buildPage(
      key: ValueKey(page),
      pageUri: page,
      onPage: (post) => _post = post,
      onMessage: _onMessage,
      onFailed: widget.onEvent,
    ),
  };
}
