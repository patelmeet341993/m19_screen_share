/// What the office sees and controls.
enum M19RemoteMode {
  /// Only the window of this software.
  software,

  /// The whole laptop.
  full;

  static M19RemoteMode? parse(Object? name) => switch (name) {
        'software' => software,
        'full' => full,
        _ => null,
      };
}

/// The office is connected now. Use it to mark entries of your own audit log
/// as done by M19 support.
class M19RemoteSession {
  const M19RemoteSession({
    required this.id,
    required this.adminName,
    required this.mode,
    required this.startedAt,
  });

  /// The same id as in `remoteSessions` of the admin panel.
  final String id;
  final String adminName;
  final M19RemoteMode mode;
  final DateTime startedAt;

  M19RemoteSession withMode(M19RemoteMode mode) =>
      M19RemoteSession(id: id, adminName: adminName, mode: mode, startedAt: startedAt);
}

enum M19RemoteStatus {
  /// Not started, or this computer does not run Windows.
  off,

  /// No internet, or the server does not answer. It tries again by itself.
  connecting,

  /// The office can connect.
  online,

  /// This laptop is not registered for this machine, or it was deactivated in
  /// the admin panel. It tries again every few minutes.
  refused,
}
