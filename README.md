# HapticBridge – HapticLang: Universal Haptic Communication Layer

SpectoV Hackathon · Track 3 App Development · Challenge **SNH-AD-02**

HapticBridge converts structured information (direction, urgency, distance,
confirmation…) into standardised, personalised vibration sequences, and lets
people learn, decode and measure how well they recognise them.

---

## 1. Run it (step by step)

1. Open this folder (`HapticBridge_Updated`) in Android Studio or VS Code.
2. Add your own Firebase file as `android/app/google-services.json` (it is kept out of Git on purpose; download it from Firebase console → Project settings → Your apps)
   (package name `com.example.haptic_bridge`).
3. In a terminal inside this folder:
   ```
   flutter clean
   flutter pub get
   flutter analyze        # should print: No issues found!
   flutter test           # should print: All tests passed!
   flutter run            # with an Android phone connected (USB debugging on)
   ```
4. Do the Firebase console steps in section 4 (only needed for Phone-to-Phone).

Requirements: Flutter 3.38 / Dart 3.10 (what this project was built with),
Android phone with Android 7.0+.

---

## 2. Project structure

```
lib/
  main.dart                    App start, theme, 5-tab MainScreen, notification handler
  theme.dart                   Purple/dark colours and theme
  navigation_page.dart         Map + road-route navigation (OSRM), HapticLang cues
  haptics/
    haptic_models.dart         Events, urgency, direction, distance, environment, style,
                               Pulse/HapticPattern, RenderedHaptic, DeviceCapabilities
    haptic_profile.dart        User personalisation profile (+ Normal/Gentle/Strong/Quick presets)
    haptic_lang.dart           HapticLang: text codec, semantic codec, vibration decoders
    haptic_engine.dart         AdaptiveHapticEngine (adaptation) + HapticEngine (motor access)
    pattern_library.dart       12 named, distinguishable patterns
  data/
    local_store.dart           SharedPreferences (settings, history, stats)
    stats.dart                 Recognition / quiz statistics (accuracy formula)
    cloud_service.dart         Firebase anonymous sign-in + Realtime Database
  state/app_state.dart         Shared state; every screen updates live
  widgets/                     Shared cards, stat grid, pattern timeline, live pulse icon
  pages/
    home_page.dart  create_page.dart  learn_page.dart  insights_page.dart
    lab_page.dart   lab/{adaptive,profile,recognition,connect,gps,device}_section.dart
android/app/src/main/kotlin/com/example/haptic_bridge/
  MainActivity.kt                    MethodChannels: notifications + haptic capability probe
  HapticNotificationListener.kt      Android notification → Flutter
database.rules.json                  Firebase Realtime Database security rules
test/haptic_lang_test.dart           19 unit tests (encoding, adaptation, decoding, accuracy)
test/widget_test.dart                4 UI tests on a 360×690 screen
```

---

## 3. HapticLang specification

### Symbols and timing
`•` short pulse (1 unit) · `▬` long pulse (2.5–3.5 units, by style)
Gap inside a field: 1 unit · between fields: 6 units · between repetitions: 10 units.
Base unit = 110 ms, then adapted (section 5).

### Semantic message = up to 5 fields, always in this order

| Field | Values (symbols) |
|---|---|
| 1. Event | Navigation `▬` · Notification `•` · Message `••` · Warning `▬•` · Success `•▬` |
| 2. Urgency | Low `•` · Medium `••` · High `•••` · Emergency `•••••` (rapid) |
| 3. Direction *(navigation)* | Left `••` · Right `•••` · Forward `▬` · U-turn `▬▬▬` · Arrived `▬▬` |
| 4. Distance *(navigation, not arrived)* | Three taps; **tempo** = distance: Far (slow, >300 m) · Medium (60–300 m) · Near (rapid, <60 m) |
| 5. Confirm *(optional)* | `••` quick double tap |

Machine-readable code: `HL1|NAV|DIR:L|URG:H|DST:N|CNF:1`
= Navigation, turn left, high urgency, near, confirmed (the challenge example).

### Text mode (original format, kept)
Letter = alphabet position in 5 bits (`A = 00001`), digit = `D0`–`D9`,
other = `X` + hex, space = `/`. Played as long = 1, short = 0; digits play
long-short then 4 bits.

