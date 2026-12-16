import 'package:flutter/material.dart';
import 'package:m19_screen_share/m19_screen_share.dart';

/// Test software. Give it the values of a registered laptop:
///
///   flutter run -d windows --dart-define=SERIAL=... --dart-define=DEVICE_ID=...
const _serial = String.fromEnvironment('SERIAL');
const _deviceId = String.fromEnvironment('DEVICE_ID');
const _server = String.fromEnvironment('SERVER');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  M19ScreenShare.start(
    environment: M19Environment.dev,
    serial: _serial,
    deviceId: _deviceId,
    appVersion: '1.0.0',
    server: _server.isEmpty ? null : Uri.parse(_server),
  );
  runApp(const TestSoftware());
}

class TestSoftware extends StatefulWidget {
  const TestSoftware({super.key});

  @override
  State<TestSoftware> createState() => _TestSoftwareState();
}

class _TestSoftwareState extends State<TestSoftware> {
  int _count = 0;
  double _pressure = 2;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'M19 test software',
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0E6E6E)),
      builder: M19ScreenShare.builder,
      home: Scaffold(
        appBar: AppBar(title: const Text('M19 test software')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            ValueListenableBuilder(
              valueListenable: M19ScreenShare.status,
              builder: (_, status, __) => Text('Remote support: ${status.name}'),
            ),
            const SizedBox(height: 16),
            const TextField(decoration: InputDecoration(labelText: 'Sample name')),
            const SizedBox(height: 16),
            Text('Pressure: ${_pressure.toStringAsFixed(1)} bar'),
            Slider(value: _pressure, max: 10, onChanged: (v) => setState(() => _pressure = v)),
            FilledButton(onPressed: () => setState(() => _count++), child: Text('Start test ($_count)')),
            for (var i = 1; i <= 40; i++) ListTile(title: Text('Result $i')),
          ],
        ),
      ),
    );
  }
}
