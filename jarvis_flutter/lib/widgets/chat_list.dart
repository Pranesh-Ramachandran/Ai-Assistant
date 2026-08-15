import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../models/chat_message.dart';
import 'message_bubble.dart';

class ChatList extends StatelessWidget {
  final List<ChatMessage> messages;
  final ScrollController scrollController;
  final void Function(String) onSpeak;

  const ChatList({
    super.key,
    required this.messages,
    required this.scrollController,
    required this.onSpeak,
  });

  @override
  Widget build(BuildContext context) {
    if (messages.isEmpty) {
      return const SizedBox.shrink();
    }

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: messages.length,
      cacheExtent: 400,
      itemBuilder: (context, index) {
        final msg = messages[index];
        return MessageBubble(
          message: msg,
          onSpeak: () => onSpeak(msg.content),
          key: ValueKey(msg.id),
        )
            .animate(key: ValueKey('anim_${msg.id}'))
            .fadeIn(duration: 250.ms, curve: Curves.easeOut)
            .slideY(
              begin: 0.12,
              end: 0,
              duration: 280.ms,
              curve: Curves.easeOutQuart,
            );
      },
    );
  }
}
