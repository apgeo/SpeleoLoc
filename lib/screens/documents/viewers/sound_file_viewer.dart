import 'dart:async';
import 'dart:io';

import 'package:audio_waveforms/audio_waveforms.dart';
import 'package:flutter/material.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';

/// Plays one stored recording, with its waveform.
///
/// Opened as a page; it stays open when playback ends so the recording can be
/// replayed, and pauses while another page covers it.
class SoundFileViewer extends StatefulWidget {
  const SoundFileViewer({super.key, required this.file, required this.doc});

  final File file;
  final DocumentationFile doc;

  @override
  State<SoundFileViewer> createState() => _SoundFileViewerState();
}

class _SoundFileViewerState extends State<SoundFileViewer> {
  late PlayerController _playerController;
  bool _isPlaying = false;
  bool _prepared = false;
  bool _failed = false;
  StreamSubscription<void>? _completionSub;

  /// Whether this page's route is the top one; false while, for instance, the
  /// recording's editor is open over it.
  bool _routeIsCurrent = true;

  @override
  void initState() {
    super.initState();
    _playerController = PlayerController();
    _prepare();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (isCurrent == _routeIsCurrent) return;
    _routeIsCurrent = isCurrent;
    // Playing on under the editor would mix with what it records or plays.
    if (!isCurrent && _isPlaying) unawaited(_pause());
  }

  Future<void> _prepare() async {
    try {
      await _playerController.preparePlayer(
        path: widget.file.path,
        shouldExtractWaveform: true,
      );
      // The default finish mode releases the native player, after which Play
      // does nothing; pausing at the end keeps the recording replayable.
      await _playerController.setFinishMode(finishMode: FinishMode.pause);

      // Closed while the player was being prepared: nothing to listen to.
      if (!mounted) return;
      _completionSub = _playerController.onCompletion.listen((_) {
        if (!mounted) return;
        setState(() => _isPlaying = false);
      });

      setState(() => _prepared = true);
      if (_routeIsCurrent) unawaited(_play());
    } catch (e) {
      log.warning('prepare error', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _play() async {
    try {
      await _playerController.startPlayer();
      if (mounted) setState(() => _isPlaying = true);
    } on Exception catch (e) {
      log.warning('play error', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _pause() async {
    try {
      await _playerController.pausePlayer();
      if (mounted) setState(() => _isPlaying = false);
    } on Exception catch (e) {
      log.warning('pause error', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    unawaited(_completionSub?.cancel());
    _playerController.stopAllPlayers();
    _playerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: theme.colorScheme.onSurfaceVariant.withValues(
                  alpha: 0.4,
                ),
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // Title
            Text(
              widget.doc.title,
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 16),

            // Waveform
            if (_failed)
              SizedBox(
                height: 80,
                child: Center(
                  child: Text(
                    LocServ.inst.t('sound_playback_failed'),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else if (_prepared)
              AudioFileWaveforms(
                size: Size(MediaQuery.of(context).size.width - 64, 80),
                playerController: _playerController,
                enableSeekGesture: true,
                waveformType: WaveformType.long,
                playerWaveStyle: PlayerWaveStyle(
                  fixedWaveColor: theme.colorScheme.outlineVariant,
                  liveWaveColor: theme.colorScheme.primary,
                  seekLineColor: theme.colorScheme.primary,
                ),
              )
            else
              const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              ),
            const SizedBox(height: 16),

            // Play / pause button
            IconButton.filled(
              iconSize: 36,
              onPressed: _prepared ? (_isPlaying ? _pause : _play) : null,
              icon: Icon(_isPlaying ? Icons.pause : Icons.play_arrow),
            ),
          ],
        ),
      ),
    );
  }
}
