import 'package:material_ui/material_ui.dart';

/// ═══════════════════════════════════════════════════════════
/// DetailOverlay
///
/// Displays a detail overlay.
/// - Mobile: bottom sheet.
/// - Web: centered modal.
/// ═══════════════════════════════════════════════════════════
class DetailOverlay {
  DetailOverlay._();

  static Future<void> show({
    required BuildContext context,
    required String title,
    required Widget child,
    String? subtitle,
  }) {
    final isMobile = MediaQuery.of(context).size.width < 600;

    if (isMobile) {
      // Mobile: bottom sheet
      return showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (_) =>
            _BottomSheetContent(title: title, subtitle: subtitle, child: child),
      );
    }

    // Web: modal
    return showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (_) =>
          _ModalContent(title: title, subtitle: subtitle, child: child),
    );
  }
}

/// ═══════════════════════════════════════════════════════════
/// Bottom Sheet Content (Mobile)
/// ═══════════════════════════════════════════════════════════
class _BottomSheetContent extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;

  const _BottomSheetContent({
    required this.title,
    this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // ─── Drag Handle ───
          Container(
            margin: const EdgeInsets.only(top: 12),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // ─── Header ───
          _OverlayHeader(title: title, subtitle: subtitle),

          // ─── Content ───
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// ═══════════════════════════════════════════════════════════
/// Modal Content (Web)
/// ═══════════════════════════════════════════════════════════
class _ModalContent extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;

  const _ModalContent({
    required this.title,
    this.subtitle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 600),
        child: Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _OverlayHeader(title: title, subtitle: subtitle),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// ═══════════════════════════════════════════════════════════
/// Shared header
/// ═══════════════════════════════════════════════════════════
class _OverlayHeader extends StatelessWidget {
  final String title;
  final String? subtitle;

  const _OverlayHeader({required this.title, this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: 'Close overlay',
            icon: Icon(
              Icons.close,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
