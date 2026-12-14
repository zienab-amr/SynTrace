import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

class LiveParticipantTile extends StatelessWidget {
  const LiveParticipantTile({super.key, required this.participant});
  final lk.Participant participant;

  static bool hasScreenShare(lk.Participant participant) =>
      participant.videoTrackPublications.any(
        (publication) =>
            publication.source == lk.TrackSource.screenShareVideo &&
            !publication.muted &&
            publication.track is lk.VideoTrack,
      );
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: participant,
    builder: (context, _) {
      lk.VideoTrack? camera, screen;
      for (final p in participant.videoTrackPublications) {
        final track = p.track;
        if (p.muted || track is! lk.VideoTrack) continue;
        if (p.source == lk.TrackSource.screenShareVideo) {
          screen = track;
        } else {
          camera ??= track;
        }
      }
      final track = screen ?? camera;
      final name = participant.name.trim().isEmpty
          ? 'Participant'
          : participant.name;
      final speaking = participant.isSpeaking;
      final colors = Theme.of(context).colorScheme;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: speaking ? colors.primary : colors.outlineVariant,
            width: 2,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (track != null)
                lk.VideoTrackRenderer(track, key: ObjectKey(track))
              else
                Center(
                  child: CircleAvatar(
                    radius: 28,
                    backgroundColor: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                    child: Text(
                      name
                          .trim()
                          .split(RegExp(r'\s+'))
                          .take(2)
                          .map((part) => part.characters.first.toUpperCase())
                          .join(),
                      style: const TextStyle(fontSize: 24),
                    ),
                  ),
                ),
              Positioned(
                top: 8,
                left: 8,
                right: 8,
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    if (screen != null) const _Label('Screen share'),
                    if (speaking) const _Label('Speaking'),
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: ColoredBox(
                  color: track == null ? colors.inverseSurface : Colors.black54,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Icon(
                          participant.isMicrophoneEnabled()
                              ? Icons.mic
                              : Icons.mic_off,
                          size: 16,
                          color: track == null
                              ? colors.onInverseSurface
                              : Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: track == null
                                  ? colors.onInverseSurface
                                  : Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          participant.connectionQuality.name,
                          style: TextStyle(
                            fontSize: 11,
                            color: track == null
                                ? colors.onInverseSurface
                                : Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    ),
  );
}
