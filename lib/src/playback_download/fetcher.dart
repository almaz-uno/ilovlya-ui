import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import '../utils/logger_provider.dart';
import 'iso_bmff.dart';
import 'partial_file.dart';

/// How a [Fetcher.run] ended.
enum FetchOutcome {
  /// Every byte of the file is stored.
  complete,

  /// [Fetcher.stop] was called.
  stopped,

  /// Too many consecutive failures with no reader waiting; what was stored is kept.
  failed,

  /// The server's file is no longer the one the partial file was started from.
  fileChanged,

  /// The server's answer carries no length, so a partial file cannot be kept.
  noLength,

  /// Writing the partial file failed — no space, the directory gone.
  writeFailed,
}

/// The one connection to the server that fills a [PartialFile].
///
/// One request is in flight at a time, and each asks for one gap only, `Range: bytes=a-(b-1)`, so it ends where the next
/// stored interval begins instead of running into it. When a gap is done, the next comes from
/// [RangeSet.nextGap] at the position reached — forward to the end, then the gaps left behind. [retarget] aborts the
/// request and continues from another offset; bytes already received are written, bytes not yet received are simply
/// not fetched, so a seek costs a reconnect and not a second transfer.
///
/// A request about to close its gap is not aborted: the retarget waits for it. Two readers far apart — the player's
/// first response still waiting at the front while the player reads the index at the end — would otherwise move the
/// transfer back and forth on every poll, each request storing what one round trip brings (ilovlya-ui#176). For the
/// same reason an MP4 whose `moov` follows `mdat` has its end fetched as soon as the first bytes show it.
class Fetcher {
  /// Consecutive zero-progress failures after which a fetcher no player is attached to gives up.
  static const maxFailuresUnattended = 8;

  /// Consecutive failed attempts with forward progress that together stay below [minProgress] bytes after which an
  /// unattended fetcher gives up, guarding against 1-byte trickle loops while letting slowly growing files finish.
  static const maxTrickleFailuresUnattended = 64;

  /// Weight of the newest one-second window in [rate].
  static const rateAlpha = 0.3;

  /// How long a request may stay silent — no connection, no answer, or no byte of the body — before it counts as
  /// failed. A connection that dies without a FIN or an RST, as one does across an iOS suspension or a network switch,
  /// would otherwise keep the transfer waiting for ever, with no failure for the retries and the endpoint's give-up to
  /// act on. The failure is dated from the moment the request fell silent, so the endpoint still gives a read up 45 s
  /// after its bytes stopped (`PartialSource.defaultGiveUpAfter`), within libmpv's 60 s on the endpoint
  /// (`MKPlayerHandler.loopbackNetworkTimeout`), whatever this value. A wait for the length waits, besides, for a try
  /// started after it came to fail: it is given up within the longer of what is left of the 45 s and two silences and a
  /// backoff (15 + 15 + 1 s) — at most 45 s after the player's request, when the server fell silent as it came. 15 s:
  /// a server that answers at all answers within a round trip and sends without pausing, while a mobile link may stall
  /// for some seconds at a handover; three silent tries fit into the 45 s.
  static const defaultSilenceTimeout = Duration(seconds: 15);

  /// A transfer that has received no byte for this long is not flowing: no time remaining can be estimated for it.
  static const defaultFlowingWithin = Duration(seconds: 2);

  /// How long bytes must flow, with no pause of [flowingWithin], before a server that was not answering counts as back.
  /// A server that sends a portion on every new request and then falls silent — what a stalled proxy or a dying
  /// upstream does — answers each retry at once; the portion arrives within a second or two at the link's speed, so 5 s
  /// keeps such a transfer marked as not answering, while a server that is really back is shown so within 5 s.
  static const defaultRecoveredAfter = Duration(seconds: 5);

  /// The fewest bytes per [silenceTimeout] for a running transfer to count as answered: 64 KiB per 15 s, about
  /// 35 kbit/s. That is below the leanest audio-only format a recording comes in (about 48 kbit/s), so a transfer under
  /// it cannot keep any playback going; a slow mobile link stays well above it. It catches a server that drips a byte
  /// now and then and so never trips [silenceTimeout]. It is not the recording's bitrate on purpose: a link slower than
  /// the recording is slow, not silent, and the speed shown says so.
  static const defaultMinProgress = 64 << 10;

  /// A retarget waits for the request in flight when the rest of its gap arrives, at the measured rate, within the
  /// longer of this and the usual time a request takes to be answered ([maxAnswerTime] at most). Aborting costs a
  /// reconnect, about that answer time; the rest of the gap would arrive meanwhile anyway.
  static const closingTime = Duration(seconds: 1);

  /// The most one answer counts for in the usual answer time: an answer that took longer — a stall, or an iOS suspend
  /// while it was awaited — was not the cost of a reconnect, and would make seeks wait for many MiB long after it.
  static const maxAnswerTime = Duration(seconds: 3);

