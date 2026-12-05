import 'package:flutter/material.dart';

import '../haptics/haptic_lang.dart';
import '../haptics/haptic_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/haptic_visuals.dart';

enum CreateMode { semantic, text }

class CreatePage extends StatefulWidget {
  const CreatePage({super.key});

  @override
  State<CreatePage> createState() => _CreatePageState();
}

class _CreatePageState extends State<CreatePage> {
  final app = AppState.instance;
  CreateMode mode = CreateMode.semantic;

  // Semantic composer
  HapticEvent event = HapticEvent.navigation;
  Urgency urgency = Urgency.high;
  HapticDirection direction = HapticDirection.left;
  DistanceBand distance = DistanceBand.near;
  bool confirm = true;
  final semanticCodeController = TextEditingController();
  String semanticDecoded = '';
  String semanticError = '';
  PatternDecodeResult? vibrationDecode;

  // Text mode (original feature)
  final textController = TextEditingController();
  final codeController = TextEditingController();
  String encoded = '';
  String decoded = '';
  String error = '';
  PatternDecodeResult? textVibrationDecode;

  // Playback controls for this screen
  bool autoRepeat = true;
  int repeats = 1;
  double strength = 0.8;

  @override
  void initState() {
    super.initState();
    strength = app.profile.strength;
  }

  @override
  void dispose() {
    semanticCodeController.dispose();
    textController.dispose();
    codeController.dispose();
    super.dispose();
  }

  SemanticMessage get message => SemanticMessage(
        event: event,
        urgency: urgency,
        direction: direction,
        distance: distance,
        confirm: confirm,
      ).normalized();

  RenderedHaptic renderSemantic() => app.render(
        HapticLang.semanticPattern(message),
        urgency: urgency,
        repeats: autoRepeat ? null : repeats,
        strength: strength,
      );

  // --- Semantic actions ------------------------------------------------------

  Future<void> playSemantic() async {
    final rendered = renderSemantic();
    final outcome =
        await app.playRendered(rendered, 'HapticLang: ${message.toCode()}');
    if (mounted) showPlayOutcome(context, outcome);
  }

  void decodeVibration() {
    setState(() {
      vibrationDecode =
          HapticLang.decodeSemanticPattern(renderSemantic().timings);
    });
  }

  /// The typed code, cleaned up. An empty box uses the code built above.
  String _codeInput() {
    var text = semanticCodeController.text.trim().replaceAll(' ', '');
    if (text.isEmpty) {
      text = message.toCode();
      semanticCodeController.text = text;
    }
    return text.toUpperCase();
  }

  void decodeSemanticCode() {
    try {
      final value = HapticLang.decodeSemantic(_codeInput());
      setState(() {
        semanticDecoded = value.describe();
        semanticError = '';
      });
    } on FormatException catch (e) {
      setState(() {
        semanticDecoded = '';
        semanticError = e.message;
      });
    }
  }

  void loadIntoComposer() {
    try {
      final value = HapticLang.decodeSemantic(_codeInput());
      setState(() {
        event = value.event;
        urgency = value.urgency;
        direction = value.direction ?? direction;
        distance = value.distance ?? distance;
        confirm = value.confirm;
        semanticError = '';
        vibrationDecode = null;
      });
    } on FormatException catch (e) {
      setState(() => semanticError = e.message);
    }
  }

  // --- Text actions (original) ----------------------------------------------

  void encodeText() {
    if (textController.text.trim().isEmpty) {
      setState(() => error = 'Enter a message first.');
      return;
    }

    try {
      final value = HapticLang.encode(textController.text.trim());

      setState(() {
        encoded = value;
        codeController.text = value;
        decoded = '';
        error = '';
        textVibrationDecode = null;
      });
    } catch (e) {
      setState(() => error = e.toString());
    }
  }

  void decodeText() {
    try {
      final value = HapticLang.decode(codeController.text);

      setState(() {
        decoded = value;
        error = '';
      });
    } on FormatException catch (e) {
      setState(() {
        decoded = '';
        error = e.message;
      });
    }
  }

  RenderedHaptic? renderText() {
    if (encoded.isEmpty) return null;
    try {
      return app.render(
        HapticLang.textPattern(encoded),
        repeats: autoRepeat ? 1 : repeats,
        strength: strength,
        maxDurationMs: 120000,
      );
    } on FormatException catch (e) {
      error = e.message;
      return null;
    }
  }

  Future<void> playEncoded() async {
    if (encoded.isEmpty) encodeText();
    final rendered = renderText();
    if (rendered == null) {
      setState(() {});
      return;
    }
    final outcome =
        await app.playRendered(rendered, 'Haptic message: $encoded');
    if (mounted) showPlayOutcome(context, outcome);
  }

