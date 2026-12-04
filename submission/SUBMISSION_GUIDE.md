# SNH'26 submission: HapticBridge (SNH-AD-02)

Deadline: **6 December 2026**. Form: https://snh.hiringspectov.com/submission/

## Files in this folder
| File | Use |
|---|---|
| `HapticBridge_SNH-AD-02.pptx` | Edit: fill in your name and project ID on slide 1, and the GitHub and video links on slide 12 |
| `HapticBridge_SNH-AD-02.pdf` | After editing, export again (File → Export → PDF), upload to Google Drive, set "Anyone with the link → Viewer" |
| `HapticBridge.apk` | Attach to the GitHub Release so judges can install it |

---

## Form answers (copy and paste, then edit in your own words)

**Problem Statement**
SNH-AD-02 HapticLang: Universal Haptic Communication Layer. Phones communicate through text, visuals and sound, and their vibration only says "something happened". People who cannot look at or hear their phone, such as deaf, blind and low-vision users or people in noisy and eyes-busy situations, need structured information they can understand through touch alone.

**Proposed Solution**
HapticBridge is a Flutter Android app built around HapticLang, a machine-readable haptic language. Each message is a fixed sequence of fields (event, urgency, direction, distance, confirmation) built from short and long pulses, with a text code such as HL1|NAV|DIR:L|URG:H|DST:N|CNF:1. An adaptive engine renders the same meaning differently for the phone's vibration hardware (detects amplitude control and emulates strength with pulse length), the environment (quiet, normal, noisy), urgency and the user's own profile (strength, speed, style, repeats), and slows down automatically while the user is still learning. The app decodes both the code and the raw vibration timing back to meaning, and measures human recognition with blind tests (accuracy = correct ÷ attempts × 100, saved on the phone). Real-life use: phone-to-phone messages through Firebase with SOS and "felt by" receipts, turn-by-turn map navigation felt at 120 m and 35 m before each turn, compass guidance, and notifications converted into HapticLang.

**Technologies Used**
Flutter 3.38 / Dart 3.10, Kotlin (Android native: vibrator capabilities, rotation-vector compass, notification listener), Firebase Realtime Database and Anonymous Authentication with custom security rules, SharedPreferences, vibration, geolocator, flutter_map with OpenStreetMap tiles, Nominatim place search, OSRM routing. Development tools: VS Code, Android Studio, Claude Code (AI coding assistant).

---

## Demo video script (about 4 min 30 s, limit is 5 min)

Record the phone screen with the built-in screen recorder, and film the "hand" shots with a second phone. Speak in your own words; don't read word for word.

| Time | Show | Say (roughly) |
|---|---|---|
| 0:00-0:15 | **Your face** | "Hi, I'm ___. This is HapticBridge, my solution for SNH-AD-02, HapticLang." |
| 0:15-0:40 | Home screen | "Phones vibrate, but a buzz has no meaning. HapticLang turns information into a tactile sentence anyone can learn." |
| 0:40-1:20 | Create → Navigation, Left, Near, High, confirm → Play. **Hand shot** of the phone vibrating | "Event, urgency, direction, distance, confirm. Here's the code it makes, and the decoder turns it back into the same meaning." |
| 1:20-1:50 | Lab → Adaptive: play the same signal Quiet, then Noisy | "Same meaning, different situation: in a noisy place it's longer and repeats." |
| 1:50-2:15 | Lab → Device, then Profile: change strength and speed | "My phone has no amplitude control, so the app makes strength by pulse length. Every user can tune their own feel, and it's saved." |
| 2:15-2:55 | Lab → Recognise: **eyes closed, hand shot**, answer 2 questions, then Insights | "I feel it without looking and answer. Accuracy is just correct divided by attempts, from real answers only." |
| 2:55-3:40 | **Two phones**: connect to the same room, send SOS. **Hand shot** of phone B vibrating, then "Felt by 1 phone" on A | "Phone B plays it with its own settings and sends back a receipt." |
| 3:40-4:15 | Map: search a place, Walk, Start; show the turn panel; Steps → feel a cue | "For navigation, every turn is felt twice, at 120 and 35 metres." |
| 4:15-4:30 | **Your face** | "HapticLang works on any Android phone today and could run on watches or glasses tomorrow. Thank you." |

Upload the video to Google Drive or YouTube (Unlisted) and check that the link opens in a private browser window.

---

## Checklist before you submit
- [ ] Slide 1: your name and project ID; slide 12: GitHub and video links → re-export PDF
- [ ] PDF uploaded to Drive, sharing = Anyone with the link (Viewer)
- [ ] GitHub repo public, README visible, APK attached as a Release
- [ ] Video under 5 minutes, link opens without signing in
- [ ] Two-phone test done once before recording
- [ ] Read `lib/haptics/haptic_lang.dart` and `lib/haptics/haptic_engine.dart` so you can explain them in the interview
