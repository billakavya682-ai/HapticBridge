import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'haptics/haptic_lang.dart';
import 'haptics/haptic_models.dart';
import 'state/app_state.dart';
import 'theme.dart';

const Color navPurple = Color(0xFF8B5CF6);
const Color navBackground = Color(0xFF100B1C);
const Color navSurface = Color(0xFF1D1530);

/// Identifies the app to the public OpenStreetMap services (their usage
/// policies require a descriptive User-Agent).
const _userAgent = 'HapticBridge/1.0 (hackathon prototype; Flutter)';

enum TravelMode { walk, drive }

/// One manoeuvre of a calculated route.
/// Location updates that keep coming with the screen off: on Android a
/// small notification keeps GPS running while you walk with the phone in a
/// pocket, so turn vibrations still arrive.
LocationSettings navigationLocationSettings(String title) {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return AndroidSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 3,
      intervalDuration: const Duration(seconds: 1),
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: title,
        notificationText: 'You will feel each turn with the screen off.',
        enableWakeLock: true,
        setOngoing: true,
      ),
    );
  }
  return const LocationSettings(
    accuracy: LocationAccuracy.bestForNavigation,
    distanceFilter: 3,
  );
}

class RouteStep {
  const RouteStep({
    required this.location,
    required this.instruction,
    required this.type,
    required this.modifier,
    required this.distance,
  });

  final LatLng location;
  final String instruction;
  final String type;
  final String modifier;

  /// Length of the road section that follows this manoeuvre, in metres.
  final double distance;
}

/// A place found by the search box.
class PlaceResult {
  const PlaceResult(this.name, this.detail, this.point);

  final String name;
  final String detail;
  final LatLng point;
}

class NavigationPage extends StatefulWidget {
  /// Optional destination. Works both as `NavigationPage()` (choose the
  /// destination on the map) and `NavigationPage(latitude: .., longitude: ..)`.
  const NavigationPage({super.key, this.latitude, this.longitude});

  final double? latitude;
  final double? longitude;

  @override
  State<NavigationPage> createState() => _NavigationPageState();
}

class _NavigationPageState extends State<NavigationPage> {
  static const _distance = Distance();

  final mapController = MapController();
  final searchController = TextEditingController();
  final searchFocus = FocusNode();
  StreamSubscription<Position>? positionSubscription;

  Position? currentPosition;
  LatLng? destination;
  String? destinationName;
  TravelMode mode = TravelMode.walk;

  List<LatLng> routePoints = [];
  List<double> cumulative = [];
  List<RouteStep> steps = [];
  int stepIndex = 0;

  /// Index in [routePoints] of each step's manoeuvre.
  List<int> stepRouteIndex = [];
  double routeDistance = 0;
  double routeDuration = 0;
  double remainingMeters = 0;
  double metersToStep = 0;

  bool mapReady = false;
  bool locating = true;
  bool loading = false;
  bool searching = false;
  bool navigating = false;
  bool arrived = false;
  bool follow = true;
  bool darkMap = true;
  String? status;
  List<PlaceResult> results = [];

  /// Cues already played, e.g. "3:far" and "3:near" for step 3.
  final alerted = <String>{};
  DateTime? lastReroute;
  bool _handlingPosition = false;
  int _searchSeq = 0;

  double get farCueMeters => mode == TravelMode.walk ? 120 : 300;
  double get nearCueMeters => mode == TravelMode.walk ? 35 : 70;

  LatLng? get here => currentPosition == null
      ? null
      : LatLng(currentPosition!.latitude, currentPosition!.longitude);

  @override
  void initState() {
    super.initState();
    if (widget.latitude != null && widget.longitude != null) {
      destination = LatLng(widget.latitude!, widget.longitude!);
      destinationName = 'Chosen destination';
    }
    _startLocation();
  }

  @override
  void dispose() {
    positionSubscription?.cancel();
    searchController.dispose();
    searchFocus.dispose();
    if (navigating) unawaited(AppState.instance.stop());
    super.dispose();
  }

  // --- Location --------------------------------------------------------------