### Decoding
* `HapticLang.decodeSemantic(code)` / `HapticLang.decode(code)`: code → meaning.
* `HapticLang.decodeSemanticPattern(timings)` / `decodeTextPattern(timings)`:
  **raw vibration timings → meaning**, without knowing the user's profile,
  environment or phone (it only uses relative timing). The unit test checks
  more than 10,000 combinations decode correctly.
* People decode by touch: Learn lessons + Lab → Recognise (measured).

---

## 4. Firebase setup and security

### Console steps
1. Firebase console → **Authentication → Sign-in method → Anonymous → Enable**.
2. **Realtime Database → Create database** (any region).
3. **Realtime Database → Rules**: paste the contents of `database.rules.json`
   → **Publish**.
4. If your database is **not** in `us-central1`, copy its URL
   (e.g. `https://xxx-default-rtdb.asia-southeast1.firebasedatabase.app`) and
   paste it in the app: **Lab → Connect → Database settings → Save URL**.
   (Your `google-services.json` has no `firebase_url`, so the app otherwise uses
   the default US URL.)

### Database structure
```
rooms/{ROOM_ID}/messages/{pushId}
    senderId:  auth uid of the sender
    code:      "HL1|NAV|DIR:L|URG:H|DST:N|CNF:1"
    text:      optional text (≤ 200 chars)
    type:      "Normal" | "Important" | "Priority"   (for the older app version)
    timestamp: server time
rooms/{ROOM_ID}/presence/{uid}   { online: true, since: server time }  (removed on disconnect)
devices/{uid}/history/{pushId}   { activity, timestamp }
devices/{uid}/stats              { total_plays, updated }
devices/{uid}/learning           { recognition_attempts, recognition_correct, quiz_attempts, quiz_correct, updated }
```

### What the rules guarantee
* Nothing is readable/writable without sign-in; everything else is denied by default.
* A message can only be created (never edited/deleted) and its `senderId`
  must equal the writer's uid → no impersonation.
* Message fields, sizes and the HapticLang code format are validated; unknown
  fields are rejected.
* Each phone can only write its own presence entry and its own `devices/{uid}` data.
* Notification titles/text are never uploaded.

Remaining risk to be aware of: anyone who installs the app gets an anonymous
account and can join a room if they know its ID. Use an unguessable room ID
for demos. For production, add App Check and real accounts.

### How phone-to-phone works
* Joining a room listens only to messages with `timestamp ≥ join time`, so old
  history is never downloaded or replayed.
* Own messages are skipped (`senderId == my uid`), plus a `seen` key set.
* `.info/connected` drives the connection status; presence shows how many
  other phones are in the room.
* The receiver plays the code with **its own** profile, environment and hardware.
* **Delivery receipts:** the receiver writes `rooms/{ROOM}/acks/{msgId}/{uid}`;
  the sender's bubble changes from "Sent" to "Felt by N phone(s)".
* **Quick messages:** On my way, Come here, I am OK, SOS (emergency urgency).
* **Emergency room:** the room is set up once; the app remembers it and rejoins
  it automatically when opened (until you tap Disconnect). Home has a red
  **Hold for SOS** button that sends SOS to that room with one long press.
* **Late joiners:** a phone that joins sees the last 10 minutes of messages
  (shown, not re-vibrated) and sends receipts for them.
* **Private rooms:** the dice button creates a random code (e.g. `HB-7KQ2MX`),
  the copy button shares it.

---

## 5. How each challenge requirement is implemented

