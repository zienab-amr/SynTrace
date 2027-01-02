import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

class OriginalPdfPage extends StatefulWidget {
  const OriginalPdfPage({
    super.key,
    required this.initial,
    required this.count,
    required this.load,
  });
  final int initial;
  final int count;
  final Future<Uint8List> Function(int) load;
  @override
  State<OriginalPdfPage> createState() => _OriginalPdfPageState();
}

class _OriginalPdfPageState extends State<OriginalPdfPage> {
  late int page = widget.initial;
  Future<Uint8List>? image;
  void go(int n) => setState(() {
    page = n;
    image = null;
  });

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    child: SafeArea(
      child: Column(
        children: [
          Row(
            children: [
              const CloseButton(),
              Expanded(
                child: Text(
                  'Page $page of ${widget.count}',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                tooltip: 'Previous page',
                onPressed: page > 1 ? () => go(page - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next page',
                onPressed: page < widget.count ? () => go(page + 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Expanded(
            child: FutureBuilder<Uint8List>(
              key: ValueKey(page),
              future: image ??= widget.load(page),
              builder: (_, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!snap.hasData) {
                  return Center(
                    child: TextButton(
                      onPressed: () => go(page),
                      child: const Text('Page unavailable. Retry'),
                    ),
                  );
                }
                return InteractiveViewer(
                  maxScale: 6,
                  child: Center(
                    child: Image.memory(snap.data!, fit: BoxFit.contain),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}
