import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' as math;
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_service.dart';

/// Voice notes kept on this phone: their own small cache, dropped after a
/// week unplayed.
abstract final class ChatVoiceCache {
  static final manager = CacheManager(
    Config(
      'chat_voice',
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 100,
    ),
  );

  static Future<void> evict(String url) async {
    if (url.isEmpty) return;
    try {
      await manager.removeFile(url);
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      await manager.emptyCache();
    } catch (_) {}
  }
}

/// A finished recording, still on this phone.
class VoiceRecording {
  final String path;
  final Duration duration;
  final List<int> waveform;
  const VoiceRecording(this.path, this.duration, this.waveform);
}

/// Records one voice note at a time: AAC, mono, 32 kbps (about 240 KB a
/// minute), at most [maxLength].
class ChatVoiceRecorder {
  static const maxLength = Duration(minutes: 10);
  static const minLength = Duration(milliseconds: 800);

  final _recorder = AudioRecorder();
  final _watch = Stopwatch();
  StreamSubscription<Amplitude>? _levelsSub;
  Timer? _ticker;
  Future<bool>? _starting;
  String? _path;

  /// Loudness so far (0-1), about ten a second.
  final levels = ValueNotifier<List<double>>(const []);

  /// How long it has been recording.
  final elapsed = ValueNotifier<Duration>(Duration.zero);

  /// Called once when [maxLength] is reached.
  VoidCallback? onMaxLength;

  bool get isRecording => _path != null;

  /// The microphone wasn't allowed on the last start.
  bool denied = false;

  /// Starts recording; true once it is.
  Future<bool> start() => _starting = _start();

  Future<bool> _start() async {
    try {
      // Asks the first time; a release during the question ends as "too
      // short", which is right.
      denied = !await _recorder.hasPermission();
      if (denied) return false;
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 32000,
          sampleRate: 22050,
          numChannels: 1,
        ),
        path: path,
      );
      _path = path;
      levels.value = const [];
      elapsed.value = Duration.zero;
      _watch
        ..reset()
        ..start();
      _levelsSub = _recorder
          .onAmplitudeChanged(const Duration(milliseconds: 100))
          .listen((a) {
            // dBFS: about -50 is quiet room, 0 is as loud as it gets.
            final level = ((a.current + 50) / 50).clamp(0.0, 1.0);
            levels.value = [...levels.value, level];
          });
      _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
        elapsed.value = _watch.elapsed;
        if (_watch.elapsed >= maxLength) {
          _ticker?.cancel();
          onMaxLength?.call();
        }
      });
      return true;
    } catch (e) {
      dev.log('Voice recording not started: $e', name: 'ChatVoiceRecorder');
      return false;
    }
  }

  void _halt() {
    _ticker?.cancel();
    _levelsSub?.cancel();
    _watch.stop();
  }

  /// Stops and returns the recording, or null if it was too short.
  Future<VoiceRecording?> stop() async {
    if (!await (_starting ?? Future.value(false))) return null;
    _starting = null;
    _halt();
    final path = await _recorder.stop() ?? _path;
    _path = null;
    final length = _watch.elapsed;
    if (path == null) return null;
    if (length < minLength) {
      _deleteQuietly(path);
      return null;
    }
    return VoiceRecording(path, length, ChatVoice.waveformOf(levels.value));
  }

  /// Stops and throws the recording away.
  Future<void> cancel() async {
    if (!await (_starting ?? Future.value(false))) return;
    _starting = null;
    _halt();
    final path = _path;
    _path = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (path != null) _deleteQuietly(path);
  }

  void dispose() {
    _halt();
    _recorder.dispose();
    levels.dispose();
    elapsed.dispose();
  }
}

void _deleteQuietly(String path) {
  File(path).delete().catchError((_) => File(path));
}

/// A voice note on its way: shown in the chat with its progress, or "tap to
/// retry" if the upload failed.
class PendingVoice {
  /// Also the message id, and the file name in chats/{chatId}/.
  final String id;
  final String chatId;
  final String me;
  final VoiceRecording recording;
  final ReplyRef? replyTo;
  final int retentionDays;
  final DateTime sentAt;

