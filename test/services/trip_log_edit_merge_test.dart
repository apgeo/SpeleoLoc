import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/trip_log_edit_merge.dart';

void main() {
  TripLogEditMerge merge(String loaded, String edited, String stored) =>
      TripLogEditMerge.of(loaded: loaded, edited: edited, stored: stored);

  test('a log unchanged since it was loaded takes the edited text', () {
    final m = merge('A', 'A\nnote', 'A');
    expect(m.text, 'A\nnote');
    expect(m.fellBehind, isFalse);
  });

  test('lines appended meanwhile go after the edited text', () {
    final m = merge('A', 'A\nnote', 'A\nB');
    expect(m.text, 'A\nnote\nB');
    expect(m.fellBehind, isFalse);
  });

  test('a first line appended to an empty log starts on its own line', () {
    final m = merge('', 'note', 'B');
    expect(m.text, 'note\nB');
  });

  test('an untouched editor leaves the newer log as stored', () {
    final m = merge('A', 'A', 'rewritten');
    expect(m.text, isNull);
    expect(m.fellBehind, isFalse);
  });

  test('a log rewritten meanwhile keeps the edited text and falls behind', () {
    final m = merge('A', 'A\nnote', 'rewritten');
    expect(m.text, 'A\nnote');
    expect(m.fellBehind, isTrue);
  });
}
