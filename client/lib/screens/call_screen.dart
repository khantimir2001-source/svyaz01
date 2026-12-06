import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../network/network_service.dart';

class CallScreen extends StatefulWidget {
  const CallScreen(
      {super.key,
      required this.callId,
      required this.callType,
      required this.peerName,
      required this.isCaller});
  final String callId;
  final String callType;
  final String peerName;
  final bool isCaller;
  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final _network = NetworkService.instance;
  final RTCVideoRenderer _local = RTCVideoRenderer();
  final RTCVideoRenderer _remote = RTCVideoRenderer();
  RTCPeerConnection? _peer;
  MediaStream? _localStream;
  StreamSubscription<Map<String, dynamic>>? _events;
  bool _ready = false, _muted = false, _cameraOff = false, _ended = false;
  final List<RTCIceCandidate> _pendingCandidates = [];
  final List<Map<String, dynamic>> _queuedSignals = [];
  bool _mediaDisposed = false;
  Timer? _disconnectTimer;
  Timer? _connectTimeout;
  Timer? _iceRestartTimer;
  bool _connectedOnce = false;
  bool _iceRestarting = false;
  int _iceRestartAttempts = 0;
  String _status = 'Подключение…';
  bool get _video => widget.callType == 'video';

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _local.initialize();
      await _remote.initialize();
      _events = _network.callEvents.listen(_handleSignal);
      // TURN credentials are short-lived and issued by the authenticated server.
      // If TURN is not configured server-side, the endpoint returns STUN only.
      List<Map<String, dynamic>> iceServers;
      try {
        iceServers = await _network.callIceConfig();
      } catch (_) {
        // Keep calls usable in development if the ICE-config endpoint is unavailable.
        iceServers = [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ];
      }
      final config = <String, dynamic>{
        'iceServers': iceServers,
        'sdpSemantics': 'unified-plan',
      };
      _peer = await createPeerConnection(config);
      _peer!.onIceCandidate = (candidate) {
        if (candidate.candidate == null) return;
        _network.sendCallSignal('call_ice', widget.callId, {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        });
      };
      _peer!.onTrack = (event) {
        if (event.streams.isNotEmpty) {
          _remote.srcObject = event.streams.first;
          if (mounted) setState(() => _status = 'На связи');
        }
      };
      _peer!.onConnectionState = (state) {
        if (!mounted || _ended) return;
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _connectedOnce = true;
          _iceRestartAttempts = 0;
          _iceRestarting = false;
          _iceRestartTimer?.cancel();
          _disconnectTimer?.cancel();
          _connectTimeout?.cancel();
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
          _disconnectTimer?.cancel();
          _disconnectTimer = Timer(const Duration(seconds: 5), () {
            if (!mounted || _ended) return;
            if (!_connectedOnce) {
              setState(() => _status = 'Соединение устанавливается…');
              return;
            }
            _restartIce();
          });
        } else if (state ==
            RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
          _disconnectTimer?.cancel();
          _connectTimeout?.cancel();
          _restartIce();
        }
        if (!mounted) return;
        setState(() => _status = switch (state) {
              RTCPeerConnectionState.RTCPeerConnectionStateConnected =>
                'На связи',
              RTCPeerConnectionState.RTCPeerConnectionStateConnecting =>
                'Соединяем…',
              RTCPeerConnectionState.RTCPeerConnectionStateDisconnected =>
                'Восстанавливаем соединение…',
              RTCPeerConnectionState.RTCPeerConnectionStateFailed =>
                'Не удалось установить соединение',
              RTCPeerConnectionState.RTCPeerConnectionStateClosed =>
                'Звонок завершён',
              _ => 'Ожидание соединения…',
            });
      };
      _peer!.onIceConnectionState = (state) {
        if (!mounted || _ended) return;
        if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
            state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
          _iceRestartTimer?.cancel();
          _iceRestarting = false;
        } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          setState(() => _status =
              'Сеть не пропускает медиатрафик. Пробуем восстановить связь…');
          _restartIce();
        } else if (state ==
                RTCIceConnectionState.RTCIceConnectionStateDisconnected &&
            _connectedOnce) {
          setState(() => _status = 'Пытаемся восстановить связь…');
        }
      };
      _localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': _video ? {'facingMode': 'user'} : false,
      });
      _local.srcObject = _localStream;
      for (final track in _localStream!.getTracks()) {
        await _peer!.addTrack(track, _localStream!);
      }
      _connectTimeout = Timer(const Duration(seconds: 40), () {
        if (!mounted || _ended || _connectedOnce) return;
        setState(() => _status =
            'Долго нет соединения. Проверьте интернет или настройки TURN');
      });
      if (widget.isCaller) {
        final offer = await _peer!.createOffer(
            {'offerToReceiveAudio': true, 'offerToReceiveVideo': _video});
        await _peer!.setLocalDescription(offer);
        _network.sendCallSignal('call_offer', widget.callId,
            {'sdp': offer.sdp, 'type': offer.type});
      }
      if (mounted)
        setState(() {
          _ready = true;
          _status = widget.isCaller ? 'Вызов…' : 'Подключение…';
        });
      final buffered = _network.recentCallEvents(widget.callId);
      final pending = _queuedSignals
          .where((queued) => !buffered.any((saved) => identical(saved, queued)))
          .toList();
      _queuedSignals.clear();
      for (final event in [...buffered, ...pending]) {
        await _handleSignal(event);
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Не удалось запустить звонок: $e');
    }
  }

  Future<void> _handleSignal(Map<String, dynamic> event) async {
    if ('${event['callId'] ?? ''}' != widget.callId) return;
    if (event['type'] == 'call_signal' && _peer == null) {
      _queuedSignals.add(event);
      return;
    }
    if (event['type'] == 'call_state') {
      final status = '${event['status'] ?? ''}';
      if (['ended', 'rejected', 'missed'].contains(status) &&
          mounted &&
          !_ended) {
        _ended = true;
        await _disposeMedia();
        if (mounted) Navigator.of(context).pop();
      }
      return;
    }
    if (event['type'] != 'call_signal') return;
    final signal = event['signal'];
    if (signal is! Map || _peer == null) return;
    final type = signal['type'];
    final payload = signal['payload'];
    if (payload is! Map) return;
    try {
      if (type == 'call_offer' && !widget.isCaller) {
        await _peer!.setRemoteDescription(
            RTCSessionDescription('${payload['sdp']}', '${payload['type']}'));
        for (final candidate in _pendingCandidates) {
          await _peer!.addCandidate(candidate);
        }
        _pendingCandidates.clear();
        final answer = await _peer!.createAnswer(
            {'offerToReceiveAudio': true, 'offerToReceiveVideo': _video});
        await _peer!.setLocalDescription(answer);
        _network.sendCallSignal('call_answer_sdp', widget.callId,
            {'sdp': answer.sdp, 'type': answer.type});
      } else if (type == 'call_answer_sdp' && widget.isCaller) {
        await _peer!.setRemoteDescription(
            RTCSessionDescription('${payload['sdp']}', '${payload['type']}'));
        for (final candidate in _pendingCandidates) {
          await _peer!.addCandidate(candidate);
        }
        _pendingCandidates.clear();
      } else if (type == 'call_ice') {
        final candidate = RTCIceCandidate(
            '${payload['candidate']}',
            payload['sdpMid']?.toString(),
            payload['sdpMLineIndex'] is num
                ? (payload['sdpMLineIndex'] as num).toInt()
                : null);
        final description = await _peer!.getRemoteDescription();
        if (description == null) {
          _pendingCandidates.add(candidate);
        } else {
          await _peer!.addCandidate(candidate);
        }
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Ошибка согласования: $e');
    }
  }

  Future<void> _restartIce() async {
    // Only the caller initiates renegotiation to avoid simultaneous-offer glare.
    if (!widget.isCaller ||
        _ended ||
        _mediaDisposed ||
        _peer == null ||
        _iceRestarting ||
        _iceRestartAttempts >= 2) return;
    _iceRestarting = true;
    _iceRestartAttempts++;
    if (mounted) {
      setState(() => _status = 'Восстанавливаем сетевое соединение…');
    }
    try {
      // ICE restart renegotiates network candidates without ending the call.
      final offer = await _peer!.createOffer({
        'iceRestart': true,
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': _video,
      });
      await _peer!.setLocalDescription(offer);
      _network.sendCallSignal('call_offer', widget.callId, {
        'sdp': offer.sdp,
        'type': offer.type,
      });
      _iceRestartTimer?.cancel();
      _iceRestartTimer = Timer(const Duration(seconds: 15), () {
        if (!mounted || _ended || _mediaDisposed) return;
        if (_iceRestarting) {
          _iceRestarting = false;
          setState(
              () => _status = 'Не удалось восстановить связь. Проверьте сеть');
        }
      });
    } catch (e) {
      _iceRestarting = false;
      if (mounted && !_ended) {
        setState(() => _status = 'Не удалось восстановить соединение');
      }
    }
  }

  void _toggleMic() {
    _muted = !_muted;
    for (final track
        in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_muted;
    }
    if (mounted) setState(() {});
  }

  void _toggleCamera() {
    _cameraOff = !_cameraOff;
    for (final track
        in _localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !_cameraOff;
    }
    if (mounted) setState(() {});
  }

  Future<void> _end() async {
    if (_ended) return;
    _ended = true;
    try {
      await _network.endCall(widget.callId);
    } catch (_) {}
    await _disposeMedia();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _disposeMedia() async {
    if (_mediaDisposed) return;
    _mediaDisposed = true;
    _disconnectTimer?.cancel();
    _connectTimeout?.cancel();
    _iceRestartTimer?.cancel();
    await _events?.cancel();
    try {
      await _peer?.close();
    } catch (_) {}
    for (final track in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      await track.stop();
    }
    await _localStream?.dispose();
    await _local.dispose();
    await _remote.dispose();
  }

  @override
  void dispose() {
    if (!_mediaDisposed) {
      _disconnectTimer?.cancel();
      _connectTimeout?.cancel();
      _iceRestartTimer?.cancel();
      _events?.cancel();
      _peer?.close();
      for (final track in _localStream?.getTracks() ?? <MediaStreamTrack>[]) {
        track.stop();
      }
      _localStream?.dispose();
      _local.dispose();
      _remote.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _end();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF100B10),
        body: SafeArea(
            child: Stack(children: [
          if (_video && _remote.srcObject != null)
            Positioned.fill(
                child: RTCVideoView(_remote,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitCover)),
          if (_video && _remote.srcObject == null)
            const Positioned.fill(
                child: Center(
                    child: Icon(Icons.videocam_off_outlined,
                        size: 74, color: Colors.white24))),
          Positioned(
              top: 28,
              left: 20,
              right: 20,
              child: Column(children: [
                Text(widget.peerName,
                    style: const TextStyle(
                        fontSize: 26, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(_status, style: const TextStyle(color: Colors.white60))
              ])),
          if (_video)
            Positioned(
                right: 18,
                bottom: 120,
                width: 112,
                height: 156,
                child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: RTCVideoView(_local,
                        mirror: true,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitCover))),
          if (!_video)
            const Positioned.fill(
                child: Center(
                    child: Icon(Icons.person,
                        size: 110, color: Color(0xFFD36A8D)))),
          Positioned(
              bottom: 35,
              left: 20,
              right: 20,
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _control(
                        _muted ? Icons.mic_off : Icons.mic,
                        _muted ? 'Включить звук' : 'Выключить звук',
                        _toggleMic),
                    if (_video)
                      _control(_cameraOff ? Icons.videocam_off : Icons.videocam,
                          'Камера', _toggleCamera),
                    _control(Icons.call_end, 'Завершить', _end, danger: true),
                  ])),
        ])),
      ));

  Widget _control(IconData icon, String label, VoidCallback action,
          {bool danger = false}) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        IconButton.filled(
            onPressed: action,
            icon: Icon(icon),
            style: IconButton.styleFrom(
                backgroundColor:
                    danger ? Colors.redAccent : const Color(0xFF392632),
                foregroundColor: Colors.white,
                fixedSize: const Size(58, 58))),
        const SizedBox(height: 5),
        Text(label,
            style: const TextStyle(fontSize: 10, color: Colors.white70)),
      ]);
}
