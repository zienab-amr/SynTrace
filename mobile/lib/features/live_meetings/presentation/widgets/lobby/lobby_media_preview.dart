import 'microphone_level_meter.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

/// Local capture only. Nothing is published before joining the room.
class LobbyMediaPreviewController extends ChangeNotifier {
  lk.LocalVideoTrack? video;
  lk.LocalAudioTrack? _audio;

  final levels = ValueNotifier<List<double>>(const []);
  lk.AudioVisualizer? _visualizer;
  lk.EventsListener<lk.AudioVisualizerEvent>? _visualizerListener;
  Future<void>? _visualizerStarting;

  Future<void> _startMeter(lk.LocalAudioTrack track, int generation) async {
    try {
      final visualizer = lk.createVisualizer(
        track,
        options: const lk.AudioVisualizerOptions(
          barCount: 15,
          centeredBands: true,
          smoothTransition: true,
        ),
      );

      _visualizer = visualizer;
      final listener = visualizer.createListener();
      _visualizerListener = listener;

      listener.on<lk.AudioVisualizerEvent>((event) {
        if (_disposed || generation != _generation || _audio != track) {
          return;
        }

        final next = event.event
            .whereType<num>()
            .where((value) => value.isFinite)
            .map((value) => value.clamp(0.0, 1.0).toDouble())
            .take(15)
            .toList(growable: false);

        levels.value = next;
      });

      await visualizer.start();
    } catch (_) {
      // Capture may work even when visualization is unavailable.
      if (!_disposed && generation == _generation) {
        levels.value = const [];
      }
    }
  }

  Future<void> _stopMeter() async {
    await _visualizerStarting;
    _visualizerStarting = null;

    final listener = _visualizerListener;
    final visualizer = _visualizer;

    _visualizerListener = null;
    _visualizer = null;

    if (!_disposed) {
      levels.value = const [];
    }

    try {
      await listener?.dispose();
    } finally {
      try {
        await visualizer?.stop();
      } finally {
        await visualizer?.dispose();
      }
    }
  }

  bool busy = false;
  bool _disposed = false;
  int _generation = 0;
  String? error;
  bool get cameraEnabled => video != null;
  bool get microphoneEnabled => _audio != null;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    _emit();
    final generation = _generation;
    try {
      final previous = video;
      if (previous != null) {
        video = null;
        _emit();
        await previous.dispose();
      } else {
        final track = await lk.LocalVideoTrack.createCameraTrack();
        if (_disposed || generation != _generation) {
          await track.dispose();
        } else {
          video = track;
        }
      }
    } catch (_) {
      error = 'Camera unavailable. Check device permission.';
    } finally {
      busy = false;
      _emit();
    }
  }

  Future<void> toggleMicrophone() async {
    if (busy || _disposed) return;
    busy = true;
    error = null;
    _emit();
    final generation = _generation;
    try {
      final previous = _audio;
      if (previous != null) {
        _audio = null;
        try {
          await _stopMeter();
        } finally {
          await previous.dispose();
        }
      } else {
        final track = await lk.LocalAudioTrack.create();
        if (_disposed || generation != _generation) {
          await track.dispose();
        } else {
          _audio = track;
          final starting = _startMeter(track, generation);
          _visualizerStarting = starting;
          await starting;
        }
      }
    } catch (_) {
      error = 'Microphone unavailable. Check device permission.';
    } finally {
      busy = false;
      _emit();
    }
  }

  Future<void> release() async {
    _generation++;
    final v = video;
    final a = _audio;
    video = null;
    _audio = null;
    _emit();
    try {
      await v?.dispose();
    } finally {
      try {
        await _stopMeter();
      } finally {
        await a?.dispose();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(
      release().catchError((Object _) {
        debugPrint('Lobby media cleanup unavailable.');
      }),
    );
    levels.dispose();
    super.dispose();
  }
}

class LobbyMediaPreview extends StatelessWidget {
  const LobbyMediaPreview({
    super.key,
    required this.controller,
    required this.enabled,
  });
  final LobbyMediaPreviewController controller;
  final bool enabled;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final video = controller.video;
      final ready = enabled && !controller.busy;
      return Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: video == null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircleAvatar(
                              radius: 27,
                              backgroundColor: Theme.of(
                                context,
                              ).colorScheme.primaryContainer,
                              child: Icon(
                                Icons.videocam_off_outlined,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Camera off',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                          ],
                        ),
                      )
                    : lk.VideoTrackRenderer(video, key: ObjectKey(video)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilterChip(
                label: Text(
                  controller.cameraEnabled ? 'Camera on' : 'Camera off',
                ),
                selected: controller.cameraEnabled,
                onSelected: ready ? (_) => controller.toggleCamera() : null,
                avatar: const Icon(Icons.videocam_outlined),
              ),
              FilterChip(
                label: Text(
                  controller.microphoneEnabled
                      ? 'Microphone ready'
                      : 'Microphone off',
                ),
                selected: controller.microphoneEnabled,
                onSelected: ready ? (_) => controller.toggleMicrophone() : null,
                avatar: const Icon(Icons.mic_none),
              ),
            ],
          ),
          const SizedBox(height: 16),
          MicrophoneLevelMeter(
            levels: controller.levels,
            active: controller.microphoneEnabled,
          ),
          const SizedBox(height: 8),
          const Text(
            'Local preview only. Nothing is transmitted until you join.',
          ),
          if (controller.busy) const LinearProgressIndicator(),
          if (controller.error != null)
            Text(
              controller.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      );
    },
  );
}
