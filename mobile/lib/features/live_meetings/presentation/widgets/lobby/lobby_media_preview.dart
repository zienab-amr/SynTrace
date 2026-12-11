import 'dart:async';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

/// Local capture only. Nothing is published before joining the room.
class LobbyMediaPreviewController extends ChangeNotifier {
  lk.LocalVideoTrack? video;
  lk.LocalAudioTrack? _audio;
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
        await previous.dispose();
      } else {
        final track = await lk.LocalAudioTrack.create();
        if (_disposed || generation != _generation) {
          await track.dispose();
        } else {
          _audio = track;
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
      await a?.dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(release());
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
                    ? const Center(child: Text('Camera off'))
                    : lk.VideoTrackRenderer(video),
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
          const Text(
            'Preview is local only. Audio and video are not sent until you join.',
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
