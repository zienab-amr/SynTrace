import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_colors.dart';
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
      return DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.brandNavy,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: speaking ? AppColors.brandMint : AppColors.borderStrongDark,
            width: 2,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (track != null)
                lk.VideoTrackRenderer(
                  track,
                  key: ObjectKey(track),
                  fit: screen != null
                      ? lk.VideoViewFit.contain
                      : lk.VideoViewFit.cover,
                  mirrorMode: screen != null
                      ? lk.VideoViewMirrorMode.off
                      : lk.VideoViewMirrorMode.auto,
                )
              else
                Center(
                  child: LayoutBuilder(
                    builder: (context, constraints) => CircleAvatar(
                      radius: (constraints.biggest.shortestSide * .16)
                          .clamp(18.0, 48.0)
                          .toDouble(),
                      backgroundColor: AppColors.profileSurface,
                      foregroundColor: AppColors.brandIce,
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
                  color: track == null ? AppColors.surfaceDark : Colors.black54,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        Icon(
                          participant.isMicrophoneEnabled()
                              ? Icons.mic
                              : Icons.mic_off,
                          size: 16,
                          color: AppColors.brandIce,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AppColors.brandIce),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (participant.connectionQuality !=
                            lk.ConnectionQuality.unknown)
                          Flexible(
                            child: Text(
                              participant.connectionQuality.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.railText,
                              ),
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
