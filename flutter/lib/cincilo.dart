// Cincilo helper — the parts of the customer-side app that talk to the Cincilo
// session (see src/cincilo.rs for the fixed product settings).
//
//  * The helper is bound to ONE support session by a session code. On Windows the
//    code comes from the downloaded file's name (Rust side). On Android it comes
//    from the link the customer taps on the Cincilo page:
//    cincilo-help://session/<code>.
//  * When somebody asks to connect, the prompt asks the Cincilo session whether
//    the session's expert has just pressed "Take control". The prompt names the
//    expert only when that is true; otherwise it tells the person to decline.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'models/platform_model.dart';

const String kCinciloCodeOption = 'cincilo-code';
const String kCinciloScheme = 'cincilo-help';
const String _kApi = 'https://www.cincilo.com/api/support/control';

final RegExp _codeRe = RegExp(r'^[A-Za-z0-9]{12,64}$');

/// True in the Cincilo helper build (receive-only).
bool get isCinciloHelper => bind.isIncomingOnly();

/// The session code this helper is bound to, or '' when there is none.
String cinciloCode() {
  final code = bind.mainGetLocalOption(key: kCinciloCodeOption);
  return _codeRe.hasMatch(code) ? code : '';
}

/// `cincilo-help://session/<code>` → `<code>`; anything else → null.
String? cinciloCodeFromUri(Uri? uri) {
  if (uri == null || uri.scheme != kCinciloScheme || uri.host != 'session') {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length != 1 || !_codeRe.hasMatch(parts[0])) return null;
  return parts[0];
}

/// Remember the session code from a tapped link. Returns true when it was one.
Future<bool> cinciloAdoptLink(String? link) async {
  final code = cinciloCodeFromUri(link == null ? null : Uri.tryParse(link));
  if (code == null) return false;
  await bind.mainSetLocalOption(key: kCinciloCodeOption, value: code);
  return true;
}

/// Tell the session which device this is. True once the session has recorded it.
Future<bool> cinciloAnnounce() async {
  final code = cinciloCode();
  if (code.isEmpty) return false;
  final id = (await bind.mainGetMyId()).replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  if (id.isEmpty) return false;
  try {
    final resp = await http
        .post(Uri.parse('$_kApi/announce'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({'code': code, 'remote_id': id}))
        .timeout(const Duration(seconds: 15));
    return resp.statusCode == 200;
  } catch (_) {
    return false;
  }
}

/// What the session says about a connection request arriving now.
class CinciloExpectation {
  /// The session's expert pressed "Take control" a moment ago.
  final bool expected;

  /// The expert's display name ('' when unknown).
  final String expertName;

  const CinciloExpectation(this.expected, this.expertName);
}

/// Null when the session could not be asked (no code, offline, unknown code).
Future<CinciloExpectation?> cinciloExpectation() async {
  final code = cinciloCode();
  if (code.isEmpty) return null;
  try {
    final resp = await http
        .get(Uri.parse('$_kApi/expected?code=$code'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final body = jsonDecode(resp.body);
    if (body is! Map) return null;
    final name = body['expert_name'];
    return CinciloExpectation(
        body['expected'] == true, name is String ? cinciloCleanName(name) : '');
  } catch (_) {
    return null;
  }
}

/// What the session said about the request now on screen: true = expected,
/// false = not expected (or could not be checked), null = still asking. The accept
/// buttons and the "can do" list follow it, so an unexpected request never looks
/// like an ordinary one.
final ValueNotifier<bool?> cinciloRequestExpected = ValueNotifier<bool?>(null);

/// The expert's name as last confirmed by the session ('' when unknown). Shown
/// while they are connected.
String cinciloExpertName = '';

/// Who is connected, for the header shown during a session. Pure, for tests.
String cinciloConnectedName(String confirmedName) =>
    confirmedName.trim().isEmpty ? 'Your Cincilo expert' : confirmedName.trim();

/// Whether the prompt should steer the person to Decline. Pure, for tests.
bool cinciloSteerToDecline(bool? expected) => expected != true;

/// Heading of the "can do" list. Pure, for tests.
String cinciloCanDoHeading(bool? expected, {bool connected = false}) =>
    connected
        ? 'While connected, your expert can:'
        : expected == true
            ? 'If you accept, your expert can:'
            : 'If you accept, the person connecting can:';

/// Keep a display name short and printable.
String cinciloCleanName(String name) {
  final cleaned = name.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').trim();
  return cleaned.length > 40 ? '${cleaned.substring(0, 40)}…' : cleaned;
}

/// The words shown for a connection request.
class CinciloAskCopy {
  final String title;
  final String body;
  final bool warn;
  const CinciloAskCopy(this.title, this.body, this.warn);
}

/// Pure wording rule, so it can be tested without a device.
///
/// [asked] is false while the session is still being asked.
CinciloAskCopy cinciloAskCopy(
    {required bool asked,
    required CinciloExpectation? expectation,
    required String device}) {
  if (!asked) {
    return CinciloAskCopy('Connection request',
        'Checking with your Cincilo session…', false);
  }
  if (expectation != null && expectation.expected) {
    final name = expectation.expertName.isEmpty
        ? 'Your Cincilo expert'
        : expectation.expertName;
    return CinciloAskCopy(
        name,
        'Your Cincilo expert is asking to work on this $device.',
        false);
  }
  return CinciloAskCopy(
      'Unexpected request',
      'Your Cincilo session is not expecting a connection right now. '
          'Decline unless your expert has just told you they are connecting.',
      true);
}

/// Title + plain sentence for a connection request. Asks the session on start
/// and keeps asking for a short while (the expert's click and the request reach
/// us by different roads, so the first answer can be a moment early).
class CinciloAsk extends StatefulWidget {
  final String device;
  final Color color;
  final double titleSize;
  const CinciloAsk(
      {Key? key,
      required this.device,
      this.color = Colors.white,
      this.titleSize = 20})
      : super(key: key);

  @override
  State<CinciloAsk> createState() => _CinciloAskState();
}

class _CinciloAskState extends State<CinciloAsk> {
  CinciloExpectation? _expectation;
  bool _asked = false;
  Timer? _timer;
  int _tries = 0;

  @override
  void initState() {
    super.initState();
    cinciloRequestExpected.value = null;
    _ask();
  }

  Future<void> _ask() async {
    final e = await cinciloExpectation();
    if (!mounted) return;
    setState(() {
      _expectation = e;
      _asked = true;
    });
    cinciloRequestExpected.value = e?.expected ?? false;
    if (e != null && e.expected) cinciloExpertName = e.expertName;
    _tries++;
    if (!(e?.expected ?? false) && _tries < 8) {
      _timer = Timer(const Duration(seconds: 4), _ask);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final copy = cinciloAskCopy(
        asked: _asked, expectation: _expectation, device: widget.device);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(children: [
          if (copy.warn)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(Icons.warning_amber_rounded,
                  color: widget.color, size: widget.titleSize),
            ),
          Expanded(
            child: Text(
              copy.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: widget.color,
                  fontWeight: FontWeight.bold,
                  fontSize: widget.titleSize),
            ),
          ),
        ]),
        const SizedBox(height: 6),
        Text(copy.body,
            style: TextStyle(color: widget.color, fontSize: 13, height: 1.3)),
      ],
    );
  }
}

