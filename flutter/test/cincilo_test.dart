import 'package:flutter_hbb/cincilo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('session link', () {
    test('reads the code from a Cincilo link', () {
      expect(
          cinciloCodeFromUri(
              Uri.parse('cincilo-help://session/AbC123def456GhI789jk')),
          'AbC123def456GhI789jk');
    });

    test('rejects anything else', () {
      for (final bad in [
        'rustdesk://session/AbC123def456GhI789jk',
        'cincilo-help://other/AbC123def456GhI789jk',
        'cincilo-help://session/short',
        'cincilo-help://session/AbC123def456/extra',
        'cincilo-help://session/AbC123def456%2F..',
        'cincilo-help://session/',
        'https://www.cincilo.com/session/AbC123def456GhI789jk',
      ]) {
        expect(cinciloCodeFromUri(Uri.tryParse(bad)), isNull, reason: bad);
      }
      expect(cinciloCodeFromUri(null), isNull);
    });
  });

  group('accept prompt wording', () {
    test('names the expert only when the session expects them', () {
      final copy = cinciloAskCopy(
          asked: true,
          expectation: const CinciloExpectation(true, 'Jane Doe'),
          device: 'computer');
      expect(copy.title, 'Jane Doe');
      expect(copy.body, contains('asking to work on this computer'));
      expect(copy.warn, isFalse);
    });

    test('falls back to a neutral title when the name is unknown', () {
      final copy = cinciloAskCopy(
          asked: true,
          expectation: const CinciloExpectation(true, ''),
          device: 'phone');
      expect(copy.title, 'Your Cincilo expert');
      expect(copy.body, contains('this phone'));
    });

    test('warns, and never names anyone, when nobody is expected', () {
      for (final e in [
        const CinciloExpectation(false, 'Jane Doe'),
        null,
      ]) {
        final copy =
            cinciloAskCopy(asked: true, expectation: e, device: 'computer');
        expect(copy.warn, isTrue);
        expect(copy.title, 'Unexpected request');
        expect(copy.title + copy.body, isNot(contains('Jane')));
        expect(copy.body, contains('Decline'));
      }
    });

    test('says it is checking while the session is being asked', () {
      final copy =
          cinciloAskCopy(asked: false, expectation: null, device: 'computer');
      expect(copy.warn, isFalse);
      expect(copy.body, contains('Checking'));
    });
  });

  test('lists only what the expert is allowed to do', () {
    expect(
        CinciloCanDoList.lines(
            device: 'computer', keyboard: true, clipboard: true),
        [
          'See your screen',
          'Use your mouse and keyboard',
          'Copy and paste text'
        ]);
    expect(
        CinciloCanDoList.lines(
            device: 'phone', keyboard: false, clipboard: false),
        ['See your screen']);
    expect(
        CinciloCanDoList.lines(device: 'phone', keyboard: true, clipboard: false),
        ['See your screen', 'Tap and type on your phone']);
  });

  test('steers to Decline unless the session expects the request', () {
    expect(cinciloSteerToDecline(true), isFalse);
    expect(cinciloSteerToDecline(false), isTrue);
    expect(cinciloSteerToDecline(null), isTrue); // still checking
    expect(cinciloCanDoHeading(true), contains('your expert'));
    expect(cinciloCanDoHeading(false), isNot(contains('your expert')));
    expect(cinciloCanDoHeading(null), isNot(contains('your expert')));
  });

  test('while connected it shows the confirmed expert, never a computer name', () {
    expect(cinciloConnectedName('Maya Lindqvist'), 'Maya Lindqvist');
    expect(cinciloConnectedName('  '), 'Your Cincilo expert');
    expect(cinciloCanDoHeading(true, connected: true),
        'While connected, your expert can:');
  });

  test('cleans a display name', () {
    expect(cinciloCleanName('  Jane\nDoe  '), 'Jane Doe');
    expect(cinciloCleanName('x' * 80).length, 41);
  });

  test('phone status card follows the real state', () {
    expect(
        cinciloHelperStatusCopy(sharing: false, hasCode: true, announced: false)[0],
        'Let your expert see your screen');
    expect(
        cinciloHelperStatusCopy(sharing: true, hasCode: false, announced: false)[0],
        'One more step');
    expect(
        cinciloHelperStatusCopy(sharing: true, hasCode: true, announced: false)[0],
        'Almost ready');
    expect(
        cinciloHelperStatusCopy(sharing: true, hasCode: true, announced: true)[0],
        'You are ready');
  });
}
