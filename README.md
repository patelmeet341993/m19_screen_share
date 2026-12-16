# m19_screen_share

Remote support for M19 machine software on **Windows**. The M19 office opens
the machine in the admin panel and presses **Connect**. This package shares the
screen and takes mouse and keyboard.

- **Software only:** the office sees and controls only your software.
- **Whole laptop:** the office sees and controls everything.

Your software needs three small changes. Nothing else changes in it. To let
Claude or a developer do it, copy [ADD_TO_SOFTWARE.md](ADD_TO_SOFTWARE.md) into
that project.

## 1. Add the package

`pubspec.yaml`:

```yaml
dependencies:
  m19_screen_share:
    git:
      url: https://github.com/patelmeet341993/m19_screen_share.git
      ref: remote-support-2026-12-16 # until version 1.0.0 is released
```

Needs Flutter 3.27 or newer, and Windows 10 or 11 (64 bit). The first Windows
build downloads the video library (libwebrtc), so it needs internet once.

## 2. Start it

Call it once, when the software knows its serial number and device ID. Both
must be **the same as in the PoreSense device registration**, and that laptop
must be active there.

```dart
import 'package:m19_screen_share/m19_screen_share.dart';

M19ScreenShare.start(
  environment: M19Environment.prod, // M19Environment.dev for tests
  serial: 'SERIAL-NUMBER',
  deviceId: deviceId,
  deviceName: 'Lab PC',   // optional
  appVersion: '2.1.0',    // optional
);
```

It waits in the background and connects again by itself when the internet comes
back. Without internet your software works as before. Call it again after the
user registers the laptop or changes the serial number.

**Do not use a secret as the device ID.** It is sent to the server. If your
software also uses an ID for encryption, pass another one. Use the device ID of
the PoreSense registration.

## 3. Show the bar

While the office is connected, a red bar shows who it is, with a **Stop**
button. Add one line to your app:

```dart
MaterialApp(
  builder: M19ScreenShare.builder,
  home: ...,
)
```

Do you already have a `builder`? Put it inside:

```dart
builder: (context, child) => M19ScreenShare.builder(context, yourBuilder(context, child)),
```

## Mark entries in your own audit log

What the office clicks looks like the signed-in operator. `session` is not null
while the office is connected:

```dart
final office = M19ScreenShare.session.value;
if (office != null) {
  // Add to your entry: "by M19 support: ${office.adminName}", session ${office.id}
}
```

`M19ScreenShare.session` and `M19ScreenShare.status` also tell you about every
change (`ValueListenable`).

## Good to know

- **The software must be open.** When it is closed or crashed, the office
  cannot connect.
- **Software only** shows the main window. Windows dialogs, for example "Open
  file", are separate windows: use Whole laptop for them.
- **Administrator windows** do not accept the mouse or keyboard of a normal
  program. That is a rule of Windows. If the office needs them, the software
  itself must run as administrator.
- **Locked Windows:** nobody can see or control the lock screen.
- **Several screens:** Whole laptop shows the main screen.
- On other systems (macOS, Android, …) all calls do nothing, so shared code
  still builds.

## Safety

- This repository holds no password and no key. The server address is public.
- The server lets in only laptops with an active registration, and only admins
  with a valid sign-in. Every session is logged there.
- Picture, mouse and keyboard are encrypted between the laptop and the office.
- In "Software only", this package checks every click and key again on the
  laptop: they work only while the software is in front, and never in another
  program.

## Try it

```powershell
cd example
flutter run -d windows --dart-define=SERIAL=<serial> --dart-define=DEVICE_ID=<device id>
```

`flutter test` runs the tests that need no Windows. On Windows,
`flutter test integration_test -d windows` inside `example` also moves the real
mouse and shares the real screen.
