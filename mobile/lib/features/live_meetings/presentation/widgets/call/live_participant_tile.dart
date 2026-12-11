import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

class LiveParticipantTile extends StatelessWidget {
  const LiveParticipantTile({super.key, required this.participant});
  final lk.Participant participant;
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
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF16283C),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: speaking ? Colors.tealAccent : Colors.white12,
            width: 2,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (track != null)
                lk.VideoTrackRenderer(track)
              else
                Center(
                  child: CircleAvatar(
                    radius: 32,
                    child: Text(
                      name[0].toUpperCase(),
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
                  color: Colors.black54,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Icon(
                          participant.isMicrophoneEnabled()
                              ? Icons.mic
                              : Icons.mic_off,
                          size: 16,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          participant.connectionQuality.name,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white70,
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
