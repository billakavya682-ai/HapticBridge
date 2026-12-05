import 'package:flutter/material.dart';

import '../theme.dart';
import 'lab/adaptive_section.dart';
import 'lab/connect_section.dart';
import 'lab/device_section.dart';
import 'lab/gps_section.dart';
import 'lab/profile_section.dart';
import 'lab/recognition_section.dart';

/// Haptic Lab: adaptive generation, personalisation, recognition experiments,
/// phone-to-phone communication, GPS navigation and device capabilities.
class LabPage extends StatefulWidget {
  const LabPage({super.key, required this.tab});

  /// Lets other screens open a specific Lab section.
  final ValueNotifier<int> tab;

  static const adaptiveTab = 0;
  static const profileTab = 1;
  static const recognitionTab = 2;
  static const connectTab = 3;
  static const gpsTab = 4;
  static const deviceTab = 5;

  @override
  State<LabPage> createState() => _LabPageState();
}

class _LabPageState extends State<LabPage> with SingleTickerProviderStateMixin {
  late final TabController controller;

  @override
  void initState() {
    super.initState();
    controller = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.tab.value.clamp(0, 5),
    );
    widget.tab.addListener(_external);
    controller.addListener(() {
      if (!controller.indexIsChanging) widget.tab.value = controller.index;
    });
  }

  void _external() {
    final value = widget.tab.value.clamp(0, 5);
    if (controller.index != value) controller.animateTo(value);
  }

  @override
  void dispose() {
    widget.tab.removeListener(_external);
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: background,
          child: TabBar(
            controller: controller,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            indicatorColor: purple,
            labelColor: Colors.white,
            unselectedLabelColor: mutedText,
            tabs: const [
              Tab(icon: Icon(Icons.tune, size: 20), text: 'Adaptive'),
              Tab(icon: Icon(Icons.person, size: 20), text: 'Profile'),
              Tab(icon: Icon(Icons.psychology, size: 20), text: 'Recognise'),
              Tab(icon: Icon(Icons.phone_android, size: 20), text: 'Connect'),
              Tab(icon: Icon(Icons.navigation, size: 20), text: 'GPS'),
              Tab(icon: Icon(Icons.memory, size: 20), text: 'Device'),
            ],
          ),
        ),
        // IndexedStack (not TabBarView) keeps every section alive from app
        // start, so Lab → Connect can rejoin its room and answer the Home SOS
        // button without being opened first.
        Expanded(
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => IndexedStack(
              index: controller.index,
              children: const [
                AdaptiveSection(),
                ProfileSection(),
                RecognitionSection(),
                ConnectSection(),
                GpsSection(),
                DeviceSection(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
