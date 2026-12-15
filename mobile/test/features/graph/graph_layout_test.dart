import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/graph/data/workspace_graph_data.dart';
import 'package:syntrace/features/graph/presentation/screens/workspace_graph_screen.dart';

void main() {
  for (final count in [0, 1, 200]) {
    for (final edges in count == 200 ? [0, 3, 800] : [0]) {
      test('Non-overlapping positions for $count nodes and $edges edges', () {
        final records = List.generate(
          count,
          (i) => WorkspaceGraphRecord(
            '$i',
            'Record $i',
            'id',
            WorkspaceRecordKind.client,
            i,
          ),
        );
        final links = List.generate(
          edges,
          (i) => WorkspaceGraphLink(
            '${i % count}',
            '${(i + 1 + i ~/ count) % count}',
            'changes',
          ),
        );
        final positions = graphPositions(records, links);
        expect(positions.values.toSet(), hasLength(count));
        expect(links, hasLength(edges));
        if (count > 1) {
          expect(
            positions.values.map((p) => p.dy).toSet().length,
            lessThan(20),
          );
          expect(
            positions.values.map((p) => p.dx).toSet().length,
            greaterThan(1),
          );
        }
      });
    }
  }
}