  /// Weight of the newest answer in the usual answer time.
  static const answerAlpha = 0.3;

  /// What stands for [closingTime] at the measured rate while no rate is measured yet: the first request of a run.
  /// The index of a long audio recording, some hundred KiB, fits.
  static const closingFloor = 512 << 10;

  /// A request is waited for only while it shows life — it was made, answered, or brought a byte — within this. One
  /// that fell silent is not, whatever is left of its gap.
  static const liveWithin = Duration(seconds: 2);

  /// The least a request is let wait for its answer before a retarget cuts it, and before a silence counted from earlier
  /// requests fails it; twice the usual answer time when that is longer. See [_answerDue].
  static const answerFloor = liveWithin;

  /// How often a retarget that waits is looked at again: the request it waits for may fall silent, or slow down.
  static const deferredCheck = Duration(milliseconds: 250);

  /// The largest end of a file, after `mdat`, fetched ahead of the front. The index of a recording of some hours is a
  /// few MiB; a larger tail is no index, and is fetched in its turn.
  static const maxTrailingMoov = 32 << 20;

  /// The longest the fetch of the index is let run before a retarget, at the measured rate. The player reads nothing
  /// else before it has the index, but a link too slow for this is better spent where the player asks.
  static const maxPinTime = Duration(seconds: 30);

  /// The most of a reconnect that a retarget or a resume costs which the least progress does not count; see
  /// [notAnsweringFor].
  static const reconnectAllowance = Duration(seconds: 1);

  final PartialFile file;
  final Uri url;
  /// The `Authorization` header value the rest of the client sends (`getAuthHeader`), or `null` for none. The content
  /// endpoint is public today and ignores it; sending it keeps the transfer working if that ever changes.
  final String? authorization;
  final HttpClient _client;
  final Duration Function(int failures, bool readerWaiting) _backoff;
  final Duration silenceTimeout;
  final Duration flowingWithin;
  final Duration recoveredAfter;
  final int minProgress;

  /// Set while the endpoint has a read waiting on bytes that are not stored. Retrying then happens every second,
  /// because libmpv gives up about 36 s after its bytes stop and every second of backoff is taken from that window.
  bool readerWaiting = false;

  /// Whether a player is reading from this download. Without one, [maxFailuresUnattended] failures end the run.
  bool playerAttached = true;

  /// Set while no stored byte has reached a reader. A file found changed on the server is then started over, the new
  /// file taken from the answer that revealed the change, instead of ending the run with [FetchOutcome.fileChanged].
  bool restartOnChange = false;

  /// Called for every answer the transfer goes on with: the stored bytes are the server's file, or were started over.
  void Function()? onAnswer;

  int _position = 0;
  /// Set while the application is suspended, or about to be ([suspend]); see [_now].
  DateTime? _suspendedAt;
  Duration _suspended = Duration.zero;
  DateTime? _failingSince;
  DateTime? _silentSince;
  /// Since when the server has said nothing to this transfer: its last answer or byte, or the request that began the
  /// quiet; `null` between a request that ended well or failed and the next one. A retarget does not start it over:
  /// readers that steer the transfer by turns — libmpv's stalled first response and its read at the index — would
  /// otherwise cut every request short of [silenceTimeout], and a silent server would never fail.
  DateTime? _quietSince;
  DateTime? _troubleSince;
  DateTime? _flowingSince;
  /// Bytes received, in slices of at most [_slice], over the last [silenceTimeout].
  final Queue<(DateTime, int)> _arrivals = Queue();
  static const _slice = Duration(milliseconds: 100);
  double _rate = 0;
  int _windowBytes = 0;
  final Stopwatch _window = Stopwatch();
  final Stopwatch _sinceChunk = Stopwatch();
  HttpClientRequest? _request;
  Completer<void>? _leaveBody;
  /// Completed to stop waiting for a connect, which has no request to abort yet.
  Completer<void>? _leaveConnect;
  int? _retargetTo;
  /// A retarget that waits for the request in flight to close its gap.
  int? _deferredTo;
  /// The exclusive end of the gap the request in flight closes; `null` for an open-ended one, or between requests.
  int? _gapEnd;
  /// Whether the request in flight fetches the index at the end of the file; it is let finish whatever its size.
  bool _pinned = false;
  bool _pinNext = false;
  /// Since the request in flight last showed life: was made, was answered, or brought a byte; see [liveWithin].
  final Stopwatch _sinceSign = Stopwatch();
  /// How long a request usually takes from being made to its answer, a moving average: what a reconnect costs.
  Duration _answerTime = Duration.zero;
  /// Where the index at the end begins, once the first bytes have shown it; a request from there is checked to bring
  /// a `moov` box.
  int? _pinAt;
  Timer? _deferredTimer;
  /// Set from the moment the request in flight is asked for until its answer — its status line — arrives.
  bool _awaitingAnswer = false;
  /// Set when a retarget cut a request before its answer, until a request is answered; see [_answerDue].
  bool _cutUnanswered = false;
  /// Since the request in flight was answered; see [_justAnswered].
  final Stopwatch _sinceAnswer = Stopwatch();
  /// Set from a retarget or a resume until the next answer: the reconnect the transfer brought on itself.
  DateTime? _reconnectingSince;
  /// Reconnect time taken out of the progress clock; see [_progressNow].
  Duration _excluded = Duration.zero;
  /// Bytes at the start of the file the next look for a trailing index needs; `null` once it has looked.
  int? _headWanted;
  /// The start of the run on the progress clock, where [_assess] measures the least progress from.
  DateTime? _measuredSince;
  bool _stopped = false;
  bool _running = false;
  int _requests = 0;
  int _attempts = 0;
  int _lastFailedAttempt = 0;
  int _failures = 0;
  int _trickleFailures = 0;
  int _trickleBytes = 0;
  int _attemptWritten = 0;

