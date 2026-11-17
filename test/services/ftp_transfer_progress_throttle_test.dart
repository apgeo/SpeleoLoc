import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transfer_progress_throttle.dart';

/// A transfer reports every chunk; the progress shown needs only a few
/// updates a second, and always the final one.
void main() {
  late DateTime now;
  late FtpTransferProgressThrottle throttle;

  setUp(() {
    now = DateTime(2026, 11, 17, 12);
    throttle = FtpTransferProgressThrottle(now: () => now);
  });

  test('lets the first report through', () {
    expect(throttle.admit(10, 1000), isTrue);
  });

  test('holds back reports that follow within the interval', () {
    throttle.admit(10, 1000);
    now = now.add(const Duration(milliseconds: 20));
    expect(throttle.admit(20, 1000), isFalse);
    now = now.add(FtpTransferProgressThrottle.interval);
    expect(throttle.admit(30, 1000), isTrue);
  });

  test('always lets the completing report through', () {
    throttle.admit(10, 1000);
    now = now.add(const Duration(milliseconds: 1));
    expect(throttle.admit(1000, 1000), isTrue);
  });

  test('a transfer of unknown size is still held back', () {
    throttle.admit(10, null);
    now = now.add(const Duration(milliseconds: 1));
    expect(throttle.admit(20, null), isFalse);
  });
}