/// What the expert will be able to do — the same on every device, in words.
class CinciloCanDoList extends StatelessWidget {
  final String device;
  final bool keyboard;
  final bool clipboard;

  /// True once the request was accepted (the list then describes the session).
  final bool connected;
  const CinciloCanDoList(
      {Key? key,
      required this.device,
      required this.keyboard,
      required this.clipboard,
      this.connected = false})
      : super(key: key);

  /// Pure, for tests.
  static List<String> lines(
      {required String device,
      required bool keyboard,
      required bool clipboard}) {
    return [
      'See your screen',
      if (keyboard)
        device == 'phone'
            ? 'Tap and type on your phone'
            : 'Use your mouse and keyboard',
      if (clipboard) 'Copy and paste text',
    ];
  }

  @override
  Widget build(BuildContext context) {
    final items =
        lines(device: device, keyboard: keyboard, clipboard: clipboard);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<bool?>(
          valueListenable: cinciloRequestExpected,
          builder: (_, expected, __) => Text(
              cinciloCanDoHeading(expected, connected: connected),
              style:
                  const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(height: 6),
        for (final line in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              const Icon(Icons.check_circle, size: 16, color: Colors.green),
              const SizedBox(width: 8),
              Expanded(child: Text(line, style: const TextStyle(fontSize: 13))),
            ]),
          ),
        const SizedBox(height: 6),
        Text(
          'They cannot copy files, restart this $device or record. '
          'You see everything and can stop at any moment.',
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
      ],
    );
  }
}

/// Phone status card: [title, text] for each state. Pure, for tests.
List<String> cinciloHelperStatusCopy(
    {required bool sharing, required bool hasCode, required bool announced}) {
  if (!sharing) {
    return [
      'Let your expert see your screen',
      'Tap Start, then allow screen sharing when Android asks. '
          'Nobody can connect until you accept their request.'
    ];
  }
  if (!hasCode) {
    return [
      'One more step',
      'Go back to your Cincilo session page and tap "Open Cincilo Help" '
          'so this app knows which session you are in.'
    ];
  }
  if (!announced) {
    return ['Almost ready', 'Connecting to your Cincilo session…'];
  }
  return [
    'You are ready',
    'Keep this app open and go back to your Cincilo session. '
        'When your expert asks to connect, you will be asked to accept here.'
  ];
}