  Fetcher(
      {required this.file,
      required this.url,
      this.authorization,
      HttpClient? client,
      Duration Function(int failures, bool readerWaiting)? backoff,
      this.silenceTimeout = defaultSilenceTimeout,
      this.flowingWithin = defaultFlowingWithin,
      this.recoveredAfter = defaultRecoveredAfter,
      this.minProgress = defaultMinProgress})
      : _client = client ?? (HttpClient()..connectionTimeout = silenceTimeout),
        _backoff = backoff ?? defaultBackoff;

  /// 1 s while a reader waits; otherwise 1 s doubling to 30 s.
  static Duration defaultBackoff(int failures, bool readerWaiting) {
    if (readerWaiting) return const Duration(seconds: 1);
    return Duration(seconds: min(30, 1 << min(failures - 1, 5)));
  }

  /// The next byte the current request will deliver; the frontier of the transfer.
  int get position => _position;

  /// Measured throughput in bytes per second, a moving average over one-second windows. Every whole second without a
  /// byte counts as a window with none, so the rate decays while the transfer stalls instead of keeping its last value.
  double get rate {
    final idle = _sinceChunk.elapsedMicroseconds ~/ 1000000;
    return idle == 0 ? _rate : _rate * pow(1 - rateAlpha, idle);
  }

  /// Whether a byte has arrived within [flowingWithin].
  bool get flowing => _sinceChunk.isRunning && _sinceChunk.elapsed < flowingWithin;

  bool get running => _running;

  /// Requests made so far; what a test or a log line counts.
  int get requests => _requests;

  /// Tries made so far, each counted as it starts — a request, or a connect that never became one.
  int get attempts => _attempts;

  /// The number in [attempts] of the latest try that failed; 0 for none. A failure of a try made after some moment is a
  /// judgement of the server since then, which [failingFor] alone is not.
  int get lastFailedAttempt => _lastFailedAttempt;

  /// The time the transfer is measured by: wall-clock time without the time the application spent suspended, and
  /// standing still while it is. On iOS the process is suspended in the background while nothing plays (spec 004, "On
  /// iOS"); wall-clock time goes on, the transfer does not, and the server has no part in that. Every time below —
  /// [failingFor], [notAnsweringFor], the window of arrivals — is taken from here.
  DateTime _now() => (_suspendedAt ?? DateTime.now()).subtract(_suspended);

  /// The application is about to be suspended: from now on time does not count, until [resume].
  void suspend() => _suspendedAt ??= DateTime.now();

  /// The application is back from a suspension. iOS reclaims a suspended application's sockets, so the request in
  /// flight is taken for interrupted, not failed, and the transfer reconnects at once from where it was.
  void resume() {
    final at = _suspendedAt;
    if (at == null) return;
    _suspended += DateTime.now().difference(at);
    _suspendedAt = null;
    // The sockets were reclaimed, not left unanswered by the server: the request made now has the whole silence timeout.
    _quietSince = null;
    if (_running && _request != null) {
      // The index at the end is fetched again as it was: pinned.
      _pinNext = _pinNext || _pinned;
      _interrupt(_retargetTo ?? _position);
    }
    _wakeUp();
  }

  /// How long every request has failed, from the first failure of the current streak; `null` while the server answers.
  Duration? get failingFor {
    final since = _failingSince;
    return since == null ? null : _now().difference(since);
  }

