import 'dart:async';
import 'dart:math';

import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../data/cloud_service.dart';
import '../../data/local_store.dart';
import '../../haptics/haptic_engine.dart' show hapticsChannel;
import '../../haptics/haptic_lang.dart';
import '../../haptics/haptic_models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

const _notificationChannel =
    MethodChannel('com.example.haptic_bridge/notifications');

enum LinkState { disconnected, connecting, connected, offline, error }

/// One message in this session's conversation.
class ChatEntry {
  ChatEntry({
    required this.outgoing,
    required this.meaning,
    required this.text,
    this.key,
  }) : time = DateTime.now();

  final bool outgoing;
  final String meaning;
  final String text;
  final String? key;
  final DateTime time;

  /// For sent messages: how many other phones confirmed they felt it.
  int feltBy = 0;

  /// For sent messages: how many other phones opened the chat and saw it.
  int seenBy = 0;
}

/// One-tap messages for everyday situations.
class QuickMessage {
  const QuickMessage(this.label, this.icon, this.message, this.text);

  final String label;
  final IconData icon;
  final SemanticMessage message;
  final String text;
}

const quickMessages = [
  QuickMessage(
      'On my way',
      Icons.directions_walk,
      SemanticMessage(event: HapticEvent.message, urgency: Urgency.low),
      'On my way'),
  QuickMessage(
      'Come here',
      Icons.near_me,
      SemanticMessage(event: HapticEvent.message, urgency: Urgency.medium),
      'Please come here'),
  QuickMessage(
      'I am OK',
      Icons.check_circle_outline,
      SemanticMessage(
          event: HapticEvent.success, urgency: Urgency.low, confirm: true),
      'I am OK'),
  QuickMessage(
      'SOS',
      Icons.sos,
      SemanticMessage(event: HapticEvent.warning, urgency: Urgency.emergency),
      'SOS - I need help'),
];

/// Phone-to-phone HapticLang messaging over Firebase Realtime Database.
///
/// Database layout:
///   rooms/{ROOM}/messages/{pushId} = {senderId, code, text, type, timestamp}
///   rooms/{ROOM}/presence/{uid}    = {online, since}
class ConnectSection extends StatefulWidget {
  const ConnectSection({super.key});

  @override
  State<ConnectSection> createState() => _ConnectSectionState();
}

