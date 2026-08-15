import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../providers/chat_provider.dart';

class StatusBarWidget extends StatelessWidget {
  const StatusBarWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<ChatProvider>(
      builder: (_, chat, __) {
        if (chat.connected) return const SizedBox.shrink();

        return Container(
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
              Expanded(
                child: Text(
                  'JARVIS server offline — start it with: python jarvis_grid_server.py',
                  style: const TextStyle(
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
        ).animate().fadeIn().slideY(begin: -0.5);
      },
    );
  }
}
