import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../models/chat_message.dart';
import 'message_bubble.dart';

class ChatList extends StatefulWidget {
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
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  // FIX: track how many messages were in the list last time we built.
  // Only the messages at indices >= _previousCount are new and should animate.
  int _previousCount = 0;

  @override
  void didUpdateWidget(ChatList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // After the build completes, record the new count.
    // We do it post-frame so the current build can read _previousCount first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _previousCount = widget.messages.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.messages.isEmpty) {
      _previousCount = 0;
      return const SizedBox.shrink();
    }

    // Capture the count at build time so it's stable within this frame.
    final animateFrom = _previousCount;

    return ListView.builder(
      controller: widget.scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: widget.messages.length,
      cacheExtent: 400,
      itemBuilder: (context, index) {
        final msg = widget.messages[index];
        final bubble = MessageBubble(
          message: msg,
          onSpeak: () => widget.onSpeak(msg.content),
          key: ValueKey(msg.id),
        );

        // FIX: only animate messages that are genuinely new (index >= animateFrom).
        // Old messages get no animation, preventing all bubbles from re-animating
        // on every ChatProvider rebuild.
        if (index >= animateFrom) {
          return bubble
              .animate(key: ValueKey('anim_${msg.id}'))
              .fadeIn(duration: 250.ms, curve: Curves.easeOut)
              .slideY(
                begin: 0.12,
                end: 0,
                duration: 280.ms,
                curve: Curves.easeOutQuart,
              );
        }
        return bubble;
      },
    );
  }
}
