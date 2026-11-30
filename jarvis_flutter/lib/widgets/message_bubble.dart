import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/chat_message.dart';
import '../theme/app_theme.dart';

class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final VoidCallback? onSpeak;

  const MessageBubble({
    super.key,
    required this.message,
    this.onSpeak,
  });

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) _buildAvatar(),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                _buildBubble(context, isUser),
                const SizedBox(height: 4),
                _buildMeta(context, isUser),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isUser) _buildUserAvatar(),
        ],
      ),
    );
  }

  Widget _buildAvatar() {
    return Container(
      width: 28,
      height: 28,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: AppTheme.primaryGradient,
      ),
      child: const Icon(Icons.auto_awesome, size: 14, color: Colors.black),
    );
  }

  Widget _buildUserAvatar() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.bgElevated,
        border: Border.all(color: AppTheme.borderGlow, width: 1),
      ),
      child: const Icon(Icons.person, size: 14, color: AppTheme.accentBlue),
    );
  }

  Widget _buildBubble(BuildContext context, bool isUser) {
    return GestureDetector(
      onLongPress: () => _showMessageOptions(context),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.72,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isUser ? AppTheme.userBubble : AppTheme.jarvisBubble,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isUser ? 18 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 18),
          ),
          border: Border.all(
            color: isUser
                ? AppTheme.accentBlue.withOpacity(0.3)
                : AppTheme.accentCyan.withOpacity(0.15),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: (isUser ? AppTheme.accentBlue : AppTheme.accentCyan)
                  .withOpacity(0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (message.hasDocument) ...[
              _buildDocumentCard(message.documentName!, message.documentSize),
              if (message.content.isNotEmpty) const SizedBox(height: 8),
            ],
            if (isUser)
              Text(
                message.content,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 15,
                  height: 1.5,
                ),
              )
            else ...[
              MarkdownBody(
                data: message.content,
                styleSheet: _markdownStyle(context),
                selectable: true,
                onTapLink: (text, href, title) async {
                  if (href != null && href.isNotEmpty) {
                    final uri = Uri.tryParse(href);
                    if (uri != null) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  }
                },
              ),
              if (_extractFormUrl(message.content) != null) ...[
                const SizedBox(height: 10),
                _buildFormActionButton(context, _extractFormUrl(message.content)!),
              ],
            ],
          ],
        ),
      ),
    );
  }

  String? _extractFormUrl(String text) {
    final match = RegExp(r'https?://docs\.google\.com/forms/[^\s\)\>]+').firstMatch(text);
    return match?.group(0);
  }

  Widget _buildFormActionButton(BuildContext context, String url) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: () async {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.accentCyan.withOpacity(0.18),
          foregroundColor: AppTheme.accentCyan,
          side: const BorderSide(color: AppTheme.accentCyan, width: 1.2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        ),
        icon: const Icon(Icons.open_in_browser_rounded, size: 18),
        label: const Text(
          'Open Pre-filled Form in Browser',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
    );
  }

  Widget _buildDocumentCard(String filename, int? sizeBytes) {
    final ext = filename.split('.').last.toLowerCase();
    IconData icon;
    Color iconColor;

    switch (ext) {
      case 'pdf':
        icon = Icons.picture_as_pdf_rounded;
        iconColor = const Color(0xFFF43F5E);
        break;
      case 'dart':
      case 'py':
      case 'json':
      case 'js':
      case 'html':
      case 'css':
        icon = Icons.code_rounded;
        iconColor = const Color(0xFFF59E0B);
        break;
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'webp':
        icon = Icons.image_rounded;
        iconColor = const Color(0xFF10B981);
        break;
      default:
        icon = Icons.description_rounded;
        iconColor = AppTheme.accentCyan;
    }

    String sizeLabel = '';
    if (sizeBytes != null && sizeBytes > 0) {
      if (sizeBytes < 1024) {
        sizeLabel = '$sizeBytes B';
      } else if (sizeBytes < 1024 * 1024) {
        sizeLabel = '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
      } else {
        sizeLabel = '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep.withOpacity(0.6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: iconColor.withOpacity(0.35), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: iconColor.withOpacity(0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 18, color: iconColor),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      ext.toUpperCase(),
                      style: TextStyle(
                        color: iconColor,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                    if (sizeLabel.isNotEmpty) ...[
                      const Text(
                        ' • ',
                        style: TextStyle(color: AppTheme.textHint, fontSize: 10),
                      ),
                      Text(
                        sizeLabel,
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMeta(BuildContext context, bool isUser) {
    final timeStr = DateFormat('HH:mm').format(message.timestamp);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message.isVoice)
          const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Icon(Icons.mic, size: 10, color: AppTheme.textHint),
          ),
        Text(
          timeStr,
          style: const TextStyle(color: AppTheme.textHint, fontSize: 11),
        ),
        if (isUser) ...[
          const SizedBox(width: 4),
          Icon(
            message.status == MessageStatus.error
                ? Icons.error_outline
                : Icons.done_all,
            size: 12,
            color: message.status == MessageStatus.error
                ? Colors.redAccent
                : AppTheme.accentBlue.withOpacity(0.7),
          ),
        ],
      ],
    );
  }

  MarkdownStyleSheet _markdownStyle(BuildContext context) {
    return MarkdownStyleSheet(
      p: const TextStyle(
        color: AppTheme.textPrimary,
        fontSize: 15,
        height: 1.6,
      ),
      strong: const TextStyle(
        color: AppTheme.accentCyan,
        fontWeight: FontWeight.w600,
      ),
      em: const TextStyle(
        color: AppTheme.textSecondary,
        fontStyle: FontStyle.italic,
      ),
      code: const TextStyle(
        color: AppTheme.accentGreen,
        backgroundColor: Color(0xFF0A1628),
        fontSize: 13,
        fontFamily: 'monospace',
      ),
      codeblockDecoration: BoxDecoration(
        color: const Color(0xFF0A1628),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.divider),
      ),
      h1: const TextStyle(color: AppTheme.accentBlue, fontSize: 18, fontWeight: FontWeight.bold),
      h2: const TextStyle(color: AppTheme.accentBlue, fontSize: 16, fontWeight: FontWeight.w600),
      h3: const TextStyle(color: AppTheme.textPrimary, fontSize: 15, fontWeight: FontWeight.w600),
      listBullet: const TextStyle(color: AppTheme.accentCyan),
      blockquoteDecoration: const BoxDecoration(
        border: Border(left: BorderSide(color: AppTheme.accentPurple, width: 3)),
        color: Color(0xFF0A1628),
      ),
      blockquote: const TextStyle(color: AppTheme.textSecondary, fontStyle: FontStyle.italic),
    );
  }

  void _showMessageOptions(BuildContext context) {
    final isUser = message.isUser;
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.copy, color: AppTheme.accentBlue),
              title: const Text('Copy', style: TextStyle(color: AppTheme.textPrimary)),
              onTap: () {
                Clipboard.setData(ClipboardData(text: message.content));
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied to clipboard')),
                );
              },
            ),
            if (!isUser && onSpeak != null)
              ListTile(
                leading: const Icon(Icons.volume_up_rounded, color: AppTheme.accentBlue),
                title: const Text('Read Aloud', style: TextStyle(color: AppTheme.textPrimary)),
                onTap: () {
                  Navigator.pop(context);
                  onSpeak?.call();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
