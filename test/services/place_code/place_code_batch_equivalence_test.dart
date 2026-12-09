import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';

import 'support/per_place_batch_reference.dart';
import 'support/place_code_batch_fixture.dart';

/// The batch runner allocates from an in-memory snapshot and commits in
/// chunks; coding the same places one at a time against the database must
/// give the same result in every observable respect: codes, cave indices,
/// change log, prompts, progress calls and summary.
void main() {
  final scopes = <String, PlaceCodeBatchScope>{
    'whole dataset': const GlobalScope(),
    'area with caves lacking an index': PerAreaScope(fixtureUuid(1, 2)),
    'area mixing indexed and unindexed caves': PerAreaScope(fixtureUuid(1, 1)),
    'one cave': PerCaveScope(fixtureUuid(2, 1)),
  };
  // Chunks of one and three put commit boundaries between a cave's index
  // and its places, and around prompts.
  const chunkSizes = [1, 3, PlaceCodeBatchRunner.defaultWriteChunkSize];

  Future<
    ({
      List<String> db,
      String summary,
      List<String> prompts,
      List<String> progress,
    })
  >
  runOnce(
    BatchSettings settings,
    PromptScript script,
    PlaceCodeBatchScope scope, {
    int? chunkSize,
  }) async {
    final world = await BatchWorld.open();
    try {
      await seedMixedFixture(world);
      for (final row in settings.rows.entries) {
        await world.writeConfig(row.key, row.value);
      }
      final trace = BatchTrace(script);
      final summary = chunkSize == null
          ? await PerPlaceBatchReference(
              world.db,
              world.service,
              world.places,
            ).run(
              scope: scope,
              onPrompt: trace.onPrompt,
              onProgress: trace.onProgress,
            )
          : await PlaceCodeBatchRunner(
              world.db,
              world.service,
              world.places,
              writeChunkSize: chunkSize,
            ).run(
              scope: scope,
              onPrompt: trace.onPrompt,
              onProgress: trace.onProgress,
            );
      return (
        db: await describeDatabase(world.db),
        summary: describeSummary(summary),
        prompts: trace.prompts,
        progress: trace.progress,
      );
    } finally {
      await world.close();
    }
  }

  for (final settings in kBatchSettings) {
    group(settings.name, () {
      for (final script in kPromptScripts) {
        test('prompts answered "${script.name}"', () async {
          var run = 0;
          for (final scope in scopes.entries) {
            final expected = await runOnce(settings, script, scope.value);
            final chunkSize = chunkSizes[run++ % chunkSizes.length];
            final actual = await runOnce(
              settings,
              script,
              scope.value,
              chunkSize: chunkSize,
            );
            final where = '${scope.key}, chunks of $chunkSize';
            expect(actual.summary, expected.summary, reason: where);
            expect(actual.prompts, expected.prompts, reason: where);
            expect(actual.progress, expected.progress, reason: where);
            expect(actual.db, expected.db, reason: where);
          }
        });
      }
    });
  }

  test('the fixture exercises what the comparison relies on', () async {
    // Guards against the comparison passing vacuously: across the
    // scenarios, codes are written, kept, prompted for and allocated
    // around a collision, and caves get new indices.
    final defaults = await runOnce(
      kBatchSettings.first,
      kPromptScripts.first,
      const GlobalScope(),
    );
    expect(defaults.prompts, isNotEmpty);
    expect(defaults.db.where((l) => l.startsWith('log caves')), isNotEmpty);
    expect(defaults.summary, contains('caveMissing'));

    final colliding = await runOnce(
      kBatchSettings[2],
      kPromptScripts.first,
      PerCaveScope(fixtureUuid(2, 1)),
    );
    final mainEntrance = colliding.db.firstWhere(
      (l) => l.startsWith('place ${fixtureUuid(3, 3)}'),
    );
    expect(mainEntrance, contains('pci=$kCave1MainEntrancePci'));
    expect(RegExp(r'qcri=(\w+)$').firstMatch(mainEntrance)![1], hasLength(5));
  });
}
