import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/isolate_worker.dart';

void main() {
  Future<IsolateWorker<List<int>>> start() =>
      IsolateWorker.start(() => <int>[], (list) => list.clear(), name: 'test');

  test('runs jobs in order on the state it holds', () async {
    final worker = await start();
    await Future.wait([
      for (var i = 0; i < 5; i++) worker.run((list) => list.add(i)),
    ]);
    expect(await worker.run((list) => list.toList()), [0, 1, 2, 3, 4]);
    await worker.close();
  });

  test('a job that throws fails alone', () async {
    final worker = await start();
    await expectLater(
      worker.run<void>((_) => throw const FormatException('job')),
      throwsFormatException,
    );
    expect(await worker.run((list) => list.length), 0);
    await worker.close();
  });

  test('what opening throws comes out of start', () async {
    await expectLater(
      IsolateWorker.start<int>(
        () => throw const FormatException('open'),
        (_) {},
        name: 'test',
      ),
      throwsFormatException,
    );
  });

  test('closing lets earlier jobs finish and refuses later ones', () async {
    final worker = await start();
    final earlier = worker.run((list) => list.length);
    final closed = worker.close();
    expect(await earlier, 0);
    await closed;
    await worker.close();
    await expectLater(worker.run((list) => list.length), throwsStateError);
  });
}
