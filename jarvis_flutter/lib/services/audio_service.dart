import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_session/audio_session.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

enum AudioServiceState { idle, recording, playing, error }

/// Handles mic recording and local audio playback (for future use).
/// The server-side STT (via /api/listen) is the primary voice flow.
class AudioService extends ChangeNotifier {
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();

  AudioServiceState _state = AudioServiceState.idle;
  AudioServiceState get state => _state;

  bool get isRecording => _state == AudioServiceState.recording;
  bool get isPlaying => _state == AudioServiceState.playing;

  String? _recordingPath;
  StreamSubscription? _playerSub;

  Future<void> init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration(
      avAudioSessionCategory: AVAudioSessionCategory.playAndRecord,
      avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.defaultToSpeaker,
      avAudioSessionMode: AVAudioSessionMode.spokenAudio,
      avAudioSessionRouteSharingPolicy: AVAudioSessionRouteSharingPolicy.defaultPolicy,
      avAudioSessionSetActiveOptions: AVAudioSessionSetActiveOptions.none,
      androidAudioAttributes: AndroidAudioAttributes(
        contentType: AndroidAudioContentType.speech,
        flags: AndroidAudioFlags.none,
        usage: AndroidAudioUsage.voiceCommunication,
      ),
      androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
      androidWillPauseWhenDucked: true,
    ));

    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) {
        _setState(AudioServiceState.idle);
      }
    });
  }

  // ── Permissions ───────────────────────────────────────────────────────────
  Future<bool> requestMicPermission() async {
    if (kIsWeb) return true;
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  // ── Recording ─────────────────────────────────────────────────────────────
  Future<String?> startRecording() async {
    if (!await requestMicPermission()) return null;

    final dir = await getTemporaryDirectory();
    _recordingPath = '${dir.path}/jarvis_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 128000,
        sampleRate: 44100,
        numChannels: 1,
      ),
      path: _recordingPath!,
    );

    _setState(AudioServiceState.recording);
    return _recordingPath;
  }

  Future<String?> stopRecording() async {
    if (!isRecording) return null;
    final path = await _recorder.stop();
    _setState(AudioServiceState.idle);
    return path;
  }

  Future<void> cancelRecording() async {
    if (isRecording) {
      await _recorder.cancel();
      _setState(AudioServiceState.idle);
    }
  }

  // ── Playback ──────────────────────────────────────────────────────────────
  Future<void> playFile(String path) async {
    if (isRecording) return;
    _setState(AudioServiceState.playing);
    await _player.setFilePath(path);
    await _player.play();
  }

  Future<void> playUrl(String url) async {
    if (isRecording) return;
    _setState(AudioServiceState.playing);
    await _player.setUrl(url);
    await _player.play();
  }

  Future<void> stopPlayback() async {
    await _player.stop();
    _setState(AudioServiceState.idle);
  }

  // ── Amplitude monitoring ──────────────────────────────────────────────────
  /// Returns a 0.0–1.0 amplitude value for visualiser.
  Future<double> getAmplitude() async {
    if (!isRecording) return 0.0;
    final amp = await _recorder.getAmplitude();
    // dBFS is negative: -160 (silence) → 0 (max)
    final clamped = (amp.current.clamp(-60.0, 0.0) + 60.0) / 60.0;
    return clamped;
  }

  void _setState(AudioServiceState s) {
    _state = s;
    notifyListeners();
  }

  @override
  void dispose() {
    _playerSub?.cancel();
    _recorder.dispose();
    _player.dispose();
    super.dispose();
  }
}