  /// How long the server has not been answering this transfer, for the user to see; `null` while it answers.
  ///
  /// Broader than [failingFor], which an answer of any size clears. It runs from the first failure or silence of a
  /// streak — or from the start of a [silenceTimeout] that brought fewer than [minProgress] bytes — and it goes on
  /// through answers that bring a portion and fall silent again, until bytes have flowed for [recoveredAfter].
  ///
  /// The least progress is measured on a clock that leaves out the reconnects the transfer brought on itself by a
  /// retarget or a resume, up to [reconnectAllowance] each and only once the next request is answered. A player that
  /// seeks often, over a link with a long round trip, then still counts as answered; a server that answers every
  /// request and sends nothing, or answers none, does not.
  Duration? get notAnsweringFor {
    final now = _now();
    _assess(now);
    final since = _troubleSince;
    return since == null ? null : now.difference(since);
  }

  void _assess(DateTime now) {
    if (_failingSince != null) {
      _troubleSince ??= _failingSince;
      return;
    }
    final window = _progressNow().subtract(silenceTimeout);
    final measuredSince = _measuredSince;
    if (_running && measuredSince != null && !measuredSince.isAfter(window) && _bytesSince(window) < minProgress) {
      _troubleSince ??= now.subtract(silenceTimeout);
      return;
    }
    final flowingSince = _flowingSince;
    if (_troubleSince != null && flowing && flowingSince != null && now.difference(flowingSince) >= recoveredAfter) {
      _troubleSince = null;
    }
  }

  int _bytesSince(DateTime t) {
    _forgetBefore(t);
    return _arrivals.fold(0, (sum, a) => sum + a.$2);
  }

  void _forgetBefore(DateTime t) {
    while (_arrivals.isNotEmpty && _arrivals.first.$1.isBefore(t)) {
      _arrivals.removeFirst();
    }
  }

  /// [_now] without the reconnects left out of the least progress.
  DateTime _progressNow() => _now().subtract(_excluded);

  /// Cuts a backoff short: a reader has come, and the server may be back.
  void wake() => _wakeUp();

  /// Fetches until the file is complete, or the run ends otherwise, starting from [from].
  Future<FetchOutcome> run(int from) async {
    if (_running) throw StateError('Fetcher is already running');
    _running = true;
    _stopped = false;
    _position = from;
    _measuredSince = _progressNow();
    _quietSince = null;
    _cutUnanswered = false;
    // The connect that starts a run is the transfer's own as much as a reconnect after a retarget: a run started where
    // the player reads, and moved at once, did not count it either when the retarget cut that first request unanswered.
    _reconnectingSince = _now();
    _troubleSince = null;
    _deferredTo = null;
    _pinNext = false;
    _headWanted = 16;
    _pinAt = null;
    _flowingSince = null;
    _arrivals.clear();
    _failures = 0;
    _trickleFailures = 0;
    _trickleBytes = 0;
    try {
      while (!_stopped) {
        // A retarget of the transfer's own — a resume, the index at the end — goes first; one that waits keeps waiting.
        if (_retargetTo == null && _deferredTo != null) {
          _retargetTo = _deferredTo;
          _deferredTo = null;
        }
        final target = _retargetTo;
        if (target != null) {
          _position = target;
          _retargetTo = null;
        }
        _pinned = _pinNext;
        _pinNext = false;
        final length = file.length;
        int start;
        int? end;
        if (length == null) {
          start = _position;
        } else {
          final gap = file.ranges.nextGap(_position, length);
          if (gap == null) return FetchOutcome.complete;
          (start, end) = gap;
        }

        final result = await _fetch(start, end);
        switch (result) {
          case _Attempt.done:
          case _Attempt.restarted:
            _failures = 0;
            _trickleFailures = 0;
            _trickleBytes = 0;
            _quietSince = null;
          case _Attempt.interrupted:
            break;
          case _Attempt.failed:
            _reconnectingSince = null;
            _lastFailedAttempt = _attempts;
            if (_attemptWritten > 0) {
              _failures = 0;
              _trickleBytes += _attemptWritten;
              _trickleFailures++;
              if (_trickleBytes >= minProgress) {
                _trickleBytes = 0;
                _trickleFailures = 0;
              }
            } else {
              _failures++;
            }
            _failingSince ??= _silentSince ?? _now();
            _quietSince = null;
            _troubleSince ??= _failingSince;
            if (!playerAttached && (_failures >= maxFailuresUnattended || _trickleFailures >= maxTrickleFailuresUnattended)) {
              return FetchOutcome.failed;
            }
            final backoffFailures = max(_failures, _trickleFailures);
            await _sleepUnlessInterrupted(_backoff(backoffFailures == 0 ? 1 : backoffFailures, readerWaiting));
          case _Attempt.fileChanged:
            return FetchOutcome.fileChanged;
          case _Attempt.noLength:
            return FetchOutcome.noLength;
          case _Attempt.writeFailed:
            return FetchOutcome.writeFailed;
        }
      }
      return FetchOutcome.stopped;
    } finally {
      _running = false;
      _request = null;
      _deferredTimer?.cancel();
      _deferredTimer = null;
    }
  }

