import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../haptics/haptic_lang.dart';
import '../../haptics/haptic_models.dart';
import '../../haptics/pattern_library.dart';
import '../../navigation_page.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Native compass stream implemented in MainActivity.kt.
const compassChannel = EventChannel('com.example.haptic_bridge/compass');

/// GPS destination guidance with direction-based haptics.
///
/// Left/right/forward is computed from the bearing to the destination
/// relative to the user's heading. While walking, the heading comes from GPS
/// movement; while standing still it comes from the phone's compass (point
/// the top of the phone where you are facing).
class GpsSection extends StatefulWidget {
  const GpsSection({super.key});

  @override
  State<GpsSection> createState() => _GpsSectionState();
}

class _GpsSectionState extends State<GpsSection>
    with AutomaticKeepAliveClientMixin {
  final app = AppState.instance;
  final latitude = TextEditingController();
  final longitude = TextEditingController();

  String gpsStatus = 'GPS not started';
  Position? current;
  Position? previous;
  double? distance;
  double? bearing;
  double? heading;
  HapticDirection? relative;
  bool active = false;
  bool hapticCues = true;
  bool busy = false;

  /// Incremented by Stop. Any GPS request started before the latest Stop is
  /// ignored when it finishes, so Stop always wins.
  int session = 0;

  HapticDirection? lastCueDirection;
  DistanceBand? lastCueBand;
  DateTime lastCue = DateTime.fromMillisecondsSinceEpoch(0);

  StreamSubscription<Position>? positionListener;

  // Compass
  StreamSubscription<dynamic>? compassListener;
  double? compassHeading;
  int? compassAccuracy;
  String? compassError;

  /// Heading from GPS movement (null when standing still).
  double? gpsCourse;
  DateTime gpsCourseAt = DateTime.fromMillisecondsSinceEpoch(0);
  String headingSource = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    positionListener?.cancel();
    compassListener?.cancel();
    latitude.dispose();
    longitude.dispose();
    super.dispose();
  }

  void toast(String value) => showMessage(context, value);

  Future<bool> ensureLocationPermission() async {
    final enabled = await Geolocator.isLocationServiceEnabled();

    if (!enabled) {
      setState(() => gpsStatus = 'Please turn on phone location.');
      return false;
    }

    LocationPermission permission = await Geolocator.checkPermission();

    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    if (permission == LocationPermission.deniedForever) {
      setState(() => gpsStatus =
          'Location permission permanently denied. Enable it in app settings.');
      return false;
    }

    if (permission == LocationPermission.denied) {
      setState(() => gpsStatus = 'Location permission not granted.');
      return false;
    }

    return true;
  }

  /// Gets the current location only (no destination needed).
  Future<void> locate() async {
    if (busy) return;
    final mySession = session;
    setState(() => busy = true);
    try {
      if (!await ensureLocationPermission()) return;
      if (mySession != session) return;
      setState(() => gpsStatus = 'Getting GPS position...');
      final position = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 30));
      if (!mounted || mySession != session) return;
      setState(() {
        current = position;
        gpsStatus =
            'Location found • ${position.accuracy.toStringAsFixed(0)} m accuracy';
      });
    } on TimeoutException {
      if (mounted && mySession == session) {
        setState(() => gpsStatus = 'No GPS fix after 30 s. Try outdoors.');
      }
    } catch (e) {
      if (mounted && mySession == session) {
        setState(() => gpsStatus = 'GPS failed: $e');
      }
    } finally {
      if (mounted && mySession == session) setState(() => busy = false);
    }
  }

  void useCurrentAsDestination() {
    final c = current;
    if (c == null) {
      toast('Get your current location first.');
      return;
    }
    latitude.text = c.latitude.toStringAsFixed(6);
    longitude.text = c.longitude.toStringAsFixed(6);
    toast('Saved this spot as the destination. Walk away, then start guidance '
        'to be guided back.');
  }

  ({double lat, double lon})? destination() {
    final lat = double.tryParse(latitude.text.trim());
    final lon = double.tryParse(longitude.text.trim());

    if (lat == null ||
        lon == null ||
        lat < -90 ||
        lat > 90 ||
        lon < -180 ||
        lon > 180) {
      return null;
    }
    return (lat: lat, lon: lon);
  }

  Future<void> startGps() async {
    final target = destination();
    if (target == null) {
      toast('Enter valid destination latitude and longitude.');
      return;
    }
    if (!await ensureLocationPermission()) return;

    await positionListener?.cancel();
    positionListener = null;
    final mySession = ++session;
    previous = null;
    lastCueDirection = null;
    lastCueBand = null;

    setState(() {
      active = true;
      gpsStatus = 'Getting GPS position...';
      relative = null;
    });
    startCompass();

    try {
      final first = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(const Duration(seconds: 30));

      // Stop was pressed while waiting for the first fix.
      if (!mounted || mySession != session) return;

      updateGps(first, target.lat, target.lon);
      if (!active || mySession != session) return; // arrived immediately

      positionListener = Geolocator.getPositionStream(
        locationSettings: navigationLocationSettings('GPS guidance is on'),
      ).listen(
        (position) => updateGps(position, target.lat, target.lon),
        onError: (e) {
          if (mounted) setState(() => gpsStatus = 'GPS error: $e');
        },
      );
    } on TimeoutException {
      if (mounted && mySession == session) {
        setState(() {
          active = false;
          gpsStatus = 'No GPS fix after 30 s. Try outdoors.';
        });
      }
    } catch (e) {
      if (mounted && mySession == session) {
        setState(() {
          active = false;
          gpsStatus = 'GPS failed: $e';
        });
      }
    }
  }

  void startCompass() {
    if (compassListener != null) return;
    compassError = null;
    compassListener = compassChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is! Map) return;
        final value = (event['heading'] as num?)?.toDouble();
        if (value == null || !mounted) return;
        compassHeading = value;
        compassAccuracy = (event['accuracy'] as num?)?.toInt();
        onHeadingChanged();
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() => compassError = e is PlatformException
            ? (e.message ?? 'Compass unavailable')
            : 'Compass unavailable');
      },
    );
  }

  Future<void> stopCompass() async {
    final sub = compassListener;
    compassListener = null;
    await sub?.cancel();
  }

  /// Heading actually used: GPS movement first (more reliable while walking),
  /// otherwise the compass.
  double? get effectiveHeading => gpsCourse ?? compassHeading;

  /// Re-evaluates left/right/forward when the compass turns, so the user can
  /// rotate on the spot and feel when they face the destination.
  void onHeadingChanged() {
    if (!active || bearing == null || distance == null) {
      setState(() {});
      return;
    }
    // GPS course is in charge only while fixes keep coming (walking). When
    // the user stops, no new fix arrives, so hand over to the compass.
    if (gpsCourse != null &&
        DateTime.now().difference(gpsCourseAt) > const Duration(seconds: 4)) {
      gpsCourse = null;
    }
    if (gpsCourse != null) {
      setState(() {});
      return; // walking: GPS course is in charge
    }
    final dir = relativeDirection(bearing!, compassHeading!);
    setState(() {
      heading = compassHeading;
      headingSource = 'compass';
      relative = dir;
    });
    // cue() skips repeats itself; a turn missed by its rate limit is
    // played on the next compass reading.
    cue(dir, DistanceBand.fromMeters(distance!));
  }

  /// Direction of travel: GPS course while moving, otherwise derived from the
  /// last two fixes. Null when the user has not moved enough.
  double? courseOf(Position now) {
    if (now.speed >= 0.7 && now.heading >= 0) return now.heading;
    final prev = previous;
    if (prev != null) {
      final moved = Geolocator.distanceBetween(
          prev.latitude, prev.longitude, now.latitude, now.longitude);
      if (moved >= 6) {
        return Geolocator.bearingBetween(
            prev.latitude, prev.longitude, now.latitude, now.longitude);
      }
    }
    return null;
  }

  static HapticDirection relativeDirection(double bearing, double heading) {
    var diff = (bearing - heading) % 360;
    if (diff > 180) diff -= 360;
    if (diff < -180) diff += 360;
    if (diff.abs() <= 30) return HapticDirection.forward;
    if (diff.abs() >= 150) return HapticDirection.uTurn;
    return diff > 0 ? HapticDirection.right : HapticDirection.left;
  }

  void updateGps(Position now, double lat, double lon) {
    if (!active) return; // a late GPS fix after Stop
    final meters = Geolocator.distanceBetween(
      now.latitude,
      now.longitude,
      lat,
      lon,
    );

    final toTarget = Geolocator.bearingBetween(
      now.latitude,
      now.longitude,
      lat,
      lon,
    );

    gpsCourse = courseOf(now);
    if (gpsCourse != null) gpsCourseAt = DateTime.now();
    final course = effectiveHeading;
    final prev = previous;
    if (prev == null ||
        Geolocator.distanceBetween(
                prev.latitude, prev.longitude, now.latitude, now.longitude) >=
            6) {
      previous = now;
    }

    if (!mounted) return;

    final arrived = meters < 20;
    final dir = arrived
        ? HapticDirection.arrived
        : course == null
            ? null
            : relativeDirection(toTarget, course);

    setState(() {
      current = now;
      distance = meters;
      bearing = toTarget;
      heading = course;
      headingSource = gpsCourse != null
          ? 'GPS movement'
          : course != null
              ? 'compass'
              : '';
      relative = dir;
      gpsStatus = arrived
          ? 'You have reached your destination.'
          : 'GPS active • ${now.accuracy.toStringAsFixed(0)} m accuracy';
    });

    if (arrived) {
      positionListener?.cancel();
      positionListener = null;
      stopCompass();
      setState(() => active = false);
      cue(HapticDirection.arrived, null, force: true);
      return;
    }
    if (dir != null) cue(dir, DistanceBand.fromMeters(meters));
  }

  /// Plays a navigation message when the instruction changes, or every 12 s.
  void cue(HapticDirection dir, DistanceBand? band, {bool force = false}) {
    if (!hapticCues) return;
    final now = DateTime.now();
    final changed = dir != lastCueDirection || band != lastCueBand;
    if (!force &&
        !changed &&
        now.difference(lastCue) < const Duration(seconds: 12)) {
      return;
    }
    if (!force && now.difference(lastCue) < const Duration(milliseconds: 2500)) {
      return;
    }
    lastCue = now;
    lastCueDirection = dir;
    lastCueBand = band;

    final urgency = dir == HapticDirection.arrived
        ? Urgency.medium
        : dir == HapticDirection.uTurn
            ? Urgency.high
            : switch (band) {
                DistanceBand.near => Urgency.high,
                DistanceBand.medium => Urgency.medium,
                _ => Urgency.low,
              };
    final message = SemanticMessage(
      event: HapticEvent.navigation,
      urgency: urgency,
      direction: dir,
      distance: band,
      confirm: dir == HapticDirection.arrived,
    );
    app.playMessage(message, 'GPS: ${message.describe()}');
  }

  Future<void> stopGps() async {
    session++;
    final sub = positionListener;
    positionListener = null;
    if (mounted) {
      setState(() {
        active = false;
        busy = false;
        relative = null;
        gpsStatus = 'GPS stopped';
      });
    }
    await sub?.cancel();
    await stopCompass();
    await app.stop(); // also stop any direction cue that is vibrating
  }

  Widget signal(String title, IconData icon, HapticPattern p) {
    return Card(
      color: surface,
      child: ListTile(
        leading: Icon(icon, color: purple),
        title: Text(title),
        subtitle: SymbolText(p.symbols, size: 12),
        trailing: IconButton(
          icon: const Icon(Icons.vibration),
          onPressed: () async {
            final outcome = await app.play(p, title);
            if (mounted) showPlayOutcome(context, outcome);
          },
        ),
      ),
    );
  }

  Widget metric(String label, String value) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(color: mutedText, fontSize: 12)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
      );

  static String compass(double degrees) {
    const names = [
      'North',
      'North-East',
      'East',
      'South-East',
      'South',
      'South-West',
      'West',
      'North-West',
    ];
    return names[((degrees + 22.5) % 360 / 45).floor() % 8];
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = current;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Heading('GPS Navigation',
            'Direction and distance to a destination, felt as HapticLang.'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                metric('Latitude',
                    c == null ? '--' : c.latitude.toStringAsFixed(6)),
                metric('Longitude',
                    c == null ? '--' : c.longitude.toStringAsFixed(6)),
              ]),
              const SizedBox(height: 10),
              Text(gpsStatus, style: const TextStyle(color: mutedText)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: busy ? null : locate,
                      icon: const Icon(Icons.my_location),
                      label: const Text('Locate me'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: c == null ? null : useCurrentAsDestination,
                      icon: const Icon(Icons.push_pin_outlined),
                      label: const Text('Save spot'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SectionTitle('Destination guidance'),
        TextField(
          controller: latitude,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: const InputDecoration(
            labelText: 'Destination latitude',
            hintText: 'Example: 12.9716',
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: longitude,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: const InputDecoration(
            labelText: 'Destination longitude',
            hintText: 'Example: 77.5946',
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Haptic direction cues'),
          subtitle: const Text('When the instruction changes, or every 12 s'),
          value: hapticCues,
          onChanged: (v) => setState(() => hapticCues = v),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: active ? null : startGps,
                icon: const Icon(Icons.navigation),
                label: const Text('Start Guidance'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: active || busy ? stopGps : null,
                icon: const Icon(Icons.stop),
                label: const Text('Stop GPS'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                relative == null
                    ? (active
                        ? (compassError != null
                            ? 'Walk a few metres so the phone can tell which '
                                'way you are moving.'
                            : 'Hold the phone flat, top pointing ahead.')
                        : 'Start guidance to get direction cues.')
                    : relative!.label,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              Row(children: [
                metric('Distance',
                    distance == null ? '--' : formatMeters(distance!)),
                metric(
                    'Band',
                    distance == null
                        ? '--'
                        : DistanceBand.fromMeters(distance!).label),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                metric('Destination is',
                    bearing == null ? '--' : compass(bearing!)),
                metric('You are facing',
                    heading == null ? 'Unknown' : compass(heading!)),
              ]),
              if (active) ...[
                const SizedBox(height: 8),
                Text(
                  heading == null
                      ? (compassError ?? 'Waiting for heading...')
                      : 'Heading from $headingSource'
                          '${headingSource == 'compass' && (compassAccuracy ?? 3) < 2 ? ' (low accuracy: move the phone in a figure 8)' : ''}',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: () {
              final target = destination();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => NavigationPage(
                    latitude: target?.lat,
                    longitude: target?.lon,
                  ),
                ),
              );
            },
            icon: const Icon(Icons.map),
            label: const Text('Open Road Route Navigation (map)'),
          ),
        ),
        const SectionTitle('Navigation sample signals'),
        signal('Turn left', Icons.arrow_back, HapticPatterns.turnLeft),
        signal('Turn right', Icons.arrow_forward, HapticPatterns.turnRight),
        signal('Go forward', Icons.arrow_upward, HapticPatterns.goForward),
        signal('U-turn', Icons.u_turn_left, HapticPatterns.uTurn),
        signal('Destination reached', Icons.flag, HapticPatterns.arrived),
        const SizedBox(height: 8),
        const Text(
          'Prototype: straight-line guidance to coordinates you enter. It '
          'depends on GPS accuracy (often 5–20 m) and compass accuracy, and '
          'does not follow roads. '
          'Use the map screen for road routes. Not for safety-critical travel.',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }
}