  Future<bool> _ensureLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      _setStatus('Turn on location services to see where you are.');
      return false;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _setStatus('Location permission is required for navigation.');
      return false;
    }
    return true;
  }

  Future<void> _startLocation() async {
    if (!await _ensureLocation()) {
      if (mounted) setState(() => locating = false);
      return;
    }
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && currentPosition == null) _onPosition(last);
    } catch (_) {
      // Not available on every device; the live stream follows anyway.
    }
    await _listenToGps();
  }

  /// While navigating, the stream keeps running with the screen off.
  Future<void> _listenToGps() async {
    await positionSubscription?.cancel();
    positionSubscription = Geolocator.getPositionStream(
      locationSettings: navigating
          ? navigationLocationSettings('Navigation is on')
          : const LocationSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              distanceFilter: 3,
            ),
    ).listen(_onPosition, onError: (Object error) {
      _setStatus('GPS error: $error');
    });
  }

  void _onPosition(Position position) {
    final first = currentPosition == null;
    if (!mounted) return;
    setState(() {
      currentPosition = position;
      locating = false;
    });
    if (follow) {
      _moveMap(LatLng(position.latitude, position.longitude),
          navigating ? 17.5 : (first ? 16 : null));
    }
    if (first && destination != null && routePoints.isEmpty) {
      unawaited(_planRoute());
    }
    if (navigating && !_handlingPosition) {
      _handlingPosition = true;
      _handleNavigation(position).whenComplete(() => _handlingPosition = false);
    }
  }

  // --- Map helpers -----------------------------------------------------------

  void _moveMap(LatLng point, [double? zoom]) {
    if (!mapReady) return;
    try {
      mapController.move(point, zoom ?? mapController.camera.zoom);
    } catch (_) {
      // Map not laid out yet.
    }
  }

  void _fitRoute() {
    if (!mapReady || routePoints.length < 2) return;
    try {
      mapController.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(routePoints),
        padding: const EdgeInsets.fromLTRB(48, 170, 80, 60),
        maxZoom: 17,
      ));
    } catch (_) {}
  }

  void _setStatus(String? value) {
    if (mounted) setState(() => status = value);
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  // --- Search ----------------------------------------------------------------

  /// Searches places by name with Nominatim. Runs only when the user submits
  /// (Nominatim's policy does not allow search-as-you-type).
  Future<void> _search(String query) async {
    final q = query.trim();
    if (q.length < 2) return;
    final seq = ++_searchSeq;
    setState(() {
      searching = true;
      status = null;
    });
    try {
      final params = <String, String>{
        'q': q,
        'format': 'jsonv2',
        'limit': '8',
      };
      final me = here;
      if (me != null) {
        // Prefer results near the user, but still allow far-away places.
        params['viewbox'] = '${me.longitude - 0.6},${me.latitude + 0.6},'
            '${me.longitude + 0.6},${me.latitude - 0.6}';
      }
      final response = await http.get(
        Uri.https('nominatim.openstreetmap.org', '/search', params),
        headers: {'User-Agent': _userAgent, 'Accept-Language': 'en'},
      ).timeout(const Duration(seconds: 15));
      if (seq != _searchSeq || !mounted) return;
      if (response.statusCode != 200) {
        throw Exception('search service returned ${response.statusCode}');
      }
      final list = jsonDecode(response.body) as List;
      final found = <PlaceResult>[];
      for (final item in list) {
        final m = item as Map<String, dynamic>;
        final display = m['display_name']?.toString() ?? '';
        final parts = display.split(', ');
        final name = (m['name']?.toString() ?? '').isNotEmpty
            ? m['name'].toString()
            : parts.first;
        final lat = double.tryParse(m['lat'].toString());
        final lon = double.tryParse(m['lon'].toString());
        if (lat == null || lon == null) continue;
        found.add(PlaceResult(
          name,
          parts.where((p) => p != name).take(3).join(', '),
          LatLng(lat, lon),
        ));
      }
      if (me != null) {
        found.sort(
            (a, b) => _distance(me, a.point).compareTo(_distance(me, b.point)));
      }
      setState(() {
        results = found;
        if (found.isEmpty) status = 'No places found for "$q".';
      });
    } catch (e) {
      if (seq == _searchSeq) _setStatus('Search failed: $e');
    } finally {
      if (seq == _searchSeq && mounted) setState(() => searching = false);
    }
  }

  /// Looks up a readable name for a dropped pin.
  Future<void> _reverseName(LatLng point) async {
    try {
      final response = await http.get(
        Uri.https('nominatim.openstreetmap.org', '/reverse', {
          'lat': '${point.latitude}',
          'lon': '${point.longitude}',
          'format': 'jsonv2',
          'zoom': '18',
        }),
        headers: {'User-Agent': _userAgent, 'Accept-Language': 'en'},
      ).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200 || !mounted) return;
      final m = jsonDecode(response.body) as Map<String, dynamic>;
      final display = m['display_name']?.toString();
      if (display == null || destination != point) return;
      final name = (m['name']?.toString() ?? '').isNotEmpty
          ? m['name'].toString()
          : display.split(', ').take(2).join(', ');
      setState(() => destinationName = name);
    } catch (_) {
      // Keep the coordinates as the name.
    }
  }

  // --- Destination and routing -----------------------------------------------

  void _selectDestination(LatLng point, {String? name}) {
    if (navigating) {
      _message('Stop navigation before choosing another destination.');
      return;
    }
    searchFocus.unfocus();
    setState(() {
      destination = point;
      destinationName = name ??
          '${point.latitude.toStringAsFixed(5)}, '
              '${point.longitude.toStringAsFixed(5)}';
      results = [];
      arrived = false;
      status = null;
    });
    if (name == null) unawaited(_reverseName(point));
    unawaited(_planRoute());
  }

  void _clearDestination() {
    if (navigating) return;
    setState(() {
      destination = null;
      destinationName = null;
      routePoints = [];
      cumulative = [];
      steps = [];
      arrived = false;
      status = null;
    });
    searchController.clear();
  }

  Future<void> _planRoute() async {
    final target = destination;
    if (target == null) return;
    setState(() {
      loading = true;
      status = null;
    });
    try {
      var from = here;
      if (from == null) {
        if (!await _ensureLocation()) return;
        final p = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high),
        ).timeout(const Duration(seconds: 25));
        currentPosition = p;
        from = LatLng(p.latitude, p.longitude);
      }
      await _fetchRoute(from, target);
      if (!navigating) {
        follow = false;
        _fitRoute();
      }
    } on TimeoutException {
      _setStatus('Still waiting for a GPS fix. Move to an open area and '
          'try again.');
    } catch (e) {
      _setStatus('Could not find a route: $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<Map<String, dynamic>> _requestRoute(
      String base, LatLng from, LatLng to) async {
    final uri = Uri.parse(
      '$base/route/v1/driving/'
      '${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
      '?overview=full&geometries=geojson&steps=true',
    );
    final response = await http.get(uri, headers: {
      'User-Agent': _userAgent
    }).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('routing service returned ${response.statusCode}');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    if (json['code'] != 'Ok' || (json['routes'] as List).isEmpty) {
      throw Exception('no ${mode == TravelMode.walk ? 'walking' : 'driving'} '
          'route between these points');
    }
    return (json['routes'] as List).first as Map<String, dynamic>;
  }

  Future<void> _fetchRoute(LatLng from, LatLng to) async {
    // Walking and driving profiles from the FOSSGIS OSRM servers; the OSRM
    // demo server is a fallback for driving.
    Map<String, dynamic> route;
    if (mode == TravelMode.walk) {
      route = await _requestRoute(
          'https://routing.openstreetmap.de/routed-foot', from, to);
    } else {
      try {
        route = await _requestRoute(
            'https://routing.openstreetmap.de/routed-car', from, to);
      } catch (_) {
        route =
            await _requestRoute('https://router.project-osrm.org', from, to);
      }
    }

    final geometry = route['geometry']['coordinates'] as List;
    final points = geometry
        .map<LatLng>((pair) => LatLng(
              (pair[1] as num).toDouble(),
              (pair[0] as num).toDouble(),
            ))
        .toList();
    final sums = <double>[0];
    for (var i = 1; i < points.length; i++) {
      sums.add(sums.last + _distance(points[i - 1], points[i]));
    }
    final legs = route['legs'] as List;
    final parsed = <RouteStep>[];
    for (final raw in (legs.first['steps'] as List)) {
      final step = raw as Map<String, dynamic>;
      final maneuver = Map<String, dynamic>.from(step['maneuver'] as Map);
      final type = maneuver['type']?.toString() ?? 'continue';
      if (type == 'depart') continue;
      final location = maneuver['location'] as List;
      parsed.add(RouteStep(
        location: LatLng(
            (location[1] as num).toDouble(), (location[0] as num).toDouble()),
        instruction: _instruction(maneuver, step['name']?.toString() ?? ''),
        type: type,
        modifier: maneuver['modifier']?.toString() ?? '',
        distance: (step['distance'] as num?)?.toDouble() ?? 0,
      ));
    }

    if (!mounted) return;
    setState(() {
      routePoints = points;
      cumulative = sums;
      steps = parsed;
      stepRouteIndex = [
        for (final st in parsed) _nearestIndexIn(points, st.location)
      ];
      stepIndex = 0;
      alerted.clear();
      routeDistance = (route['distance'] as num).toDouble();
      routeDuration = (route['duration'] as num).toDouble();
      remainingMeters = routeDistance;
      metersToStep = parsed.isEmpty || from == to
          ? routeDistance
          : _distance(from, parsed.first.location);
    });
  }

  String _instruction(Map<String, dynamic> maneuver, String roadName) {
    final type = maneuver['type']?.toString() ?? 'continue';
    final modifier = maneuver['modifier']?.toString() ?? '';
    final onto = roadName.isEmpty ? '' : ' onto $roadName';
    if (type == 'arrive') return 'Arrive at your destination';
    if (type == 'roundabout' || type == 'rotary') {
      final exit = maneuver['exit'];
      return exit == null
          ? 'Enter the roundabout'
          : 'At the roundabout, take exit $exit$onto';
    }
    if (modifier == 'uturn') return 'Make a U-turn$onto';
    final side = modifier.contains('left')
        ? 'left'
        : modifier.contains('right')
            ? 'right'
            : '';
    if (side.isEmpty) return 'Continue straight$onto';
    if (type == 'fork' || type == 'off ramp' || type == 'on ramp') {
      return 'Keep $side$onto';
    }
    if (modifier.startsWith('slight')) return 'Bear $side$onto';
    if (modifier.startsWith('sharp')) return 'Turn sharp $side$onto';
    return 'Turn $side$onto';
  }

  // --- Navigation ------------------------------------------------------------

  Future<void> _startNavigation() async {
    if (routePoints.isEmpty) return;
    setState(() {
      navigating = true;
      arrived = false;
      follow = true;
      status = null;
      alerted.clear();
    });
    unawaited(_listenToGps());
    final p = currentPosition;
    if (p != null) {
      _moveMap(LatLng(p.latitude, p.longitude), 17.5);
      _handlingPosition = true;
      await _handleNavigation(p).whenComplete(() => _handlingPosition = false);
    }
  }

  Future<void> _stopNavigation() async {
    await AppState.instance.stop();
    if (!mounted) return;
    setState(() => navigating = false);
    unawaited(_listenToGps());
  }

  int _nearestIndexIn(List<LatLng> points, LatLng p) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < points.length; i++) {
      final d = _distance(p, points[i]);
      if (d < bestDistance) {
        bestDistance = d;
        best = i;
      }
    }
    return best;
  }

  /// Index of the route point nearest to [point] and the distance to it.
  (int, double) _nearestRoutePoint(LatLng point) {
    var best = 0;
    var bestDistance = double.infinity;
    for (var i = 0; i < routePoints.length; i++) {
      final d = _distance(point, routePoints[i]);
      if (d < bestDistance) {
        bestDistance = d;
        best = i;
      }
    }
    return (best, bestDistance);
  }

  Future<void> _handleNavigation(Position position) async {
    final target = destination;
    if (target == null || routePoints.isEmpty) return;
    final me = LatLng(position.latitude, position.longitude);

    if (_distance(me, target) < 20) {
      setState(() {
        navigating = false;
        arrived = true;
        remainingMeters = 0;
      });
      unawaited(_listenToGps());
      await _vibrate('arrive', '', 0);
      return;
    }

    final (index, offRoute) = _nearestRoutePoint(me);
    final allowance = 40 + math.min(position.accuracy, 40);
    final now = DateTime.now();
    if (offRoute > allowance &&
        (lastReroute == null ||
            now.difference(lastReroute!) > const Duration(seconds: 15))) {
      lastReroute = now;
      _setStatus('Off route. Finding a new route…');
      try {
        await _fetchRoute(me, target);
        _setStatus(null);
      } catch (e) {
        _setStatus('Rerouting failed: $e');
      }
      return;
    }

    final remaining = cumulative.last - cumulative[index] + offRoute;
    if (steps.isEmpty || stepIndex >= steps.length) {
      setState(() => remainingMeters = remaining);
      return;
    }

    // Follow progress along the route, not just closeness to each turn: GPS
    // is often 20-30 m off, so a turn can be passed without ever getting
    // within a few metres of it.
    var advanced = false;
    while (stepIndex < steps.length - 1 &&
        stepIndex < stepRouteIndex.length &&
        (stepRouteIndex[stepIndex] < index ||
            _distance(me, steps[stepIndex].location) < 15)) {
      stepIndex++;
      advanced = true;
    }
    final next = steps[stepIndex];
    final alongRoute = stepIndex < stepRouteIndex.length
        ? cumulative[stepRouteIndex[stepIndex]] - cumulative[index]
        : -1.0;
    final d = alongRoute >= 0
        ? alongRoute + offRoute
        : _distance(me, next.location);
    if (advanced && mounted) setState(() {});
    setState(() {
      remainingMeters = remaining;
      metersToStep = d;
    });

    if (next.type == 'arrive') return;
    // Not awaited, so GPS updates keep flowing while the cue plays.
    if (d <= nearCueMeters && !alerted.contains('$stepIndex:near')) {
      alerted.add('$stepIndex:near');
      alerted.add('$stepIndex:far');
      unawaited(_vibrate(next.type, next.modifier, d));
    } else if (d <= farCueMeters &&
        d > nearCueMeters &&
        !alerted.contains('$stepIndex:far')) {
      alerted.add('$stepIndex:far');
      unawaited(_vibrate(next.type, next.modifier, d));
    }
  }

  HapticDirection _directionFor(String type, String modifier) {
    if (type == 'arrive') return HapticDirection.arrived;
    if (modifier == 'uturn') return HapticDirection.uTurn;
    if (modifier.contains('left')) return HapticDirection.left;
    if (modifier.contains('right')) return HapticDirection.right;
    return HapticDirection.forward;
  }

  /// Converts a route manoeuvre into a HapticLang navigation message and plays
  /// it with the user's profile and environment.
  Future<void> _vibrate(String type, String modifier, double meters) async {
    final direction = _directionFor(type, modifier);
    final band = DistanceBand.fromMeters(meters);
    final message = SemanticMessage(
      event: HapticEvent.navigation,
      urgency: direction == HapticDirection.arrived
          ? Urgency.medium
          : band == DistanceBand.near
              ? Urgency.high
              : Urgency.medium,
      direction: direction,
      distance: band,
      confirm: direction == HapticDirection.arrived,
    );
    await AppState.instance
        .playMessage(message, 'Road navigation: ${message.describe()}');
  }

  Future<void> _previewCue(RouteStep step) =>
      _vibrate(step.type, step.modifier, nearCueMeters - 5);

  // --- Formatting ------------------------------------------------------------

  String _formatDistance(double meters) {
    if (meters >= 1000) return '${(meters / 1000).toStringAsFixed(1)} km';
    if (meters >= 100) return '${(meters / 10).round() * 10} m';
    return '${meters.round()} m';
  }

  double get remainingSeconds => routeDistance <= 0
      ? 0
      : routeDuration * (remainingMeters / routeDistance).clamp(0.0, 1.0);

  String _formatDuration(double seconds) {
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60} h ${minutes % 60} min';
  }

  String get arrivalTime => TimeOfDay.fromDateTime(
          DateTime.now().add(Duration(seconds: remainingSeconds.round())))
      .format(context);

  IconData _iconFor(String type, String modifier) {
    if (type == 'arrive') return Icons.flag;
    if (type == 'roundabout' || type == 'rotary') return Icons.roundabout_right;
    if (modifier == 'uturn') return Icons.u_turn_left;
    if (modifier == 'sharp left') return Icons.turn_sharp_left;
    if (modifier == 'slight left') return Icons.turn_slight_left;
    if (modifier.contains('left')) return Icons.turn_left;
    if (modifier == 'sharp right') return Icons.turn_sharp_right;
    if (modifier == 'slight right') return Icons.turn_slight_right;
    if (modifier.contains('right')) return Icons.turn_right;
    return Icons.straight;
  }

  // --- Dialogs ---------------------------------------------------------------

  Future<void> _enterCoordinates() async {
    final lat = TextEditingController(
        text: destination?.latitude.toStringAsFixed(6) ?? '');
    final lon = TextEditingController(
        text: destination?.longitude.toStringAsFixed(6) ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Destination coordinates'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: lat,
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
              decoration: const InputDecoration(
                  labelText: 'Latitude', hintText: 'e.g. 12.9716'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: lon,
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
              decoration: const InputDecoration(
                  labelText: 'Longitude', hintText: 'e.g. 77.5946'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Go')),
        ],
      ),
    );
    final la = double.tryParse(lat.text.trim());
    final lo = double.tryParse(lon.text.trim());
    lat.dispose();
    lon.dispose();
    if (ok != true) return;
    if (la == null || lo == null || la.abs() > 90 || lo.abs() > 180) {
      _message('Enter a valid latitude (−90…90) and longitude (−180…180).');
      return;
    }
    final point = LatLng(la, lo);
    _selectDestination(point);
    _moveMap(point, 15);
  }

  void _showSteps() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        maxChildSize: 0.9,
        builder: (context, controller) => ListView.builder(
          controller: controller,
          itemCount: steps.length,
          itemBuilder: (context, i) {
            final s = steps[i];
            final current = navigating && i == stepIndex;
            final done = navigating && i < stepIndex;
            return ListTile(
              leading: Icon(_iconFor(s.type, s.modifier),
                  color: current
                      ? purpleLight
                      : done
                          ? Colors.white24
                          : Colors.white70),
              title: Text(s.instruction,
                  style: TextStyle(
                    color: done ? Colors.white38 : null,
                    fontWeight: current ? FontWeight.bold : null,
                  )),
              subtitle: s.distance > 0 && s.type != 'arrive'
                  ? Text('then ${_formatDistance(s.distance)}')
                  : null,
              trailing: IconButton(
                tooltip: 'Feel this cue',
                icon: const Icon(Icons.vibration),
                onPressed: () => _previewCue(s),
              ),
            );
          },
        ),
      ),
    );
  }

  // --- UI --------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        title: const Text('Haptic Road Navigation'),
        actions: [
          IconButton(
            tooltip: darkMap ? 'Light map' : 'Dark map',
            icon: Icon(darkMap ? Icons.light_mode : Icons.dark_mode),
            onPressed: () => setState(() => darkMap = !darkMap),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'coords') _enterCoordinates();
              if (value == 'steps' && steps.isNotEmpty) _showSteps();
              if (value == 'clear') _clearDestination();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                  value: 'coords', child: Text('Enter coordinates')),
              if (steps.isNotEmpty)
                const PopupMenuItem(value: 'steps', child: Text('All steps')),
              if (destination != null && !navigating)
                const PopupMenuItem(
                    value: 'clear', child: Text('Clear destination')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                _map(),
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: _searchArea(),
                ),
                Positioned(
                  right: 12,
                  bottom: 28,
                  child: Column(
                    children: [
                      if (routePoints.length > 1) ...[
                        FloatingActionButton.small(
                          heroTag: 'route',
                          tooltip: 'Show whole route',
                          backgroundColor: surface,
                          onPressed: () {
                            setState(() => follow = false);
                            _fitRoute();
                          },
                          child: const Icon(Icons.alt_route),
                        ),
                        const SizedBox(height: 10),
                      ],
                      FloatingActionButton(
                        heroTag: 'locate',
                        tooltip: 'My location',
                        backgroundColor: follow ? purple : surface,
                        onPressed: () {
                          final me = here;
                          if (me == null) {
                            _message('Waiting for your location…');
                            return;
                          }
                          setState(() => follow = true);
                          _moveMap(me, navigating ? 17.5 : 16.5);
                        },
                        child: Icon(follow
                            ? Icons.my_location
                            : Icons.location_searching),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _panel(),
        ],
      ),
    );
  }

  Widget _map() {
    final me = here;
    final heading = currentPosition?.heading ?? 0;
    final moving = (currentPosition?.speed ?? 0) > 0.7 && heading >= 0;
    final passed = navigating && routePoints.isNotEmpty && me != null
        ? _nearestRoutePoint(me).$1
        : 0;
    return FlutterMap(
      mapController: mapController,
      options: MapOptions(
        initialCenter: destination ?? const LatLng(20.5937, 78.9629),
        initialZoom: destination != null ? 14 : 4.5,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onMapReady: () {
          mapReady = true;
          final p = here;
          if (p != null) _moveMap(p, 16);
        },
        onPositionChanged: (camera, hasGesture) {
          if (hasGesture && follow) setState(() => follow = false);
        },
        onTap: (_, point) {
          if (results.isNotEmpty || searchFocus.hasFocus) {
            searchFocus.unfocus();
            setState(() => results = []);
            return;
          }
          if (!navigating) _selectDestination(point);
        },
        onLongPress: (_, point) => _selectDestination(point),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.example.haptic_bridge',
          maxZoom: 19,
          tileBuilder: darkMap ? darkModeTileBuilder : null,
        ),
        if (routePoints.length > 1)
          PolylineLayer(polylines: [
            Polyline(
              points: routePoints,
              color: navigating ? purple : purple.withValues(alpha: 0.85),
              strokeWidth: 7,
              borderColor: const Color(0xFF3B1F7A),
              borderStrokeWidth: 2,
            ),
            if (passed > 0)
              Polyline(
                points: routePoints.sublist(0, passed + 1),
                color: Colors.grey,
                strokeWidth: 7,
              ),
          ]),
        if (me != null && currentPosition!.accuracy > 0)
          CircleLayer(circles: [
            CircleMarker(
              point: me,
              radius: currentPosition!.accuracy,
              useRadiusInMeter: true,
              color: Colors.lightBlueAccent.withValues(alpha: 0.12),
              borderColor: Colors.lightBlueAccent.withValues(alpha: 0.4),
              borderStrokeWidth: 1,
            ),
          ]),
        MarkerLayer(markers: [
          if (navigating && stepIndex < steps.length)
            Marker(
              point: steps[stepIndex].location,
              width: 30,
              height: 30,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: purple, width: 3),
                ),
                child: Icon(
                    _iconFor(steps[stepIndex].type, steps[stepIndex].modifier),
                    size: 16,
                    color: purple),
              ),
            ),
          if (destination != null)
            Marker(
              point: destination!,
              width: 46,
              height: 46,
              alignment: Alignment.topCenter,
              child: const Icon(Icons.location_on,
                  color: Colors.redAccent, size: 46),
            ),
          if (me != null)
            Marker(
              point: me,
              width: 34,
              height: 34,
              child: moving
                  ? Transform.rotate(
                      angle: heading * math.pi / 180,
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.4),
                                blurRadius: 6),
                          ],
                        ),
                        child: const Icon(Icons.navigation,
                            color: Color(0xFF1E88E5), size: 24),
                      ),
                    )
                  : Container(
                      margin: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E88E5),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.black.withValues(alpha: 0.4),
                              blurRadius: 6),
                        ],
                      ),
                    ),
            ),
        ]),
        const SimpleAttributionWidget(
          source: Text('OpenStreetMap contributors'),
          alignment: Alignment.bottomLeft,
        ),
      ],
    );
  }

  Widget _searchArea() {
    return Column(
      children: [
        Material(
          color: surface,
          elevation: 6,
          borderRadius: BorderRadius.circular(16),
          child: Column(
            children: [
              TextField(
                controller: searchController,
                focusNode: searchFocus,
                enabled: !navigating,
                textInputAction: TextInputAction.search,
                onSubmitted: _search,
                decoration: InputDecoration(
                  hintText: 'Search a place or address',
                  prefixIcon: const Icon(Icons.search),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  suffixIcon: searching
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : searchController.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () {
                                searchController.clear();
                                setState(() => results = []);
                              },
                            ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (!navigating)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                  child: Row(
                    children: [
                      _modeChip(TravelMode.walk, Icons.directions_walk, 'Walk'),
                      const SizedBox(width: 8),
                      _modeChip(
                          TravelMode.drive, Icons.directions_car, 'Drive'),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (results.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 280),
            child: Material(
              color: surface,
              elevation: 6,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: results.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: Colors.white10),
                itemBuilder: (context, i) {
                  final r = results[i];
                  final me = here;
                  return ListTile(
                    leading: const Icon(Icons.place, color: purpleLight),
                    title: Text(r.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(r.detail,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: me == null
                        ? null
                        : Text(_formatDistance(_distance(me, r.point)),
                            style: const TextStyle(
                                color: mutedText, fontSize: 12)),
                    onTap: () {
                      searchController.text = r.name;
                      _selectDestination(r.point, name: r.name);
                    },
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _modeChip(TravelMode value, IconData icon, String label) {
    return ChoiceChip(
      avatar: Icon(icon, size: 18),
      label: Text(label),
      selected: mode == value,
      onSelected: (_) {
        if (mode == value) return;
        setState(() => mode = value);
        if (destination != null) unawaited(_planRoute());
      },
    );
  }

  Widget _panel() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 12)],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ..._panelContent(),
              if (status != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.info_outline,
                        size: 16, color: warningColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(status!,
                          style: const TextStyle(
                              color: warningColor, fontSize: 12)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              const Text(
                'Routing: OSRM / FOSSGIS · Search: Nominatim · '
                'Not for safety-critical travel.',
                style: TextStyle(color: Colors.white38, fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _panelContent() {
    final accuracy = currentPosition?.accuracy;
    if (arrived) {
      return [
        Row(
          children: [
            const Icon(Icons.check_circle, color: successColor, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Text('You have arrived\n${destinationName ?? ''}',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
              onPressed: _clearDestination, child: const Text('Done')),
        ),
      ];
    }

    if (navigating) {
      final next = stepIndex < steps.length ? steps[stepIndex] : null;
      return [
        Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration:
                  const BoxDecoration(color: purple, shape: BoxShape.circle),
              child: Icon(
                  next == null
                      ? Icons.straight
                      : _iconFor(next.type, next.modifier),
                  size: 32),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_formatDistance(metersToStep),
                      style: const TextStyle(
                          fontSize: 26, fontWeight: FontWeight.bold)),
                  Text(next?.instruction ?? 'Continue to destination',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                '${_formatDuration(remainingSeconds)} · '
                '${_formatDistance(remainingMeters)} · arrive $arrivalTime',
                style: const TextStyle(color: mutedText),
              ),
            ),
            IconButton(
              tooltip: 'All steps',
              onPressed: steps.isEmpty ? null : _showSteps,
              icon: const Icon(Icons.format_list_bulleted),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: errorColor),
              onPressed: _stopNavigation,
              icon: const Icon(Icons.stop),
              label: const Text('Stop'),
            ),
          ],
        ),
        Text(
          'You will feel each turn at ${farCueMeters.round()} m and '
          '${nearCueMeters.round()} m${accuracy == null ? '' : ' · GPS ±${accuracy.round()} m'}',
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ];
    }

    if (destination == null) {
      return [
        const Text('Where to?',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(
          locating
              ? 'Finding your location…'
              : 'Search a place, or tap the map to drop a destination pin.'
                  '${accuracy == null ? '' : '\nYour location is accurate to ±${accuracy.round()} m.'}',
          style: const TextStyle(color: mutedText),
        ),
        if (locating) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
      ];
    }

    return [
      Row(
        children: [
          const Icon(Icons.location_on, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(destinationName ?? 'Destination',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ),
          IconButton(
            tooltip: 'Clear',
            onPressed: _clearDestination,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      if (loading) ...[
        Text(
            'Finding a ${mode == TravelMode.walk ? 'walking' : 'driving'} '
            'route…',
            style: const TextStyle(color: mutedText)),
        const SizedBox(height: 8),
        const LinearProgressIndicator(),
      ] else if (routePoints.isNotEmpty) ...[
        Text(
          '${_formatDuration(routeDuration)} '
          '${mode == TravelMode.walk ? 'walk' : 'drive'} · '
          '${_formatDistance(routeDistance)} · ${steps.length} steps · '
          'arrive ${TimeOfDay.fromDateTime(DateTime.now().add(Duration(seconds: routeDuration.round()))).format(context)}',
          style: const TextStyle(color: mutedText),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: here == null ? null : _startNavigation,
                icon: const Icon(Icons.navigation),
                label: const Text('Start'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _showSteps,
              icon: const Icon(Icons.format_list_bulleted),
              label: const Text('Steps'),
            ),
          ],
        ),
      ] else
        TextButton.icon(
          onPressed: _planRoute,
          icon: const Icon(Icons.refresh),
          label: const Text('Try again'),
        ),
    ];
  }
}
