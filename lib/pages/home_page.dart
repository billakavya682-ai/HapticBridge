import 'package:flutter/material.dart';

import '../haptics/pattern_library.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'lab_page.dart';
import 'onboarding_page.dart';

class HomePage extends StatelessWidget {
  final void Function(int page, {int? lab}) go;

  const HomePage({super.key, required this.go});

  Widget feature(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return Card(
      color: surface,
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: purple.withValues(alpha: .2),
          child: Icon(icon, color: purple),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        onTap: onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final caps = app.capabilities;
        return ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: const LinearGradient(
                  colors: [Color(0xFF56329B), Color(0xFF251744)],
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.waves, size: 38),
                  SizedBox(height: 15),
                  Text(
                    'Feel the message.\nUnderstand the signal.',
                    style: TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  SizedBox(height: 9),
                  Text(
                    'HapticLang is a universal haptic communication layer. '
                    'It turns structured information such as direction, '
                    'urgency, distance and confirmation into standard, '
                    'personalised vibration sequences.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _sosCard(context, app),
            const SizedBox(height: 14),

            // Device status
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        !caps.checked
                            ? Icons.hourglass_top
                            : caps.hasVibrator
                                ? Icons.check_circle
                                : Icons.do_not_disturb_on,
                        color: !caps.checked
                            ? mutedText
                            : caps.hasVibrator
                                ? successColor
                                : warningColor,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          caps.summary,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton(
                        onPressed: () => go(3, lab: LabPage.deviceTab),
                        child: const Text('Details'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Profile: ${app.profile.summary}\n'
                    'Environment: ${app.environment.label}',
                    style: const TextStyle(color: mutedText, fontSize: 13),
                  ),
                  if (caps.checked && !caps.hasVibrator)
                    const InfoBanner(
                      icon: Icons.visibility,
                      color: warningColor,
                      text: 'Patterns will be shown visually: the vibration '
                          'icon in the top bar flashes in rhythm.',
                    ),
                ],
              ),
            ),

            SectionTitle(
              'Quick pattern test',
              subtitle: 'Tap a pattern to feel it with your profile.',
              trailing: IconButton(
                tooltip: 'Stop',
                icon: const Icon(Icons.stop_circle_outlined),
                onPressed: app.stop,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final p in HapticPatterns.all)
                  ActionChip(
                    avatar: const Icon(Icons.vibration, size: 16),
                    label: Text(p.name),
                    onPressed: () async {
                      final outcome =
                          await app.play(p, 'Quick test: ${p.name}');
                      if (context.mounted) showPlayOutcome(context, outcome);
                    },
                  ),
              ],
            ),

            const SectionTitle('Explore HapticBridge'),
            feature(
                Icons.text_fields,
                'Create a haptic message',
                'Encode meaning or text into HapticLang and play it.',
                () => go(1)),
            feature(Icons.school, 'Learn HapticLang',
                'Lessons, letter codes and a knowledge quiz.', () => go(2)),
            feature(
                Icons.tune,
                'Adaptive signals',
                'Same message, different environments and urgency.',
                () => go(3, lab: LabPage.adaptiveTab)),
            feature(
                Icons.hearing_disabled,
                'Recognition test',
                'Feel a pattern, name it, measure your accuracy.',
                () => go(3, lab: LabPage.recognitionTab)),
            feature(
                Icons.phone_android,
                'Phone-to-Phone',
                'Send HapticLang messages through Firebase.',
                () => go(3, lab: LabPage.connectTab)),
            feature(
                Icons.navigation,
                'GPS Navigation',
                'Direction and distance felt as vibration.',
                () => go(3, lab: LabPage.gpsTab)),
            feature(Icons.insights, 'Usage Insights',
                'Accuracy, progress and activity.', () => go(4)),

            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const OnboardingPage(replay: true))),
              icon: const Icon(Icons.slideshow),
              label: const Text('Show the introduction again'),
            ),
            const SizedBox(height: 6),
            const Text(
              'Do not rely on this prototype for safety-critical '
              'navigation or emergency alerts.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        );
      },
    );
  }

  /// Emergency card: the room is set up once in Lab → Connect, then SOS is a
  /// single long press from Home.
  Widget _sosCard(BuildContext context, AppState app) {
    final ready = app.roomConnected;
    final room = app.roomId ?? '';
    return AppCard(
      borderColor: errorColor.withValues(alpha: 0.6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(ready ? Icons.wifi_tethering : Icons.portable_wifi_off,
                  color: ready ? successColor : mutedText),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  ready
                      ? 'Emergency room $room · ${app.roomPeers} other '
                          'phone${app.roomPeers == 1 ? '' : 's'} listening'
                      : room.isEmpty
                          ? 'No emergency room yet'
                          : 'Emergency room $room · not connected',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => go(3, lab: LabPage.connectTab),
                child: Text(ready ? 'Open' : 'Set up'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: errorColor,
                foregroundColor: Colors.white,
              ),
              onPressed: () => showMessage(
                  context, 'Hold the button to send SOS to room $room.'),
              onLongPress: () {
                app.requestSos();
                showMessage(context, 'Sending SOS to room $room…');
              },
              icon: const Icon(Icons.sos, size: 28),
              label: const Text('Hold for SOS',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Everyone in your room feels an emergency vibration and sees '
            'your message. Set the room up once; the app rejoins it when '
            'opened.',
            style: TextStyle(color: mutedText, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