class _ConnectSectionState extends State<ConnectSection>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final app = AppState.instance;
  final room = TextEditingController(text: 'HAPTICBRIDGE01');
  final message = TextEditingController();
  final urlController = TextEditingController();
  final sosPhone = TextEditingController();

  LinkState link = LinkState.disconnected;
  String status = 'Not connected';
  String? connectedRoom;
  String? myUid;
  int peers = 0;
  bool sending = false;
  /// Label of the quick message being sent, so only that chip shows it.
  String? quickSending;

  // Message composer
  HapticEvent event = HapticEvent.message;
  Urgency urgency = Urgency.medium;
  HapticDirection direction = HapticDirection.left;
  DistanceBand distance = DistanceBand.near;
  bool confirm = false;

  // Last received message
  String received = 'No message received yet.';
  String receivedMeaning = '';
  DateTime? receivedAt;
  int receivedCount = 0;
  int sentCount = 0;

  bool? notificationAccess;
  bool listenerAvailable = true;

  StreamSubscription<DatabaseEvent>? listener;
  StreamSubscription<DatabaseEvent>? presenceListener;
  StreamSubscription<DatabaseEvent>? connectedListener;
  DatabaseReference? roomRef;
  DatabaseReference? presenceRef;

  final seen = <String>{};
  int joinedAt = 0;
  static const historyWindow = Duration(minutes: 10);
  bool autoRejoin = true;
  bool manuallyDisconnected = false;
  final chat = <ChatEntry>[];
  final ackListeners = <StreamSubscription<DatabaseEvent>>[];

  /// Received messages not yet seen on screen. "Seen" receipts are stored
  /// as `acks/seen_{message}/{uid}`, next to the "felt" receipts.
  final unseen = <String>{};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    app.sosRequests.addListener(_onSosRequest);
    app.connectOnScreen.addListener(_markSeen);
    WidgetsBinding.instance.addObserver(this);
    _restoreRoom();
    LocalStore.sosPhone().then((v) {
      if (mounted) sosPhone.text = v;
    });
    urlController.text = app.cloud.databaseUrl ?? '';
    checkNotificationAccess();
  }

  @override
  void dispose() {
    app.sosRequests.removeListener(_onSosRequest);
    app.connectOnScreen.removeListener(_markSeen);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(disconnect(updateUi: false));
    room.dispose();
    message.dispose();
    urlController.dispose();
    sosPhone.dispose();
    super.dispose();
  }

  void toast(String value) => showMessage(context, value);

  void setStatus(LinkState state, String text) {
    if (!mounted) return;
    setState(() {
      link = state;
      status = text;
    });
    _reportRoom();
  }

  void _reportRoom() {
    final connected = link == LinkState.connected && connectedRoom != null;
    app.updateRoom(
      id: connectedRoom ?? room.text.trim().toUpperCase(),
      connected: connected,
      peers: peers,
    );
    // While this screen is listening it plays messages itself; otherwise the
    // background SOS service does, even with the app open.
    hapticsChannel
        .invokeMethod<void>('setRoomListening', {'on': connected})
        .catchError((Object _) {});
  }

  /// Restores the saved room and rejoins it if the user was connected last
  /// time (an emergency room is set up once, then always on).
  Future<void> _restoreRoom() async {
    final saved = await LocalStore.lastRoom();
    final rejoin = await LocalStore.autoConnect();
    if (!mounted) return;
    setState(() => autoRejoin = rejoin);
    if (saved != null) room.text = saved;
    _reportRoom();
    if (saved == null || !rejoin) return;
    await _rejoin();
  }

  bool _rejoining = false;

  /// Keeps trying to rejoin the saved room: at startup Firebase or the
  /// network may not be ready yet.
  Future<void> _rejoin() async {
    if (_rejoining) return;
    _rejoining = true;
    try {
      for (var attempt = 0; attempt < 60; attempt++) {
        if (!mounted || !autoRejoin || manuallyDisconnected) return;
        if (connectedRoom != null && link != LinkState.error) return;
        if (app.firebaseReady && link != LinkState.connecting) {
          await connect(quiet: true);
          if (connectedRoom != null) return;
        }
        await Future<void>.delayed(Duration(seconds: attempt < 5 ? 3 : 10));
      }
    } finally {
      _rejoining = false;
    }
  }

  /// Opening the app again always rejoins the emergency room, even after a
  /// manual Disconnect (turn off "Rejoin automatically" to stay out).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _markSeen();
    if (state != AppLifecycleState.resumed || !autoRejoin) return;
    if (room.text.trim().isEmpty) return;
    if (connectedRoom != null && link == LinkState.connected) return;
    manuallyDisconnected = false;
    _rejoin();
  }

  /// Home → Hold for SOS.
  Future<void> _onSosRequest() async {
    final phone = sosPhone.text.trim();
    // No internet: go straight to the text-message backup.
    if (phone.isNotEmpty && link != LinkState.connected) {
      unawaited(_smsBackup(phone));
    }
    if (connectedRoom == null || link != LinkState.connected) {
      await connect(quiet: true);
    }
    if (connectedRoom == null) {
      toast(phone.isEmpty
          ? 'SOS not sent: no internet. Add an emergency SMS number in '
              'Lab → Connect to send SOS without internet.'
          : 'No internet: SOS text message prepared – press Send.');
      return;
    }
    await sendQuick(quickMessages.last);
    toast('SOS sent to room $connectedRoom.');
  }

  /// Opens the SMS app with an SOS text and location. SMS needs only mobile
  /// signal, so it reaches the contact (and vibrates their phone) offline.
  Future<void> _smsBackup(String phone) async {
    var where = '';
    try {
      final pos = await Geolocator.getLastKnownPosition();
      if (pos != null) {
        where = ' My location: https://maps.google.com/?q='
            '${pos.latitude.toStringAsFixed(5)},${pos.longitude.toStringAsFixed(5)}';
      }
    } catch (_) {}
    final body = 'SOS! I need help.$where (HapticBridge emergency, '
        '${HapticLang.encodeSemantic(quickMessages.last.message)})';
    try {
      await hapticsChannel
          .invokeMethod<bool>('openSms', {'phone': phone, 'body': body});
    } catch (e) {
      debugPrint('SMS backup failed: $e');
    }
  }

  SemanticMessage get outgoing => SemanticMessage(
        event: event,
        urgency: urgency,
        direction: direction,
        distance: distance,
        confirm: confirm,
      ).normalized();

  Future<void> connect({bool quiet = false}) async {
    final id = room.text.trim().toUpperCase();
    manuallyDisconnected = false;

    if (!RegExp(r'^[A-Z0-9_-]{4,32}$').hasMatch(id)) {
      if (!quiet) toast('Room ID: 4–32 characters, letters, numbers, - or _.');
      return;
    }

    await disconnect(updateUi: false);
    seen.clear();
    unseen.clear();
    chat.clear();
    setStatus(LinkState.connecting, 'Signing in...');

    try {
      final user = await app.cloud.ensureSignedIn();
      app.reportCloudStatus(null);
      myUid = user.uid;
      final db = app.cloud.database;

      setStatus(LinkState.connecting, 'Connecting to $id...');

      // Only messages sent after joining are played, so old history is never
      // downloaded or replayed.
      var offset = 0;
      try {
        final event = await db
            .ref('.info/serverTimeOffset')
            .once()
            .timeout(const Duration(seconds: 5));
        offset = (event.snapshot.value as num?)?.toInt() ?? 0;
      } catch (_) {
        offset = 0;
      }
      final joinedAt = DateTime.now().millisecondsSinceEpoch + offset;
      this.joinedAt = joinedAt;

      final ref = db.ref('rooms/$id');
      roomRef = ref;

      listener = ref
          .child('messages')
          .orderByChild('timestamp')
          // Also load the last few minutes, so a phone that joins a little
          // late still sees (but does not re-play) recent messages.
          .startAt(joinedAt - historyWindow.inMilliseconds)
          .onChildAdded
          .listen(_onMessage, onError: (Object e) {
        setStatus(LinkState.error,
            'Listening failed: ${CloudService.describeDatabaseError(e)}');
      });

      presenceRef = ref.child('presence/${user.uid}');
      await presenceRef!
          .onDisconnect()
          .remove()
          .timeout(const Duration(seconds: 10));
      await presenceRef!
          .set({'online': true, 'since': ServerValue.timestamp}).timeout(
              const Duration(seconds: 10));

      presenceListener = ref.child('presence').onValue.listen((event) {
        final value = event.snapshot.value;
        final count = value is Map
            ? value.keys.where((k) => k.toString() != myUid).length
            : 0;
        if (mounted) setState(() => peers = count);
        _reportRoom();
      }, onError: (Object e) {
        debugPrint('Presence error: $e');
      });

      connectedListener = db.ref('.info/connected').onValue.listen((event) {
        final online = event.snapshot.value == true;
        if (connectedRoom == null) return;
        setStatus(
          online ? LinkState.connected : LinkState.offline,
          online
              ? 'Connected to $connectedRoom'
              : 'Connection lost – reconnecting automatically...',
        );
        if (online && presenceRef != null) {
          // Re-register presence after a reconnect.
          presenceRef!
              .set({'online': true, 'since': ServerValue.timestamp}).catchError(
                  (Object _) {});
        }
      });

      connectedRoom = id;
      await LocalStore.setLastRoom(id);
      setStatus(LinkState.connected, 'Connected to $id');
      if (autoRejoin) _sosWatch(true);
    } on TimeoutException {
      await disconnect(updateUi: false);
      const text = 'The database did not respond. Most likely no Realtime '
          'Database has been created yet: Firebase console → Build → Realtime '
          'Database → Create database. If it exists in another region, paste '
          'its URL under Database settings below.';
      app.reportCloudStatus(text);
      setStatus(LinkState.error, text);
    } catch (e) {
      await disconnect(updateUi: false);
      final text = CloudService.describeDatabaseError(e);
      app.reportCloudStatus(text);
      setStatus(LinkState.error, 'Connection failed: $text');
    }
  }

  Future<void> _onMessage(DatabaseEvent event) async {
    final key = event.snapshot.key;
    if (key == null || !seen.add(key)) return;

    final value = event.snapshot.value;
    if (value is! Map) return;

    final data = Map<Object?, Object?>.from(value);
    final text = data['text']?.toString() ?? '';
    final timestamp = (data['timestamp'] as num?)?.toInt() ?? joinedAt;
    final history = timestamp < joinedAt;
    final own = data['senderId']?.toString() == myUid;

    // Our own messages are never played. Messages sent from this phone in
    // this session are already in the chat; earlier ones are restored here.
    if (own) {
      if (history && mounted) {
        String meaning;
        try {
          meaning = HapticLang.decodeSemantic(data['code']?.toString() ?? '')
              .describe();
        } on FormatException {
          meaning = 'Message';
        }
        final entry =
            ChatEntry(outgoing: true, meaning: meaning, text: text, key: key);
        setState(() => chat.insert(0, entry));
        _watchReceipts(key, entry);
      }
      return;
    }

    SemanticMessage semantic;
    final code = data['code']?.toString();
    try {
      semantic = code != null
          ? HapticLang.decodeSemantic(code)
          : _legacy(data['type']?.toString());
    } on FormatException {
      semantic = _legacy(data['type']?.toString());
    }

    if (!mounted) return;
    setState(() {
      received = text.isEmpty ? '(no text)' : text;
      receivedMeaning = semantic.describe();
      receivedAt = DateTime.fromMillisecondsSinceEpoch(timestamp);
      if (!history) receivedCount++;
      chat.insert(
          0,
          ChatEntry(
            outgoing: false,
            meaning: semantic.describe(),
            text: text,
            key: key,
          ));
    });

    // An SOS sent while this app was closed is not shown quietly: if this
    // phone has not felt it yet, alert and vibrate now.
    final uid = myUid;
    final missedSos = history &&
        semantic.urgency == Urgency.emergency &&
        uid != null &&
        !await _alreadyFelt(key, uid);

    // In the background the SOS service plays and acknowledges emergencies.
    if (!history &&
        semantic.urgency == Urgency.emergency &&
        autoRejoin &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }

    unseen.add(key);
    _markSeen();

    // Felt receipt only when this phone really vibrates: older messages
    // loaded on reopening are shown, not felt (except a missed SOS).
    if (uid != null && (!history || missedSos)) {
      roomRef
          ?.child('acks/$key/$uid')
          .set(ServerValue.timestamp)
          .catchError((Object e) => debugPrint('Ack failed: $e'));
    }

    if (missedSos) {
      _showMissedSos(text, timestamp);
      await app.playMessage(semantic, 'Missed SOS: ${semantic.describe()}');
      return;
    }

    // Other recent history is shown but not vibrated again.
    if (history) return;
    await app.playMessage(semantic, 'Received: ${semantic.describe()}');
  }

  /// Background watcher (Android service) so an SOS is felt even when the
  /// app is closed.
  void _sosWatch(bool on) {
    final room = connectedRoom;
    final call = on && room != null
        ? hapticsChannel.invokeMethod<bool>(
            'startSosWatch', {'room': room, 'url': app.cloud.databaseUrl})
        : hapticsChannel.invokeMethod<bool>('stopSosWatch');
    call.catchError((Object e) {
      debugPrint('SOS watch: $e');
      return false;
    });
  }

  Future<bool> _alreadyFelt(String key, String uid) async {
    try {
      final snap = await roomRef?.child('acks/$key/$uid').get();
      return snap?.exists ?? false;
    } catch (e) {
      debugPrint('Ack check failed: $e');
      return false;
    }
  }

  void _showMissedSos(String text, int timestamp) {
    if (!mounted) return;
    final minutes = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(timestamp))
        .inMinutes;
    final when = minutes < 1 ? 'just now' : '$minutes min ago';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.sos, color: Colors.redAccent, size: 40),
        title: const Text('Missed SOS'),
        content: Text(
          'Someone in room ${connectedRoom ?? ''} sent an emergency '
          'signal $when while this app was closed.'
          '${text.isEmpty ? '' : '\n\n"$text"'}\n\nPlease contact them now.',
        ),
        actions: [
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _watchReceipts(String key, ChatEntry entry) {
    final ref = roomRef;
    if (ref == null) return;
    ackListeners.add(ref.child('acks/$key').onValue.listen((event) {
      final value = event.snapshot.value;
      final count = value is Map ? value.length : 0;
      if (mounted) setState(() => entry.feltBy = count);
    }, onError: (Object e) => debugPrint('Ack listen failed: $e')));
    ackListeners.add(ref.child('acks/seen_$key').onValue.listen((event) {
      final value = event.snapshot.value;
      final count = value is Map ? value.length : 0;
      if (mounted) setState(() => entry.seenBy = count);
    }, onError: (Object e) => debugPrint('Seen listen failed: $e')));
  }

  /// Marks received messages as seen, only while this chat is on screen and
  /// the app is in front.
  void _markSeen() {
    final uid = myUid;
    final ref = roomRef;
    if (unseen.isEmpty || uid == null || ref == null) return;
    if (!app.connectOnScreen.value) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    hapticsChannel
        .invokeMethod('clearMessageNotifications')
        .catchError((Object _) => null);
    for (final key in unseen) {
      ref
          .child('acks/seen_$key/$uid')
          .set(ServerValue.timestamp)
          .catchError((Object e) => debugPrint('Seen failed: $e'));
    }
    unseen.clear();
  }

  /// Messages from the earlier app version only had a priority type.
  SemanticMessage _legacy(String? type) => SemanticMessage(
        event: HapticEvent.notification,
        urgency: switch (type) {
          'Priority' => Urgency.high,
          'Important' => Urgency.medium,
          _ => Urgency.low,
        },
      );

  Future<void> sendQuick(QuickMessage quick) async {
    if (connectedRoom == null) {
      toast('Connect to a room first.');
      return;
    }
    if (quickSending == quick.label) return;
    setState(() => quickSending = quick.label);
    try {
      await send(override: quick.message, overrideText: quick.text);
    } finally {
      if (mounted) setState(() => quickSending = null);
    }
  }

  Future<void> send({SemanticMessage? override, String? overrideText}) async {
    final value = overrideText ?? message.text.trim();
    final ref = roomRef;
    final uid = myUid;

    if (ref == null || uid == null || connectedRoom == null) {
      toast('Connect to a room first.');
      return;
    }

    final m = override?.normalized() ?? outgoing;
    final composed = override == null;
    if (composed) setState(() => sending = true);
    try {
      final msgRef = ref.child('messages').push();
      final entry = ChatEntry(
        outgoing: true,
        meaning: m.describe(),
        text: value,
        key: msgRef.key,
      );
      await msgRef.set({
        'senderId': uid,
        'code': m.toCode(),
        'text': value,
        // Kept for phones still running the earlier version.
        'type': switch (m.urgency) {
          Urgency.low => 'Normal',
          Urgency.medium => 'Important',
          _ => 'Priority',
        },
        'timestamp': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 10));

      if (overrideText == null) message.clear();
      sentCount++;
      if (mounted) setState(() => chat.insert(0, entry));
      final key = msgRef.key;
      if (key != null) {
        seen.add(key);
        _watchReceipts(key, entry);
      }
      await app.logActivity('Sent: ${m.describe()}');
      if (mounted) {
        setStatus(link, 'Message sent to $connectedRoom (${m.toCode()})');
      }
    } on TimeoutException {
      toast('Sending timed out. The message will be delivered when the '
          'connection returns.');
    } catch (e) {
      toast('Message sending failed: ${CloudService.describeDatabaseError(e)}');
    } finally {
      if (composed && mounted) setState(() => sending = false);
    }
  }

  Future<void> disconnect({bool updateUi = true}) async {
    for (final sub in ackListeners) {
      await sub.cancel();
    }
    ackListeners.clear();
    await listener?.cancel();
    await presenceListener?.cancel();
    await connectedListener?.cancel();
    listener = null;
    presenceListener = null;
    connectedListener = null;
    final presence = presenceRef;
    presenceRef = null;
    roomRef = null;
    connectedRoom = null;
    if (presence != null) {
      try {
        await presence.remove().timeout(const Duration(seconds: 3));
        await presence.onDisconnect().cancel();
      } catch (_) {}
    }
    if (updateUi) {
      if (mounted) setState(() => peers = 0);
      setStatus(LinkState.disconnected, 'Disconnected');
    }
  }

  /// Creates a hard-to-guess private room code, e.g. HB-7KQ2MX.
  void generateRoom() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();
    final code =
        List.generate(6, (_) => chars[random.nextInt(chars.length)]).join();
    setState(() => room.text = 'HB-$code');
  }

  Future<void> copyRoom() async {
    await Clipboard.setData(ClipboardData(text: room.text.trim()));
    toast('Room code copied. Share it with the other phone.');
  }

  Future<void> saveUrl() async {
    try {
      await app.cloud.setDatabaseUrl(urlController.text);
      toast('Database URL saved. Connect again to use it.');
      setState(() {});
    } on CloudException catch (e) {
      toast(e.message);
    }
  }

  Future<void> checkNotificationAccess() async {
    try {
      final available = await _notificationChannel
          .invokeMethod<bool>('isNotificationListenerAvailable');
      final enabled = await _notificationChannel
          .invokeMethod<bool>('isNotificationAccessEnabled');
      if (mounted) {
        setState(() {
          listenerAvailable = available ?? true;
          notificationAccess = enabled;
        });
      }
    } catch (_) {
      if (mounted) setState(() => notificationAccess = null);
    }
  }

  Future<void> openNotificationSettings() async {
    try {
      await _notificationChannel.invokeMethod('openNotificationSettings');
    } catch (e) {
      toast('Could not open notification settings: $e');
    }
  }

  Widget _chatBubble(ChatEntry e) {
    final time = TimeOfDay.fromDateTime(e.time).format(context);
    return Align(
      alignment: e.outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: e.outgoing ? purple.withValues(alpha: 0.35) : surfaceHigh,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(e.outgoing ? 16 : 4),
              bottomRight: Radius.circular(e.outgoing ? 4 : 16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (e.text.isNotEmpty)
                Text(e.text, style: const TextStyle(fontSize: 15)),
              Text(e.meaning,
                  style: const TextStyle(color: purpleLight, fontSize: 12)),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(time,
                      style: const TextStyle(color: mutedText, fontSize: 11)),
                  if (e.outgoing) ...[
                    const SizedBox(width: 6),
                    Icon(
                        e.seenBy > 0 || e.feltBy > 0
                            ? Icons.done_all
                            : Icons.done,
                        size: 14,
                        color: _receiptColor(e)),
                    const SizedBox(width: 3),
                    Text(_receiptText(e),
                        style:
                            TextStyle(color: _receiptColor(e), fontSize: 11)),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Sent (one grey tick) → Felt (two grey ticks: the phone vibrated)
  /// → Seen (two blue ticks: the chat was opened).
  String _receiptText(ChatEntry e) {
    String phones(int n) => n > 1 ? ' by $n phones' : '';
    if (e.seenBy > 0) return 'Seen${phones(e.seenBy)}';
    if (e.feltBy > 0) return 'Felt${phones(e.feltBy)}';
    return 'Sent';
  }

  Color _receiptColor(ChatEntry e) => e.seenBy > 0
      ? Colors.lightBlueAccent
      : e.feltBy > 0
          ? Colors.white70
          : mutedText;

  Color get statusColor => switch (link) {
        LinkState.connected => successColor,
        LinkState.connecting => warningColor,
        LinkState.offline => warningColor,
        LinkState.error => errorColor,
        LinkState.disconnected => mutedText,
      };

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final connected = connectedRoom != null;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        const Heading('Phone-to-Phone',
            'Send HapticLang messages that the other phone feels.'),
        if (!app.firebaseReady)
          InfoBanner(
            icon: Icons.cloud_off,
            color: errorColor,
            text: 'Firebase is not available, so this feature is disabled. '
                '${app.cloudStatus ?? ''}',
          )
        else if (app.cloudStatus != null && link != LinkState.connected)
          InfoBanner(
              icon: Icons.warning_amber,
              color: warningColor,
              text: app.cloudStatus!),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.circle, size: 12, color: statusColor),
                  const SizedBox(width: 8),
                  Expanded(child: Text(status)),
                  if (link == LinkState.connecting)
                    const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                ],
              ),
              if (connected) ...[
                const SizedBox(height: 6),
                Text(
                  'Other phones in room: $peers • sent $sentCount • '
                  'received $receivedCount',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: room,
                textCapitalization: TextCapitalization.characters,
                enabled: !connected,
                decoration: InputDecoration(
                  labelText: 'Shared room ID',
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'New private room',
                        icon: const Icon(Icons.casino_outlined),
                        onPressed: connected ? null : generateRoom,
                      ),
                      IconButton(
                        tooltip: 'Copy room code',
                        icon: const Icon(Icons.copy),
                        onPressed: copyRoom,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: connected
                    ? OutlinedButton.icon(
                        onPressed: () async {
                          // Leaves the chat only: while "Rejoin
                          // automatically" is on, an SOS is still felt.
                          manuallyDisconnected = true;
                          await disconnect();
                        },
                        icon: const Icon(Icons.link_off),
                        label: const Text('Disconnect'),
                      )
                    : FilledButton.icon(
                        onPressed:
                            !app.firebaseReady || link == LinkState.connecting
                                ? null
                                : connect,
                        icon: const Icon(Icons.link),
                        label: const Text('Connect / Listen to Room'),
                      ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: autoRejoin,
                title: const Text('Rejoin automatically'),
                subtitle: const Text(
                    'Emergency room: an SOS from this room is felt even after '
                    'Disconnect or with the app closed, and the room rejoins '
                    'when the app opens. Turn off to stop SOS alerts.'),
                onChanged: (value) {
                  setState(() => autoRejoin = value);
                  LocalStore.setAutoConnect(value);
                  _sosWatch(value && connectedRoom != null);
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: sosPhone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Emergency SMS number',
                  helperText: 'Backup without internet: Hold for SOS opens a '
                      'text message with your location.',
                  helperMaxLines: 2,
                  prefixIcon: Icon(Icons.sms_outlined),
                ),
                onChanged: LocalStore.setSosPhone,
              ),
            ],
          ),
        ),
        const SectionTitle('Quick messages',
            subtitle: 'One tap sends a ready-made HapticLang message.'),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final q in quickMessages)
              ActionChip(
                avatar: quickSending == q.label
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(q.icon,
                        size: 18,
                        color: q.message.urgency == Urgency.emergency
                            ? errorColor
                            : purpleLight),
                label: Text(q.label),
                onPressed: connected ? () => sendQuick(q) : null,
              ),
          ],
        ),
        const SectionTitle('Compose message'),
        LabeledField(
          'Event',
          ChoiceWrap<HapticEvent>(
            values: HapticEvent.values,
            selected: event,
            label: (e) => e.label,
            onSelected: (e) => setState(() => event = e),
          ),
        ),
        if (event == HapticEvent.navigation) ...[
          LabeledField(
            'Direction',
            ChoiceWrap<HapticDirection>(
              values: HapticDirection.values,
              selected: direction,
              label: (d) => d.label,
              onSelected: (d) => setState(() => direction = d),
            ),
          ),
          if (direction != HapticDirection.arrived)
            LabeledField(
              'Distance',
              ChoiceWrap<DistanceBand>(
                values: DistanceBand.values,
                selected: distance,
                label: (d) => d.label,
                onSelected: (d) => setState(() => distance = d),
              ),
            ),
        ],
        LabeledField(
          'Urgency',
          ChoiceWrap<Urgency>(
            values: Urgency.values,
            selected: urgency,
            label: (u) => u.label,
            onSelected: (u) => setState(() => urgency = u),
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: confirm,
          onChanged: (v) => setState(() => confirm = v ?? false),
          title: const Text('Add confirmation signal'),
        ),
        TextField(
          controller: message,
          maxLength: 200,
          maxLines: 2,
          decoration:
              const InputDecoration(labelText: 'Optional text to display'),
        ),
        Text('Code: ${outgoing.toCode()}',
            style: const TextStyle(
                color: purpleLight, fontFamily: 'monospace', fontSize: 12)),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: connected && !sending ? send : null,
          icon: sending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send),
          label: const Text('Send to Other Phone'),
        ),
        const SizedBox(height: 8),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Latest received message',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(received),
              if (receivedMeaning.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('Felt as: $receivedMeaning',
                    style: const TextStyle(color: purpleLight)),
              ],
              if (receivedAt != null)
                Text(
                  'at ${TimeOfDay.fromDateTime(receivedAt!).format(context)}',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
            ],
          ),
        ),
        if (chat.isNotEmpty) ...[
          const SectionTitle('Conversation'),
          for (final entry in chat.take(20)) _chatBubble(entry),
        ],
        const InfoBanner(
          text: 'The receiving phone plays the message with ITS OWN profile, '
              'environment and hardware: the code is universal, the feel is '
              'personal.',
        ),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Database settings'),
            subtitle: Text(app.cloud.databaseUrlLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: mutedText, fontSize: 12)),
            children: [
              const Text(
                'If your Realtime Database is not in the US region, paste its '
                'URL from Firebase console → Realtime Database.',
                style: TextStyle(color: mutedText, fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: urlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Database URL (leave empty for default)',
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                    onPressed: saveUrl, child: const Text('Save URL')),
              ),
            ],
          ),
        ),
        const Divider(height: 30),
        const SectionTitle('Notification signals',
            subtitle: 'Android notifications converted to HapticLang by '
                'category (calls/alarms = high, messages = medium).'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: !listenerAvailable
                ? const [
                    Text('Not included in this download.'),
                    Text(
                      'Android blocks downloaded apps that ask for '
                      'notification access, so the public APK leaves this '
                      'feature out. It is available when the app is built '
                      'from the source code.',
                      style: TextStyle(color: mutedText, fontSize: 12),
                    ),
                  ]
                : [
                    Text(
                      notificationAccess == null
                          ? 'Notification access status unavailable.'
                          : notificationAccess!
                              ? 'Notification access is enabled.'
                              : 'Notification access is not enabled.',
                    ),
                    const Text(
                      'Only the app name and category are logged. Notification '
                      'text is never stored or uploaded.',
                      style: TextStyle(color: mutedText, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: openNotificationSettings,
                            icon: const Icon(Icons.notifications_active),
                            label: const Text('Settings'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: checkNotificationAccess,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Check'),
                          ),
                        ),
                      ],
                    ),
                  ],
          ),
        ),
      ],
    );
  }
}