| Requirement | Where | How |
|---|---|---|
| Semantic-to-haptic conversion | Create → Semantic message | `SemanticMessage` → `HapticLang.semanticPattern` → `AdaptiveHapticEngine.render` → motor |
| Multiple haptic patterns | Home quick test, Learn §1 | 12 named patterns (`pattern_library.dart`) with distinct rhythms; unit test checks they are all different |
| Device capability adaptation | Lab → Device | `Vibration.hasVibrator/hasAmplitudeControl` + native probe (API level, vibrator count, haptic primitives, frequency control). Amplitude used only when supported; otherwise intensity is emulated with pulse length and pulses are ≥ 60 ms; no motor → visual playback |
| Duration / intensity / frequency / repetition | Engine | Duration: unit length. Intensity: amplitude 1–255 (or emulated). Frequency: **rhythm** frequency (tempo, count); hardware frequency control is not available through the plugin, which the app states. Repetition: urgency + environment + profile |
| User personalisation & learning profile | Lab → Profile | Strength, speed, extra repeats, style (dash ratio), presets; saved in SharedPreferences. **Learning assist** slows patterns 10–25% while recent accuracy is low and speeds them up 10% at ≥ 90% |
| Environmental conditions | Lab → Adaptive | Quiet ×0.9 length, ×0.6 intensity · Normal ×1.0, ×0.85 · Noisy ×1.3, ×1.0, +1 repeat; side-by-side comparison |
| Urgency | Everywhere | Low/Medium/High/Emergency change field symbols, intensity, speed and repeats (1/1/2/3) |
| Haptic feedback decoding | Create, Learn | Code decoder, vibration-timing decoder ("machine check"), lessons, letter grid |
| Measurable recognition accuracy | Lab → Recognise, Insights | Blind multiple-choice tests (pattern, direction, urgency, distance); every answer + response time stored; accuracy = correct / attempts × 100; per-type and per-signal accuracy; learning curve |
| Phone-to-phone | Lab → Connect | Section 4 |
| GPS | Lab → GPS, map screen | Permission flow, lat/long display, distance + bearing, left/right/forward from GPS course while walking **or the phone's compass while standing still** (native rotation-vector sensor via EventChannel), arrival cue |
| Map navigation | Lab → GPS → Open map | Live location dot with accuracy circle and heading arrow, place search (Nominatim), tap/long-press to drop a destination, walk/drive routing (OSRM/FOSSGIS), distance + time + arrival clock measured along the route, turn-by-turn panel, automatic re-routing, haptic cue at 120 m and 35 m before each turn (300/70 m driving), step list with "feel this cue", dark/light map |
| Professional finish | Launcher, first launch | Original adaptive app icon (phone + HapticLang pulses + haptic waves), branded splash screen (Android 12+ native splash), 3-slide introduction (replay from Home) |

Honest limits:
* The phone cannot *sense* vibrations; "decoding" a vibration reads the timing
  sequence sent to the motor. Human decoding is measured by the recognition test.
* Standing still, direction comes from the compass: hold the phone flat with
  the top pointing ahead. Compass accuracy drops near metal or magnets.
* The map screen uses free public OpenStreetMap services (tiles, Nominatim
  search, OSRM/FOSSGIS routing). They are rate-limited and meant for
  prototypes; a production app would use its own or a paid provider.

---

## 6. Android permissions and configuration

`android/app/src/main/AndroidManifest.xml` must contain:
* `INTERNET` (Firebase, map, routing)
* `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION` (requested at runtime)
* `VIBRATE`
* `<uses-feature android:name="android.hardware.location.gps" android:required="false"/>`
* The `<service android:name=".HapticNotificationListener" …>` block with the
  `BIND_NOTIFICATION_LISTENER_SERVICE` permission (for notification signals;
  the user enables it in Lab → Connect → Settings).

Gradle: `com.google.gms.google-services` plugin (already in
`android/settings.gradle.kts` and `android/app/build.gradle.kts`).

---

## 7. Testing checklist

**Automated (run on a PC, already passing):** `flutter analyze` (no issues),
`flutter test` (25 tests): text/semantic encode–decode, decoding vibrations
after >10,000 adaptation combinations, adaptation rules, waveform validity,
accuracy formula, stats persistence, all 5 tabs + 6 Lab sections on a 360×690
screen without overflow, recognition answer saved, quiz answer saved,
first-launch introduction, Create decoder check.
`flutter build apk --debug` builds successfully.

**Needs a physical phone (cannot be tested on a PC):**

