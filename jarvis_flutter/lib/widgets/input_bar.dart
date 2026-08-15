import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class InputBar extends StatefulWidget {
  final void Function(String) onSubmit;
  final bool enabled;

  const InputBar({
    super.key,
    required this.onSubmit,
    this.enabled = true,
  });

  @override
  State<InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<InputBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    // Bug fix: trigger rebuild on focus change so border animates correctly
    _focus.addListener(() => setState(() {}));
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty || !widget.enabled) return;
    widget.onSubmit(text);
    _controller.clear();
    _focus.unfocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        color: AppTheme.bgElevated,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: _focus.hasFocus
              ? AppTheme.accentCyan.withOpacity(0.7)
              : AppTheme.borderGlow,
          width: _focus.hasFocus ? 1.5 : 1,
        ),
        boxShadow: _focus.hasFocus
            ? [
                BoxShadow(
                  color: AppTheme.accentCyan.withOpacity(0.10),
                  blurRadius: 16,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          const SizedBox(width: 16),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              enabled: widget.enabled,
              maxLines: 4,
              minLines: 1,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submit(),
              onTap: () => setState(() {}),
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                height: 1.4,
              ),
              decoration: InputDecoration(
                hintText: widget.enabled ? 'Ask JARVIS anything...' : 'Server offline',
                hintStyle: TextStyle(
                  color: widget.enabled ? AppTheme.textHint : AppTheme.textHint.withOpacity(0.5),
                  fontSize: 14,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                isDense: true,
              ),
            ),
          ),

          // Send button (when text exists)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _hasText && widget.enabled
                ? Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: _submit,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: AppTheme.primaryGradient,
                          ),
                          child: const Icon(
                            Icons.send_rounded,
                            color: Colors.black,
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox(width: 12),
          ),
        ],
      ),
    );
  }
}
