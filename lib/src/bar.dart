import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'models.dart';

/// "M19 Lab is connected", with Stop. Always on top of the software while the
/// office is connected. It can be moved aside.
class M19RemoteSupportBar extends StatefulWidget {
  const M19RemoteSupportBar({super.key, required this.session, required this.onStop, required this.child});

  final ValueListenable<M19RemoteSession?> session;
  final VoidCallback onStop;
  final Widget child;

  @override
  State<M19RemoteSupportBar> createState() => _M19RemoteSupportBarState();
}

class _M19RemoteSupportBarState extends State<M19RemoteSupportBar> {
  /// -1 is the left edge, 1 the right edge.
  double _place = 0;

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        // Always the same place in the tree: the software keeps its state.
        widget.child,
        ValueListenableBuilder(
          valueListenable: widget.session,
          builder: (context, session, _) => session == null ? const SizedBox.shrink() : _bar(context, session),
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, M19RemoteSession session) {
    final what = session.mode == M19RemoteMode.full ? 'whole laptop' : 'this software only';
    final name = session.adminName.isEmpty ? '' : ': ${session.adminName}';
    return LayoutBuilder(
      builder: (_, space) => Align(
        alignment: Alignment(_place, -1),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Builder(
            builder: (bar) => GestureDetector(
              onHorizontalDragUpdate: (d) {
                // The room left and right of the bar: so it stays under the mouse.
                final room = space.maxWidth - 16 - bar.size!.width;
                if (room > 0) setState(() => _place = (_place + d.delta.dx * 2 / room).clamp(-1, 1));
              },
              child: Material(
                color: const Color(0xFF7A1F1F),
                elevation: 6,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.screen_share_outlined, color: Colors.white, size: 18),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          'M19 Lab is connected$name ($what)',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        onPressed: widget.onStop,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF7A1F1F),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Stop'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