| # | Test | Expected |
|---|---|---|
| 1 | Home → tap each quick pattern | Each feels different; top-bar icon flashes in rhythm |
| 2 | Lab → Device | Real model, API level, amplitude yes/no; intensity sweep feels stronger (or longer) |
| 3 | Phone without vibrator / emulator | Home shows "No vibration motor"; patterns shown visually; no crash |
| 4 | Create → Semantic → Play, then "Decode this vibration" | Vibration plays; green "Decoded from the vibration timings alone" |
| 5 | Create → Text → HELLO → Encode → Play → Decode | Code `01000 00101 01100 01100 01111`; decoded HELLO |
| 6 | Lab → Adaptive → play Quiet vs Noisy | Noisy is clearly longer/stronger and repeats |
| 7 | Lab → Profile → change strength/speed/style, restart app | Settings restored after restart |
| 8 | Lab → Recognise → answer 10 | Counters update; Insights shows same numbers and the formula |
| 9 | Close and reopen app → Insights | Plays, attempts, accuracy unchanged (persisted) |
| 10 | Learn → quiz to the end | Correct/incorrect feedback; quiz attempts in Insights |
| 11 | Two phones → Lab → Connect, same room ID | Both "Connected", "Other phones in room: 1" |
| 12 | Phone A sends Navigation/Left/High | Phone B vibrates and shows text + "Felt as"; phone A does **not** vibrate |
| 13 | Turn Wi-Fi off on B | Status "Connection lost – reconnecting"; back on → Connected |
| 14 | Anonymous auth disabled | Clear message telling you to enable it |
| 15 | Lab → GPS → Locate me (deny, then allow permission) | Denial message; then lat/long shown |
| 16 | Save spot, walk ~50 m away, Start Guidance, walk | Distance updates; after a few metres left/right/forward cue; arrival = arrived + confirm |
| 17 | Map screen: search a place, pick it, Start | Route drawn with time/distance/arrival; turn panel counts down; Stop returns to the route view |
| 18 | Lab → Connect → enable notification access, send yourself a message | Message-style vibration + snackbar |
| 19 | Rotate phone / large font size | No yellow-black overflow stripes |

---

## 8. Hackathon demo script (≈ 5 minutes)

1. **Problem (20 s)** – "Phones talk through text, visuals and sound. Touch can
   carry structured information. HapticLang is a language for it."
2. **Semantic → haptic (60 s)** – Create: Navigation · Left · Near · High ·
   Confirm. Show code `HL1|NAV|DIR:L|URG:H|DST:N|CNF:1`, field breakdown,
   timeline. Play it (hand the phone to a judge). Tap **Decode this vibration** →
   green check: meaning recovered from timings alone.
3. **Adaptation (45 s)** – Lab → Adaptive: same signal Quiet vs Noisy; switch
   urgency to Emergency. Lab → Device: show this phone's capabilities and that
   intensity is emulated when amplitude control is missing.
4. **Personalisation (30 s)** – Lab → Profile: switch Gentle → Strong, play
   "Play with my profile". Mention learning assist.
5. **Recognition accuracy (60 s)** – Lab → Recognise → Direction. Judge feels
   3–5 signals and answers. Open **Insights**: accuracy formula with real
   numbers, per-type bars, learning curve.
6. **Phone-to-phone (45 s)** – Two phones in the same room. Send
   Warning/Emergency from A; B vibrates and shows the meaning. Point out B plays
   it with *its own* profile.
7. **Close (20 s)** – Learn tab (lessons, letter codes, quiz), GPS guidance
   (turn on the spot: the compass makes the phone say left/right/forward),
   tests: "25 automated tests, 10,000+ decode combinations verified."

Prepare: both phones charged, same Wi-Fi/hotspot, Firebase steps done, a few
recognition answers already recorded, volume of vibration at maximum in
Android settings (some phones have a "vibration intensity" setting).

---

## 9. Third-party services, libraries and tools (disclosure)

| What | Used for |
|---|---|
| Flutter / Dart | App framework |
| Firebase Realtime Database + Anonymous Auth | Phone-to-phone rooms, receipts, synced stats |
| `vibration`, `geolocator`, `shared_preferences`, `http` | Motor control, GPS, local storage, web requests |
| `flutter_map` + OpenStreetMap tiles | Map display (© OpenStreetMap contributors) |
| Nominatim (OpenStreetMap) | Place search and dropped-pin names |
| OSRM (FOSSGIS servers, OSRM demo server) | Walking and driving routes |
| Android SDK (Kotlin) | Vibrator capabilities, compass sensor, notification listener |
| Development tools | VS Code, Android Studio, Claude Code (AI coding assistant) |

The HapticLang grammar, the adaptive engine, the decoders and the accuracy
measurement are this project's own design. No datasets or ML models are used.

## 10. Public APK vs source build

Google Play Protect blocks installing downloaded APKs that request notification
access. The APK on the Releases page is therefore built with
`HB_PUBLIC_BUILD=1 flutter build apk --release`, which uses
`android/app/src/public/AndroidManifest.xml` (no notification listener). Every
other feature is the same. A normal `flutter run` / `flutter build apk` keeps
the notification feature.

