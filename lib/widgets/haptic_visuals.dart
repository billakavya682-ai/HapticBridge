import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../haptics/haptic_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// Draws a rendered pattern as bars: width = duration, height = intensity.
/// While the same pattern is playing, a cursor follows the vibration.
class PatternTimeline extends StatefulWidget {
  const PatternTimeline(this.rendered, {super.key, this.height = 54});

  final RenderedHaptic rendered;
  final double height;

  @override
  State<PatternTimeline> createState() => _PatternTimelineState();
}

class _PatternTimelineState extends State<PatternTimeline>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _state = AppState.instance;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _state.playback.addListener(_onPlayback);
    _onPlayback();
  }

  void _onPlayback() {
    final playback = _state.playback.value;
    final mine = playback != null &&
        _sameWaveform(playback.rendered, widget.rendered);
    if (mine && !_ticker.isActive) {
      _ticker.start();
    } else if (!mine && _ticker.isActive) {
      _ticker.stop();
      if (mounted) setState(() => _progress = null);
    }
  }

  bool _sameWaveform(RenderedHaptic a, RenderedHaptic b) {
    if (identical(a, b)) return true;
    if (a.timings.length != b.timings.length) return false;
    for (var i = 0; i < a.timings.length; i++) {
      if (a.timings[i] != b.timings[i]) return false;
    }
    return true;
  }

  void _onTick(Duration _) {
    final playback = _state.playback.value;
    if (playback == null) return;
    setState(() => _progress = playback.progressAt(DateTime.now()));
  }

  @override
  void dispose() {
    _state.playback.removeListener(_onPlayback);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rendered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: widget.height,
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(10),
          ),
          child: CustomPaint(
            painter: _TimelinePainter(r, _progress),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${r.pulseCount} pulses • ${(r.totalMs / 1000).toStringAsFixed(1)} s'
          ' • ${r.frames}× • short ${r.unitMs.round()} ms / long ${r.dashMs.round()} ms'
          '${r.usesAmplitude ? ' • amplitude ${(r.intensity * 100).round()}%' : ''}',
          style: const TextStyle(color: Colors.white38, fontSize: 11),
        ),
      ],
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter(this.rendered, this.progress);

  final RenderedHaptic rendered;
  final double? progress;

  @override
  void paint(Canvas canvas, Size size) {
    final total = rendered.totalMs;
    if (total <= 0) return;
    final baseline = Paint()
      ..color = Colors.white12
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 1), Offset(size.width, size.height - 1),
        baseline);

    var t = 0;
    final now = progress == null ? null : progress! * total;
    for (var i = 0; i < rendered.timings.length; i++) {
      final duration = rendered.timings[i];
      if (i.isOdd) {
        final level = rendered.usesAmplitude
            ? rendered.amplitudes[i] / 255
            : 1.0;
        final height = size.height * (0.3 + 0.7 * level);
        final left = t / total * size.width;
        final width = (duration / total * size.width).clamp(1.5, size.width);
        final active = now != null && now >= t && now < t + duration;
        final paint = Paint()
          ..color = active ? Colors.white : purple.withValues(alpha: 0.9);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, size.height - height, width, height),
            const Radius.circular(2),
          ),
          paint,
        );
      }
      t += duration;
    }
    if (now != null) {
      final x = now / total * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = purpleLight
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.rendered != rendered;
}

/// App bar icon that glows in sync with the vibration motor. It also acts as a
/// visual fallback on phones without a vibrator.
class LivePulseIcon extends StatefulWidget {
  const LivePulseIcon({super.key});

  @override
  State<LivePulseIcon> createState() => _LivePulseIconState();
}

class _LivePulseIconState extends State<LivePulseIcon>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _state = AppState.instance;
  bool _on = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      final playback = _state.playback.value;
      final on = playback != null && playback.isOnAt(DateTime.now());
      if (on != _on) setState(() => _on = on);
    });
    _state.playback.addListener(_changed);
  }

  void _changed() {
    if (_state.playback.value != null) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      if (_ticker.isActive) _ticker.stop();
      if (_on && mounted) setState(() => _on = false);
    }
  }

  @override
  void dispose() {
    _state.playback.removeListener(_changed);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 60),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _on ? purple.withValues(alpha: 0.45) : Colors.transparent,
        boxShadow: _on
            ? [BoxShadow(color: purple.withValues(alpha: 0.8), blurRadius: 14)]
            : const [],
      ),
      child: Icon(Icons.vibration, color: _on ? Colors.white : purple),
    );
  }
}
