# Add M19 remote support to this software

Copy this file into the project of the machine software. It is written so that
a developer or Claude can follow it without any other information.

> **For Claude:** add M19 remote support to this Flutter Windows software by
> following this file. Make only the changes described here. Do not change the
> design, the data, the login or any other behaviour. If a step does not fit
> this project, stop and ask.

## What it does

The M19 office opens the machine in the admin panel and presses **Connect**.
The office then sees this software, or the whole laptop, and can use mouse and
keyboard. While the office is connected, a red bar shows its name and a
**Stop** button. Without internet, this software works as before.

## What changes in this software

1. One package in `pubspec.yaml`
2. One call, `M19ScreenShare.start(...)`
3. One line in `MaterialApp`, for the red bar
4. Only if it has an audit log: mark entries made by the office

## Step 1: the package

In `pubspec.yaml`, under `dependencies:`:

```yaml
  m19_screen_share:
    git:
      url: https://github.com/patelmeet341993/m19_screen_share.git
      ref: v1.0.0 # a fixed version, so an update never surprises you
```

Then run `flutter pub get`. It needs Flutter 3.27 or newer. If packages do not
fit together, stop and report the message. Do not raise other versions without
asking.

## Step 2: start it

Find where this software knows both values:

- **serial number** of the machine
- **device ID** of this laptop

They must be exactly the values that this software sends to the PoreSense API
when it registers the device (`register-device`, `validate-device`, or the
headers `x-machine-serial` and `x-device-id`). Search the project for
`deviceId`, `machineSerial`, `x-device-id`.

Call this once after the start of the software, when both are known, and again
after a new registration or a changed serial number. Calling it twice with the
same values does nothing.

```dart
import 'package:m19_screen_share/m19_screen_share.dart';

M19ScreenShare.start(
  environment: M19Environment.prod, // M19Environment.dev in the dev build
  serial: serialNumber,
  deviceId: deviceId,
  deviceName: deviceName, // optional, shown to the office
  appVersion: appVersion, // optional
);
```

- Use the same environment (dev or prod) as the PoreSense API of this build.
- It returns at once and never throws for a missing connection. Do not `await`
  it, and do not block the start of the software.
- **Never pass an ID that this software also uses for encryption.** The device
  ID is sent to the server. If the registered device ID is such a value, stop
  and ask.

## Step 3: the red bar

In `MaterialApp` (or `MaterialApp.router`, `GetMaterialApp`, `FluentApp`):

```dart
builder: M19ScreenShare.builder,
```

If there is already a `builder`, keep it inside:

```dart
builder: (context, child) =>
    M19ScreenShare.builder(context, existingBuilder(context, child)),
```

Do not leave this step out: people at the machine must see when the office is
connected, and must be able to stop it.

## Step 4: audit log, only if this software has one

What the office does looks like the signed-in operator. Where an audit entry is
written, add who it really was:

```dart
final office = M19ScreenShare.session.value;
// not null: the M19 office is connected now
final note = office == null
    ? null
    : 'M19 support: ${office.adminName} (session ${office.id})';
```

Add it as an extra field or text. Do not change how existing entries are read.

## Step 5: the installer

The package adds files to the Windows build, for example `libwebrtc.dll` and
`flutter_webrtc_plugin.dll`. If the installer takes the whole `Release` folder,
nothing changes. If it names every file (Inno Setup, MSIX, …), add the new
ones.

## Check

- [ ] `flutter analyze` shows no new problems, and the tests pass
- [ ] `flutter build windows` works (the first build needs internet)
- [ ] The software starts and works normally **without** internet
- [ ] The laptop is registered and active for this machine in the admin panel
- [ ] Admin panel, machine page: the laptop shows **Online**
- [ ] **Connect** shows this software, mouse and keyboard work, the red bar is
      visible, and **Stop** ends the connection

## Test first in dev, then give it to clients

1. Build with `M19Environment.dev`, register the laptop in the **dev** admin
   panel, and try Connect there.
2. For clients, build with `M19Environment.prod`. The laptop must be registered
   in the **prod** admin panel. If this software already has a dev and a prod
   build, connect the value to that.

## Update the package later

Change `ref:` in `pubspec.yaml` to the new version and run `flutter pub get`.
Versions: https://github.com/patelmeet341993/m19_screen_share/tags

## If the laptop stays offline

`M19ScreenShare.status` (a `ValueListenable`) says why:

| Status | Meaning |
|---|---|
| `off` | `start` was not called, the serial number or device ID is empty or has unusual characters, or this is not Windows |
| `connecting` | No internet, or a firewall blocks `wss://m19lab.cloud` |
| `refused` | This serial number and device ID are not registered, or the laptop was deactivated. Also check dev or prod |
| `online` | All good. The office can connect |

## Limits

- The software must be open. When it is closed, the office cannot connect.
- "Software only" shows the main window. Windows dialogs such as "Open file"
  need "Whole laptop".
- Windows administrator prompts and the lock screen cannot be controlled.