  double progress = 0;
  bool failed = false;
  bool _uploaded = false;
  String? _url;

  PendingVoice({
    required this.id,
    required this.chatId,
    required this.me,
    required this.recording,
    required this.replyTo,
    required this.retentionDays,
    required this.sentAt,
  });
}

/// Uploads voice notes, then sends their messages; keeps going after you
/// leave the chat.
class ChatVoiceSender {
  ChatVoiceSender._();
  static final instance = ChatVoiceSender._();

  static const _uuid = Uuid();
  final _pending = <String, ValueNotifier<List<PendingVoice>>>{};

  ValueNotifier<List<PendingVoice>> _of(String chatId) =>
      _pending.putIfAbsent(chatId, () => ValueNotifier(const []));

  ValueListenable<List<PendingVoice>> pendingFor(String chatId) => _of(chatId);

  void _changed(String chatId) {
    final n = _of(chatId);
    n.value = List.of(n.value);
  }

  void _remove(PendingVoice v) {
    final n = _of(v.chatId);
    n.value = n.value.where((x) => x != v).toList();
    _deleteQuietly(v.recording.path);
  }

  void send({
    required ChatService service,
    required ChatThread chat,
    required String me,
    required VoiceRecording recording,
    ReplyRef? replyTo,
    void Function(String message)? onError,
  }) {
    final v = PendingVoice(
      id: _uuid.v4(),
      chatId: chat.id,
      me: me,
      recording: recording,
      replyTo: replyTo,
      retentionDays: chat.retentionDays,
      sentAt: DateTime.now(),
    );
    final n = _of(chat.id);
    n.value = [...n.value, v];
    unawaited(_upload(service, v, onError));
  }

  void retry(
    ChatService service,
    PendingVoice v, {
    void Function(String message)? onError,
  }) {
    if (!v.failed) return;
    unawaited(_upload(service, v, onError));
  }

  /// Gives up on a failed voice note (an uploaded file is swept later).
  void discard(PendingVoice v) => _remove(v);

  Future<void> _upload(
    ChatService service,
    PendingVoice v,
    void Function(String message)? onError,
  ) async {
    v.failed = false;
    _changed(v.chatId);
    final ref = FirebaseStorage.instance.ref('chats/${v.chatId}/${v.id}');
    try {
      final bytes = await File(v.recording.path).readAsBytes();
      if (!v._uploaded) {
        final task = ref.putData(
          bytes,
          SettableMetadata(
            contentType: 'audio/mp4',
            cacheControl: 'private, max-age=2592000',
          ),
        );
        final sub = task.snapshotEvents.listen((s) {
          if (s.totalBytes > 0) {
            v.progress = s.bytesTransferred / s.totalBytes;
            _changed(v.chatId);
          }
        }, onError: (_) {});
        try {
          await task;
        } finally {
          await sub.cancel();
        }
        v._uploaded = true;
      }
      final url = v._url ??= await ref.getDownloadURL();
      // My own voice note plays from this copy: never downloaded again.
      try {
        await ChatVoiceCache.manager.putFile(url, bytes, fileExtension: 'm4a');
      } catch (_) {}
      service.sendVoice(
        chatId: v.chatId,
        id: v.id,
        me: v.me,
        voice: ChatVoice(
          path: ref.fullPath,
          url: url,
          durationMs: math.max(1, v.recording.duration.inMilliseconds),
          waveform: v.recording.waveform,
        ),
        replyTo: v.replyTo,
        retentionDays: v.retentionDays,
        onError: (_) => onError?.call("A voice message couldn't be sent."),
      );
      v.progress = 1;
      _changed(v.chatId);
      Future.delayed(const Duration(seconds: 5), () => _remove(v));
    } catch (e) {
      dev.log('Voice upload failed: $e', name: 'ChatVoiceSender');
      v.failed = true;
      _changed(v.chatId);
      onError?.call(
        "A voice message couldn't be uploaded. Tap it to try again.",
      );
    }
  }
}

/// What the voice player is doing.
@immutable
class VoicePlayback {
  /// The message playing or paused (null when stopped).
  final String? messageId;
  final String? chatId;
  final bool playing;