  void decodeTextVibration() {
    final rendered = renderText();
    if (rendered == null) return;
    setState(() {
      textVibrationDecode = HapticLang.decodeTextPattern(rendered.timings);
    });
  }

  // --- UI --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Heading(
            'Create',
            'Convert information into HapticLang vibration sequences.',
          ),
          ChoiceWrap<CreateMode>(
            values: CreateMode.values,
            selected: mode,
            label: (m) =>
                m == CreateMode.semantic ? 'Semantic message' : 'Text message',
            icon: (m) => m == CreateMode.semantic
                ? Icons.account_tree
                : Icons.text_fields,
            onSelected: (m) => setState(() => mode = m),
          ),
          const SizedBox(height: 8),
          if (mode == CreateMode.semantic) ..._semantic() else ..._text(),
          const SectionTitle('Playback for this screen'),
          _playbackControls(),
        ],
      ),
    );
  }

  List<Widget> _semantic() {
    final rendered = renderSemantic();
    final m = message;
    return [
      LabeledField(
        'Event',
        ChoiceWrap<HapticEvent>(
          values: HapticEvent.values,
          selected: event,
          label: (e) => e.label,
          onSelected: (e) => setState(() {
            event = e;
            vibrationDecode = null;
          }),
        ),
      ),
      if (m.isNavigation) ...[
        LabeledField(
          'Direction',
          ChoiceWrap<HapticDirection>(
            values: HapticDirection.values,
            selected: direction,
            label: (d) => d.label,
            onSelected: (d) => setState(() {
              direction = d;
              vibrationDecode = null;
            }),
          ),
        ),
        if (direction != HapticDirection.arrived)
          LabeledField(
            'Distance',
            ChoiceWrap<DistanceBand>(
              values: DistanceBand.values,
              selected: distance,
              label: (d) => '${d.label} (${d.range})',
              onSelected: (d) => setState(() {
                distance = d;
                vibrationDecode = null;
              }),
            ),
          ),
      ],
      LabeledField(
        'Urgency',
        ChoiceWrap<Urgency>(
          values: Urgency.values,
          selected: urgency,
          label: (u) => u.label,
          onSelected: (u) => setState(() {
            urgency = u;
            vibrationDecode = null;
          }),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Confirmation signal'),
        subtitle: const Text('Ends the message with a quick double tap'),
        value: confirm,
        onChanged: (v) => setState(() {
          confirm = v;
          vibrationDecode = null;
        }),
      ),
      AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('HAPTICLANG CODE',
                style: TextStyle(
                    color: mutedText, fontSize: 11, letterSpacing: 1)),
            const SizedBox(height: 4),
            SelectableText(
              m.toCode(),
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                  color: purpleLight),
            ),
            const SizedBox(height: 4),
            Text(m.describe(), style: const TextStyle(color: mutedText)),
            const Divider(height: 22),
            const Text('TACTILE SEQUENCE (played in this order)',
                style: TextStyle(
                    color: mutedText, fontSize: 11, letterSpacing: 1)),
            const SizedBox(height: 6),
            for (final field in HapticLang.fields(m))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 78,
                      child: Text(field.name,
                          style: const TextStyle(color: mutedText)),
                    ),
                    SymbolText(field.symbols),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${field.value} – ${field.feel}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            PatternTimeline(rendered),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: playSemantic,
                    icon: const Icon(Icons.vibration),
                    label: const Text('Play'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: app.stop,
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: decodeVibration,
                icon: const Icon(Icons.manage_search),
                label: const Text('Decode this vibration (machine check)'),
              ),
            ),
            if (vibrationDecode != null) _decodeResult(vibrationDecode!, m),
            Theme(
              data:
                  Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Why does it feel like this?',
                    style: TextStyle(fontSize: 14)),
                children: [
                  for (final note in rendered.notes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('• ', style: TextStyle(color: purple)),
                          Expanded(
                            child: Text(note,
                                style: const TextStyle(
                                    color: mutedText, fontSize: 13)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SectionTitle('Decode a HapticLang code',
          subtitle: 'Paste a code, e.g. HL1|NAV|DIR:R|URG:M|DST:F|CNF:0. '
              'Leave it empty to decode the code built above.'),
      TextField(
        controller: semanticCodeController,
        decoration: const InputDecoration(hintText: 'HL1|...'),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: decodeSemanticCode,
              icon: const Icon(Icons.translate),
              label: const Text('Decode'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: loadIntoComposer,
              icon: const Icon(Icons.upload),
              label: const Text('Load'),
            ),
          ),
        ],
      ),
      if (semanticDecoded.isNotEmpty)
        AppCard(child: Text('Meaning: $semanticDecoded')),
      if (semanticError.isNotEmpty)
        InfoBanner(
            text: semanticError, icon: Icons.error_outline, color: errorColor),
    ];
  }

  Widget _decodeResult(PatternDecodeResult result, SemanticMessage expected) {
    final ok = result.ok && result.message == expected;
    return InfoBanner(
      icon: ok ? Icons.verified : Icons.error_outline,
      color: ok ? successColor : errorColor,
      text: ok
          ? 'Decoded from the vibration timings alone: '
              '${result.message!.describe()}\n'
              'Symbols: ${HapticLang.pretty(result.symbols)} • '
              '${result.frames} repetition(s), all identical: ${result.consistent ? 'yes' : 'no'}'
          : 'Decoding failed: ${result.error ?? 'meaning did not match'}',
    );
  }

  List<Widget> _text() {
    final rendered = renderText();
    return [
      const Text('Enter your message'),
      const SizedBox(height: 8),
      TextField(
        controller: textController,
        maxLines: 3,
        maxLength: 30,
        decoration: const InputDecoration(
          hintText: 'Example: HELLO',
        ),
      ),
      FilledButton.icon(
        onPressed: encodeText,
        icon: const Icon(Icons.code),
        label: const Text('Encode Message'),
      ),
      if (encoded.isNotEmpty) ...[
        const SizedBox(height: 15),
        const Text('HapticLang Code'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(encoded,
                  style: const TextStyle(fontFamily: 'monospace')),
              const SizedBox(height: 8),
              const Text(
                'Each letter = 5 pulses (long = 1, short = 0). '
                'Digits start with long-short. Pauses separate letters and words.',
                style: TextStyle(color: mutedText, fontSize: 12),
              ),
              if (rendered != null) ...[
                const SizedBox(height: 10),
                PatternTimeline(rendered),
              ],
            ],
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: playEncoded,
                icon: const Icon(Icons.vibration),
                label: const Text('Play'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: app.stop,
                icon: const Icon(Icons.stop),
                label: const Text('Stop'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: decodeTextVibration,
          icon: const Icon(Icons.manage_search),
          label: const Text('Decode this vibration (machine check)'),
        ),
        if (textVibrationDecode != null)
          InfoBanner(
            icon:
                textVibrationDecode!.ok ? Icons.verified : Icons.error_outline,
            color: textVibrationDecode!.ok ? successColor : errorColor,
            text: textVibrationDecode!.ok
                ? 'Text recovered from the vibration timings: '
                    '"${textVibrationDecode!.text}"'
                : 'Decoding failed: ${textVibrationDecode!.error}',
          ),
      ],
      const Divider(height: 35),
      const Text(
        'Haptic to Text Decoder',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: codeController,
        maxLines: 3,
        decoration: const InputDecoration(
          hintText: 'Enter HapticLang code, e.g. 01000 01001',
        ),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: decodeText,
        icon: const Icon(Icons.translate),
        label: const Text('Decode Code'),
      ),
      if (decoded.isNotEmpty) AppCard(child: Text('Decoded message: $decoded')),
      if (error.isNotEmpty)
        InfoBanner(text: error, icon: Icons.error_outline, color: errorColor),
      const SizedBox(height: 12),
      const Text(
        'The phone cannot physically sense vibrations. "Decode this '
        'vibration" reads the exact timing sequence sent to the motor, proving '
        'the signal carries the meaning. Learning to decode by touch is '
        'practised in Learn and measured in Lab → Recognise.',
        style: TextStyle(color: Colors.white54, fontSize: 12),
      ),
    ];
  }

  Widget _playbackControls() {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Strength: ${(strength * 100).round()}%'
              '${app.capabilities.hasAmplitudeControl ? '' : ' (emulated by pulse length on this phone)'}'),
          Slider(
            value: strength,
            min: 0.2,
            max: 1.0,
            divisions: 8,
            label: '${(strength * 100).round()}%',
            onChanged: (v) => setState(() {
              strength = v;
              vibrationDecode = null;
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Automatic repetition'),
            subtitle: const Text('Based on urgency, environment and profile'),
            value: autoRepeat,
            onChanged: (v) => setState(() {
              autoRepeat = v;
              vibrationDecode = null;
            }),
          ),
          if (!autoRepeat)
            Row(
              children: [
                const Expanded(child: Text('Repetitions')),
                IconButton(
                  onPressed: repeats > 1
                      ? () => setState(() {
                            repeats--;
                            vibrationDecode = null;
                          })
                      : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                Text('$repeats',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                IconButton(
                  onPressed: repeats < 5
                      ? () => setState(() {
                            repeats++;
                            vibrationDecode = null;
                          })
                      : null,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
