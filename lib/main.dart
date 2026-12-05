import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics/haptic_lang.dart';
import 'haptics/haptic_models.dart';
import 'haptics/haptic_profile.dart';
import 'pages/create_page.dart';
import 'pages/home_page.dart';
import 'pages/insights_page.dart';
import 'pages/lab_page.dart';
import 'pages/learn_page.dart';
import 'pages/onboarding_page.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'widgets/haptic_visuals.dart';

export 'theme.dart';
export 'widgets/common.dart' show Heading;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  var firebaseReady = false;
  String? firebaseError;
  try {
    await Firebase.initializeApp();
    firebaseReady = true;
  } catch (e) {
    // The app still works offline; only phone-to-phone needs Firebase.
    firebaseError = e.toString();
    debugPrint('Firebase unavailable: $e');
  }

  await AppState.instance.init(
    firebaseReady: firebaseReady,
    firebaseError: firebaseError,
  );
  runApp(const HapticBridgeApp());
}

/// Channel shared with MainActivity.kt / HapticNotificationListener.kt.
const notificationChannel =
    MethodChannel('com.example.haptic_bridge/notifications');

class HapticBridgeApp extends StatelessWidget {
  const HapticBridgeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'HapticBridge',
      theme: buildHapticTheme(),
      home: ListenableBuilder(
        listenable: AppState.instance,
        builder: (context, _) => AppState.instance.onboarded
            ? const MainScreen()
            : const OnboardingPage(),
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int index = 0;
  final labTab = ValueNotifier<int>(0);
  DateTime _lastNotification = DateTime.fromMillisecondsSinceEpoch(0);

  AppState get app => AppState.instance;

  @override
  void initState() {
    super.initState();
    notificationChannel.setMethodCallHandler(_onNativeCall);
    labTab.addListener(_syncConnectOnScreen);
    // Opened by tapping a room message notification: show the chat.
    notificationChannel
        .invokeMethod<bool>('takeOpenConnect')
        .then((open) {
      if (open == true && mounted) go(3, lab: LabPage.connectTab);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    notificationChannel.setMethodCallHandler(null);
    labTab.removeListener(_syncConnectOnScreen);
    labTab.dispose();
    super.dispose();
  }

  /// Converts an Android notification into a HapticLang message.
  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method == 'openConnect') {
      go(3, lab: LabPage.connectTab);
      return;
    }
    if (call.method != 'notificationReceived') return;
    final data = Map<Object?, Object?>.from(call.arguments as Map);
    final title = data['title']?.toString() ?? 'New notification';
    final app = data['package']?.toString() ?? 'Unknown app';
    final category = data['category']?.toString() ?? '';

    // Avoid a vibration storm when many notifications arrive together.
    final now = DateTime.now();
    if (now.difference(_lastNotification) <
        const Duration(milliseconds: 1500)) {
      return;
    }
    _lastNotification = now;

    final message = notificationToMessage(category);
    // Only the app and category are logged (and synced); never the title.
    await this.app.playMessage(
          message,
          'Notification: $app (${category.isEmpty ? 'general' : category}) '
          '→ ${message.describe()}',
        );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text('Notification: $title\nFelt as: ${message.describe()}')),
      );
    }
  }

  void go(int page, {int? lab}) {
    if (lab != null) labTab.value = lab;
    setState(() => index = page);
    _syncConnectOnScreen();
  }

  void _syncConnectOnScreen() {
    AppState.instance.connectOnScreen.value =
        index == 3 && labTab.value == LabPage.connectTab;
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(go: go),
      const CreatePage(),
      const LearnPage(),
      LabPage(tab: labTab),
      const InsightsPage(),
    ];

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: const Row(
          children: [
            LivePulseIcon(),
            SizedBox(width: 9),
            Flexible(
              child: Text(
                'HapticBridge',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        actions: [
          ListenableBuilder(
            listenable: app,
            builder: (context, _) => PopupMenuButton<String>(
              icon: const Icon(Icons.tune),
              tooltip: 'Haptic profile (${app.profile.preset})',
              onSelected: (v) async {
                if (v == 'more') {
                  go(3, lab: LabPage.profileTab);
                } else {
                  await app.applyPreset(v);
                }
              },
              itemBuilder: (_) => [
                for (final name in HapticProfile.presetNames)
                  CheckedPopupMenuItem(
                    value: name,
                    checked: app.profile.preset == name,
                    child: Text(name),
                  ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'more',
                  child: Text('Personalise…'),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Stop vibration',
            icon: const Icon(Icons.stop_circle_outlined),
            onPressed: app.stop,
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: index,
          children: pages,
        ),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: surface,
        indicatorColor: purple.withValues(alpha: .25),
        selectedIndex: index,
        onDestinationSelected: (v) {
          setState(() => index = v);
          _syncConnectOnScreen();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.edit_note),
            label: 'Create',
          ),
          NavigationDestination(
            icon: Icon(Icons.school_outlined),
            label: 'Learn',
          ),
          NavigationDestination(
            icon: Icon(Icons.science_outlined),
            label: 'Lab',
          ),
          NavigationDestination(
            icon: Icon(Icons.insights),
            label: 'Insights',
          ),
        ],
      ),
    );
  }
}

/// Maps an Android notification category to a HapticLang message.
SemanticMessage notificationToMessage(String category) {
  switch (category) {
    case 'call':
    case 'alarm':
      return const SemanticMessage(
          event: HapticEvent.notification, urgency: Urgency.high);
    case 'msg':
    case 'email':
    case 'social':
      return const SemanticMessage(
          event: HapticEvent.message, urgency: Urgency.medium);
    case 'err':
      return const SemanticMessage(
          event: HapticEvent.warning, urgency: Urgency.high);
    case 'reminder':
    case 'event':
      return const SemanticMessage(
          event: HapticEvent.notification, urgency: Urgency.medium);
    default:
      return const SemanticMessage(
          event: HapticEvent.notification, urgency: Urgency.low);
  }
}