  /// Continues from [offset] — the place the player now reads — aborting the request in flight, unless that request
  /// is about to close its gap: then the transfer moves there right after it.
  void retarget(int offset) {
    if (_closingSoon || _answerDue || _justAnswered) {
      _deferredTo = offset;
      // The reader that asked may not ask again — the endpoint asks once per offset — so the transfer itself looks
      // again until the request is done, falls silent, or slows down.
      _deferredTimer ??= Timer.periodic(deferredCheck, (_) => _checkDeferred());
      return;
    }
    _deferredTo = null;
    _pinNext = false;
    _cut(offset);
    _wakeUp();
  }

  void _checkDeferred() {
    final to = _deferredTo;
    if (to == null || _stopped || !_running) {
      _deferredTimer?.cancel();
      _deferredTimer = null;
      return;
    }
    // Between requests the run takes it up by itself.
    if ((_gapEnd == null && !_awaitingAnswer) || _retargetTo != null || _closingSoon || _answerDue || _justAnswered) return;
    _deferredTo = null;
    _pinNext = false;
    _cut(to);
  }

  /// A retarget's [_interrupt], which remembers a request cut before its answer.
  void _cut(int offset) {
    if (_awaitingAnswer) _cutUnanswered = true;
    _interrupt(offset);
  }

  /// [answerFloor], or twice the usual answer time when that is longer.
  Duration get _answerAllowance {
    final twice = _answerTime * 2;
    return twice > answerFloor ? twice : answerFloor;
  }

  /// Whether the request in flight was answered so lately that a retarget would cut it before it ran for what its
  /// reconnect cost — the usual answer time. Two reads that steer the transfer by turns, each as soon as a chunk
  /// arrives, would otherwise have every request over a slow link bring a chunk or two for a whole answer time.
  bool get _justAnswered {
    if (_awaitingAnswer || _gapEnd == null || _retargetTo != null || _stopped || !_sinceAnswer.isRunning) return false;
    return _sinceAnswer.elapsed < _answerTime;
  }

  /// Whether the request in flight — connecting, or asked and not answered — is let have its answer before a retarget
  /// cuts it. A request cut before its answer brings nothing — the next one waits for an answer again, over a new
  /// connection — and two reads that steer the transfer by turns, each every 250 ms, would cut every request over a
  /// link whose answers take longer than that. The request is waited for up to [_answerAllowance]; after a request was
  /// cut unanswered, the next one is waited for until its answer or its silence timeout, so a link slower than the
  /// allowance is answered all the same, while a dead connection is still left after one allowance.
  bool get _answerDue {
    if (!_awaitingAnswer || _retargetTo != null || _stopped) return false;
    return _cutUnanswered || _sinceSign.elapsed < _answerAllowance;
  }

  bool get _closingSoon {
    final end = _gapEnd;
    if (end == null || _retargetTo != null || _stopped || _sinceSign.elapsed >= liveWithin) return false;
    final left = end - _position;
    final r = rate;
    if (_pinned) return r == 0 || left <= r * maxPinTime.inMicroseconds / 1e6;
    if (r == 0) return left <= closingFloor;
    final within = max(closingTime.inMicroseconds, _answerTime.inMicroseconds);
    return left <= r * within / 1e6;
  }

  /// Aborts the request in flight to continue from [offset]. The reconnect that follows is the transfer's own doing.
  void _interrupt(int offset) {
    _retargetTo = offset;
    _reconnectingSince ??= _now();
    _request?.abort();
    _leave();
  }

  /// Resets the transfer back to the lowest missing gap from byte 0 (e.g. when a player detaches after seeking ahead
  /// of an in-progress server download's available frontier). Immediately interrupts any in-flight or deferred
  /// (`_answerDue`) request that is not already filling from the lowest gap, resets the unattended failure streak, and
  /// wakes the fetcher.
  void resetPosition() {
    if (!_running || _stopped) return;
    _failures = 0;
    _trickleFailures = 0;
    _trickleBytes = 0;
    _deferredTo = null;
    _deferredTimer?.cancel();
    _deferredTimer = null;
    _pinNext = false;
    _pinned = false;

    final length = file.length;
    final lowestStart = length == null ? 0 : file.ranges.nextGap(0, length)?.$1;
    if (lowestStart == null) return;

    final alreadyAtLowest = _retargetTo == null &&
        _failingSince == null &&
        (_position == lowestStart || (length != null && file.ranges.end(_position) == lowestStart));
    if (!alreadyAtLowest) {
      _cutUnanswered = false;
      _quietSince = null;
      _interrupt(0);
    }
    _wakeUp();
  }

  /// Ends the run as soon as the request in flight is aborted.
  void stop() {
    _stopped = true;
    _deferredTimer?.cancel();
    _deferredTimer = null;
    _request?.abort();
    _leave();
    _wakeUp();
  }

  void close() => _client.close(force: true);

  Completer<void>? _wake;