  /// Fetching the file before it starts.
  final bool loading;
  final Duration position;
  final Duration duration;

  const VoicePlayback({
    this.messageId,
    this.chatId,
    this.playing = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
  });

  static const stopped = VoicePlayback();

  /// 0-1 through the note.
  double get fraction => duration.inMilliseconds <= 0
      ? 0
      : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

  VoicePlayback copyWith({
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
  }) => VoicePlayback(
    messageId: messageId,
    chatId: chatId,
    playing: playing ?? this.playing,
    loading: loading ?? this.loading,
    position: position ?? this.position,
    duration: duration ?? this.duration,
  );
}

/// Plays one voice note at a time, app-wide. Starting another stops the
/// first, as in WhatsApp.
class ChatVoicePlayer {
  ChatVoicePlayer._();
  static final instance = ChatVoicePlayer._();

  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _subs = [];

  final state = ValueNotifier<VoicePlayback>(VoicePlayback.stopped);

  /// 1×, 1.5× or 2×, kept for the next note too.
  final speed = ValueNotifier<double>(1);

  AudioPlayer _ensure() {
    final existing = _player;
    if (existing != null) return existing;
    final p = AudioPlayer();
    _subs.add(
      p.positionStream.listen((pos) {
        if (state.value.messageId == null) return;
        state.value = state.value.copyWith(position: pos);
      }),
    );
    _subs.add(
      p.playerStateStream.listen((s) {
        if (state.value.messageId == null) return;
        if (s.processingState == ProcessingState.completed) {
          // Finished: back to the start, ready to play again.
          p.pause();
          p.seek(Duration.zero);
          state.value = state.value.copyWith(
            playing: false,
            position: Duration.zero,
          );
          return;
        }
        state.value = state.value.copyWith(playing: s.playing);
      }),
    );
    return _player = p;
  }

  /// Plays (or resumes) [messageId], from [fraction] of the way in if set.
  Future<void> play({
    required String chatId,
    required String messageId,
    required ChatVoice voice,
    double? fraction,
  }) async {
    final p = _ensure();
    final current = state.value;
    if (current.messageId == messageId && !current.loading) {
      if (fraction != null) {
        await p.seek(_at(fraction, current.duration));
      }
      await p.play();
      return;
    }
    await p.stop();
    state.value = VoicePlayback(
      messageId: messageId,
      chatId: chatId,
      loading: true,
      duration: voice.duration,
    );
    try {
      final file = await ChatVoiceCache.manager.getSingleFile(voice.url);
      if (state.value.messageId != messageId) return; // another took over
      final length = await p.setFilePath(file.path) ?? voice.duration;
      await p.setSpeed(speed.value);
      if (fraction != null) await p.seek(_at(fraction, length));
      state.value = state.value.copyWith(loading: false, duration: length);
      unawaited(p.play());
    } catch (e) {
      dev.log('Voice note not played: $e', name: 'ChatVoicePlayer');
      if (state.value.messageId == messageId) {
        state.value = VoicePlayback.stopped;
      }
      rethrow;
    }
  }

  Duration _at(double fraction, Duration length) => Duration(
    milliseconds: (length.inMilliseconds * fraction.clamp(0.0, 1.0)).round(),
  );

  Future<void> pause() async => _player?.pause();

  /// Moves the playing (or paused) note to [fraction].
  Future<void> seek(double fraction) async {
    final p = _player;
    if (p == null || state.value.messageId == null) return;
    final at = _at(fraction, state.value.duration);
    state.value = state.value.copyWith(position: at);
    await p.seek(at);
  }

  /// 1× → 1.5× → 2× → 1×.
  Future<void> cycleSpeed() async {
    final next = switch (speed.value) {
      1 => 1.5,
      1.5 => 2.0,
      _ => 1.0,
    };
    speed.value = next;
    await _player?.setSpeed(next);
  }

  /// Stops whatever is playing ([chatId]: only if it's from that chat).
  Future<void> stop({String? chatId}) async {
    if (chatId != null && state.value.chatId != chatId) return;
    state.value = VoicePlayback.stopped;
    await _player?.stop();
  }
}
