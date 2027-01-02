import 'package:material_ui/material_ui.dart';
import '../../data/models/chat_source_model.dart';
import 'chat_source_card.dart';

class ChatSourcesList extends StatelessWidget {
  final List<ChatSourceModel> sources;
  const ChatSourcesList({super.key, required this.sources});

  @override
  Widget build(BuildContext context) {
    if (sources.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      leading: const Icon(Icons.link_rounded, size: 19),
      title: Text(
        'Sources (${sources.length})',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      subtitle: const Text('View references'),
      children: [for (final source in sources) ChatSourceCard(source: source)],
    );
  }
}