  /// Ends the body being read at once, rather than at its next chunk, which a silent server does not send.
  void _leave() {
    for (final leave in [_leaveConnect, _leaveBody]) {
      if (leave != null && !leave.isCompleted) leave.complete();
    }
  }

  void _wakeUp() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<void> _sleepUnlessInterrupted(Duration d) async {
    final wake = _wake = Completer<void>();
    await Future.any([Future.delayed(d), wake.future]);
    _wake = null;
  }

  Future<_Attempt> _fetch(int start, int? end) async {
    _gapEnd = end;
    // The request delivers from here; what is left of its gap is counted from here until it is answered.
    _position = start;
    _sinceSign
      ..reset()
      ..start();
    try {
      return await _fetchGap(start, end);
    } finally {
      _gapEnd = null;
      _pinned = false;
      _awaitingAnswer = false;
      _sinceAnswer
        ..stop()
        ..reset();
    }
  }

  Future<_Attempt> _fetchGap(int start, int? end) async {
    _attempts++;
    _attemptWritten = 0;
    _silentSince = null;
    _quietSince ??= _now();
    _request = null;
    _awaitingAnswer = true;
    final HttpClientRequest request;
    final HttpClientResponse response;
    final asked = Stopwatch()..start();
    try {
      // The connect has no request to abort yet: a retarget or a stop leaves it through [_leave], and so does its silence
      // timeout, which then counts as the server's silence. A connect left behind is aborted once it is made.
      final connecting = _client.getUrl(url);
      final leave = _leaveConnect = Completer<void>();
      final HttpClientRequest? made;
      try {
        made = await Future.any<HttpClientRequest?>([connecting, leave.future.then((_) => null)]).timeout(_answerWait());
      } on TimeoutException {
        unawaited(connecting.then((r) => r.abort(), onError: (Object _) {}));
        rethrow;
      } finally {
        _leaveConnect = null;
      }
      if (made == null) {
        unawaited(connecting.then((r) => r.abort(), onError: (Object _) {}));
        return _Attempt.interrupted;
      }
      request = _request = made;
      if (_interrupted) {
        request.abort();
        return _Attempt.interrupted;
      }
      _requests++;
      request.headers.set(HttpHeaders.rangeHeader, end == null ? 'bytes=$start-' : 'bytes=$start-${end - 1}');
      final ifRange = file.etag ?? file.lastModified;
      if (ifRange != null) request.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      if (authorization != null) request.headers.set(HttpHeaders.authorizationHeader, authorization!);
      response = await request.close().timeout(_answerWait());
    } on Object catch (e) {
      _awaitingAnswer = false;
      if (_interrupted) return _Attempt.interrupted;
      final timedOut = e is TimeoutException || (e is SocketException && e.message.contains('timed out'));
      if (timedOut && _suspendedAt != null) return _Attempt.interrupted;
      if (timedOut) _silent();
      AppLoggers.download.w('Playback download request for [$start, ${end ?? ''}) failed', error: e);
      return _Attempt.failed;
    }

    _awaitingAnswer = false;
    if (_interrupted) {
      await _abandon(response);
      return _Attempt.interrupted;
    }
    _cutUnanswered = false;
    _sinceAnswer
      ..reset()
      ..start();
    // A body that is not taken is abandoned, not drained: it can be the whole file.
    final lastModified = response.headers.value(HttpHeaders.lastModifiedHeader);
    final etag = _parseStrongEtag(response.headers.value(HttpHeaders.etagHeader));
    int offset;
    switch (response.statusCode) {
      case HttpStatus.partialContent:
        final range = _ContentRange.parse(response.headers.value(HttpHeaders.contentRangeHeader));
        if (range == null || range.start != start) {
          AppLoggers.download.w('Playback download got an unusable Content-Range: ${response.headers.value(HttpHeaders.contentRangeHeader)}');
          await _abandon(response);
          return _Attempt.failed;
        }
        if (range.total == null) {
          await _abandon(response);
          return _Attempt.noLength;
        }
        if (file.length == null) {
          file.setLength(range.total!, lastModified, etag: etag);
        } else if (file.length != range.total || (file.etag != null && etag != null && file.etag != etag)) {
          await _abandon(response);
          if (!restartOnChange) return _Attempt.fileChanged;
          await file.restart(range.total!, lastModified: lastModified, etag: etag);
          _answered();
          return _Attempt.restarted;
        } else if (file.etag == null && etag != null) {
          file.setEtag(etag);
        }
        offset = start;
      case HttpStatus.ok:
        // The whole file instead of the range: `If-Range` no longer matched, so the file changed — or, on the very
        // first request, the server ignored the range, and the body is simply the file from byte 0.
        if (response.contentLength < 0) {
          await _abandon(response);
          return _Attempt.noLength;
        }
        if (file.length == null) {
          file.setLength(response.contentLength, lastModified, etag: etag);
        } else if (restartOnChange) {
          // Nothing stored was served yet, so the new file simply replaces it, starting with this very body.
          await file.restart(response.contentLength, lastModified: lastModified, etag: etag);
        } else {
          await _abandon(response);
          return _Attempt.fileChanged;
        }
        offset = 0;
      default:
        AppLoggers.download.w('Playback download got ${response.statusCode} for [$start, ${end ?? ''})');
        await _drain(response);
        if (_interrupted) return _Attempt.interrupted;
        return _Attempt.failed;
    }

    _answered();
    final took = asked.elapsed < maxAnswerTime ? asked.elapsed : maxAnswerTime;
    _answerTime = _answerTime == Duration.zero ? took : took * answerAlpha + _answerTime * (1 - answerAlpha);
    _sinceSign.reset();
    final reconnecting = _reconnectingSince;
    if (reconnecting != null) {
      final cost = _now().difference(reconnecting);
      _excluded += cost < reconnectAllowance ? cost : reconnectAllowance;
      _reconnectingSince = null;
    }
    // An open-ended first request learns the length from its answer, and ends there.
    _gapEnd ??= file.length;
    _position = offset;
    var pinChecked = !_pinned;
    try {
      // The timer stops while the loop writes a chunk, which pauses the subscription: a slow disk is not a silent server.
      final leave = _leaveBody = Completer<void>();
      await for (final chunk in _until(response.timeout(silenceTimeout), leave.future)) {
        // Leaving the loop cancels the subscription, which closes the connection; `abort` alone does not stop a body
        // that is already arriving.
        if (_interrupted) break;
        final storedBefore = file.ranges.stored;
        try {
          await file.write(offset, chunk);
        } on FileSystemException catch (e) {
          return _cannotWrite(file.dataPath, e);
        }
        _attemptWritten += file.ranges.stored - storedBefore;
        offset += chunk.length;
        if (!pinChecked) pinChecked = await _checkPin(offset);
        _position = offset;
        _sinceSign.reset();
        _quietSince = _now();
        _measure(chunk.length);
        // The record is written anew beside the data, so it fails where the open data file does not: a directory
        // that became read-only, space that ran out between the two. Either way nothing more can be kept.
        if (file.checkpointDue) {
          try {
            await file.checkpoint();
          } on FileSystemException catch (e) {
            return _cannotWrite(file.statePath, e);
          }
        }
        final wanted = _headWanted;
        if (wanted != null && file.ranges.end(0) >= wanted) await _lookForTrailingMoov();
      }
    } on Object catch (e) {
      if (_interrupted) return _Attempt.interrupted;
      // Silence that came while the application was away says nothing about the server; the request is made again.
      if (e is TimeoutException && _suspendedAt != null) return _Attempt.interrupted;
      if (e is TimeoutException) _silent();
      AppLoggers.download.w('Playback download broke off at $offset', error: e);
      return _Attempt.failed;
    }
    if (_interrupted) return _Attempt.interrupted;
    // A closed range ends exactly at the gap's end; anything shorter is a connection cut short.
    if (end != null && offset < end) return _Attempt.failed;
    return _Attempt.done;
  }

