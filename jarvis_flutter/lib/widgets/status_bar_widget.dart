import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';

class StatusBarWidget extends StatefulWidget {
  const StatusBarWidget({super.key});

  @override
  State<StatusBarWidget> createState() => _StatusBarWidgetState();
}

class _StatusBarWidgetState extends State<StatusBarWidget> {
  // FIX: track previous connection state so we only animate on actual state changes,
  // not on every notifyListeners() from ChatProvider (which fires very frequently).
  bool? _previouslyConnected;

  @override
  Widget build(BuildContext context) {
    return Consumer<ChatProvider>(
      builder: (_, chat, __) {
        final connected = chat.connected;

        // Only update the previous state when the connection status actually changes.
        final bool stateChanged = _previouslyConnected != connected;
        if (stateChanged) {
          // Schedule state update after build to avoid setState during build
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _previouslyConnected = connected);
          });
        }

        // FIX: use AnimatedSwitcher instead of .animate() so the appear/disappear
        // animation only plays when the widget actually enters/leaves, not on every rebuild.
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.5),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: connected
              ? const SizedBox.shrink(key: ValueKey('connected'))
              : _buildOfflineBanner(chat),
        );
      },
    );
  }

  Widget _buildOfflineBanner(ChatProvider chat) {
    return Container(
      key: const ValueKey('offline'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.redAccent.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.redAccent.withOpacity(0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off, color: Colors.redAccent, size: 14),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'JARVIS server offline — start it with: python jarvis_grid_server.py',
              style: TextStyle(
                color: Colors.redAccent,
                fontSize: 11,
              ),
            ),
          ),
          GestureDetector(
            onTap: () => chat.refreshStatus(),
            child: const Icon(Icons.refresh, color: Colors.redAccent, size: 16),
          ),
        ],
      ),
    );
  }
}