  bool get _interrupted => _stopped || _retargetTo != null;

  /// What follows `mdat` is not always the index; anything else is fetched by the usual rules. Its type is read once
  /// the first 8 bytes from where it begins are stored, whichever requests and chunks brought them. Returns whether
  /// the pin is settled for the request that has reached [offset]: a request from the middle of the index, after a
  /// resume, past those bytes and without them, keeps the pin.
  Future<bool> _checkPin(int offset) async {
    final at = _pinAt;
    if (at == null) return true;
    if (file.ranges.end(at) >= at + 8) {
      final head = await file.read(at, 8);
      if (String.fromCharCodes(head, 4, 8) != 'moov') _pinned = false;
      return true;
    }
    return offset >= at + 8;
  }

  /// Fetches the end of the file next if the first bytes show an MP4 whose index follows `mdat`: the player reads it
  /// before it plays anything, and it is a fraction of the file.
  Future<void> _lookForTrailingMoov() async {
    final length = file.length;
    if (length == null) return;
    final head = await file.read(0, min(file.ranges.end(0), moovProbeLimit));
    switch (probeMoov(head, length)) {
      case MoovNeedsMore(:final bytes):
        _headWanted = bytes <= moovProbeLimit ? bytes : null;
      case MoovNotTrailing():
        _headWanted = null;
      case MoovTrailing(:final at):
        _headWanted = null;
        final missing = file.ranges.end(at) < length;
        // The start of the tail already stored shows its type here; the request then begins further on.
        if (missing && file.ranges.end(at) >= at + 8) {
          final type = await file.read(at, 8);
          if (String.fromCharCodes(type, 4, 8) != 'moov') return;
        }
        // A retarget already made — the player reading elsewhere, likely the index itself — is left alone, and the look
        // is not repeated: the player knows where to read now. One that waits for the request in flight is not made yet:
        // the index goes first, and that retarget right after it.
        if (playerAttached && missing && length - at <= maxTrailingMoov && _position < at && !_interrupted) {
          AppLoggers.download.i('Playback download of ${file.downloadId}: moov at $at of $length follows mdat, fetching it first');
          _pinAt = at;
          _pinNext = true;
          _interrupt(at);
        }
    }
  }

  /// How long the request being made waits for its answer: what is left of [silenceTimeout] since the server last said
  /// anything, but at least [_answerAllowance] — a silence that began before a retarget is not to leave the new
  /// connection no time to be answered — and never more than [silenceTimeout].
  Duration _answerWait() {
    final since = _quietSince;
    final left = since == null ? silenceTimeout : silenceTimeout - _now().difference(since);
    final allowance = _answerAllowance;
    final floor = allowance < silenceTimeout ? allowance : silenceTimeout;
    return left > floor ? left : floor;
  }

  /// The server said nothing for [silenceTimeout]: the request in flight is dropped, and a failure it starts is dated
  /// from the moment the server fell silent — not from when the timer fired, which a busy event loop delays.
  void _silent() {
    _request?.abort();
    _silentSince = _quietSince ?? _now().subtract(silenceTimeout);
  }

  _Attempt _cannotWrite(String path, FileSystemException e) {
    AppLoggers.download.e('Playback download cannot write $path', error: e);
    _request?.abort();
    return _Attempt.writeFailed;
  }

  /// The server answered with something the transfer goes on with.
  void _answered() {
    _failingSince = null;
    _quietSince = _now();
    onAnswer?.call();
  }

  void _measure(int bytes) {
    if (!flowing) _flowingSince = _now();
    final at = _progressNow();
    final last = _arrivals.isEmpty ? null : _arrivals.last;
    if (last != null && at.difference(last.$1) < _slice) {
      _arrivals.removeLast();
      _arrivals.addLast((last.$1, last.$2 + bytes));
    } else {
      _arrivals.addLast((at, bytes));
      _forgetBefore(at.subtract(silenceTimeout));
    }
    if (_sinceChunk.elapsedMicroseconds >= 1000000) {
      // The first byte after a pause: the rate keeps what the pause took from it, and a new window starts here.
      _rate = rate;
      _windowBytes = 0;
      _window.reset();
    }
    _sinceChunk
      ..reset()
      ..start();
    if (!_window.isRunning) _window.start();
    _windowBytes += bytes;
    final elapsed = _window.elapsedMicroseconds;
    if (elapsed >= 1000000) {
      final instant = _windowBytes * 1e6 / elapsed;
      _rate = _rate == 0 ? instant : rateAlpha * instant + (1 - rateAlpha) * _rate;
      _windowBytes = 0;
      _window.reset();
    }
  }

  Future<void> _drain(HttpClientResponse response) async {
    try {
      await response.drain<void>();
    } on Object {
      // Nothing to keep from an answer that is being thrown away.
    }
  }

  /// Returns [raw] trimmed iff it is a single strong HTTP entity-tag (`"..."`, never weak `W/`).
  static String? _parseStrongEtag(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.length < 2 || !trimmed.startsWith('"') || !trimmed.endsWith('"')) return null;
    if (trimmed.indexOf('"', 1) != trimmed.length - 1) return null;
    return trimmed;
  }

  /// Closes the connection without reading the body: cancelling the subscription is what stops one that is arriving.
  Future<void> _abandon(HttpClientResponse response) async {
    _request?.abort();
    try {
      await response.listen(null).cancel();
    } on Object {
      // Nothing to keep from an answer that is being thrown away.
    }
  }
}

enum _Attempt { done, restarted, interrupted, failed, fileChanged, noLength, writeFailed }

/// [source] until [end] completes; then the stream ends, and its subscription to [source] is cancelled.
Stream<T> _until<T>(Stream<T> source, Future<void> end) {
  StreamSubscription<T>? sub;
  final out = StreamController<T>(sync: true);
  out
    ..onListen = () {
      sub = source.listen(out.add, onError: out.addError, onDone: out.close);
      end.then((_) {
        sub?.cancel();
        out.close();
      });
    }
    ..onPause = (() => sub?.pause())
    ..onResume = (() => sub?.resume())
    ..onCancel = (() => sub?.cancel());
  return out.stream;
}

class _ContentRange {
  final int start;
  final int end;
  final int? total;

  _ContentRange(this.start, this.end, this.total);

  static final _re = RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$');

  static _ContentRange? parse(String? value) {
    final m = value == null ? null : _re.firstMatch(value.trim());
    if (m == null) return null;
    return _ContentRange(int.parse(m[1]!), int.parse(m[2]!), m[3] == '*' ? null : int.parse(m[3]!));
  }
}
