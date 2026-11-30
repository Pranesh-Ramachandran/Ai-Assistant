import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';
import '../theme/app_theme.dart';

class DocsTab extends StatefulWidget {
  const DocsTab({super.key});

  @override
  State<DocsTab> createState() => _DocsTabState();
}

class _DocsTabState extends State<DocsTab> {
  final TextEditingController _queryCtrl = TextEditingController();
  String? _activeFileName;
  List<int>? _activeBytes;

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDocument(ChatProvider chat) async {
    HapticFeedback.selectionClick();
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'txt', 'md', 'csv', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
      withData: true,
    );
    if (res == null || res.files.isEmpty) return;

    final file = res.files.first;
    final bytes = file.bytes ??
        (file.path != null ? await File(file.path!).readAsBytes() : null);
    if (bytes == null || bytes.isEmpty) return;

    setState(() {
      _activeFileName = file.name;
      _activeBytes = bytes;
    });

    final q = _queryCtrl.text.trim();
    await chat.sendDocument(
      filename: file.name,
      bytes: bytes,
      query: q.isNotEmpty ? q : null,
    );
    if (mounted) _queryCtrl.clear();
  }

  Future<void> _askAboutActive(ChatProvider chat) async {
    final q = _queryCtrl.text.trim();
    if (q.isEmpty || chat.isLoading || !chat.connected) return;
    HapticFeedback.selectionClick();

    if (_activeFileName != null && _activeBytes != null) {
      await chat.sendDocument(
        filename: _activeFileName!,
        bytes: _activeBytes!,
        query: q,
      );
    } else {
      await chat.sendMessage(q);
    }
    if (mounted) _queryCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Consumer<ChatProvider>(
        builder: (_, chat, __) {
          final docMessages = chat.messages.where((m) => m.hasDocument).toList();
          final latestReply = chat.messages.where((m) => !m.isUser).lastOrNull;

          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Docs & OCR',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Analyze PDFs, scanned images, or notes — or use Share → ASTRA from any app.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),

                // Share-to-Astra info pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.bgCard,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.borderGlow),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.ios_share_rounded, size: 18, color: AppTheme.accentAmber),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Share to ASTRA is enabled for PDFs, images, and text.',
                          style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Pick Document button
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentBlue,
                      foregroundColor: AppTheme.textPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: chat.isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.textPrimary,
                            ),
                          )
                        : const Icon(Icons.upload_file_rounded),
                    label: Text(
                      chat.isLoading
                          ? 'Analyzing Document...'
                          : 'Pick PDF / Image / Document',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    onPressed: !chat.connected || chat.isLoading
                        ? null
                        : () => _pickDocument(chat),
                  ),
                ),
                const SizedBox(height: 14),

                // Q&A input for active/recent document
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryCtrl,
                        style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: _activeFileName != null
                              ? 'Ask about $_activeFileName...'
                              : 'Ask a question about your document...',
                        ),
                        onSubmitted: (_) => _askAboutActive(chat),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 48,
                      width: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          backgroundColor: AppTheme.bgElevated,
                          foregroundColor: AppTheme.accentCyan,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(color: AppTheme.borderGlow),
                          ),
                        ),
                        onPressed: !chat.connected || chat.isLoading
                            ? null
                            : () => _askAboutActive(chat),
                        child: const Icon(Icons.send_rounded, size: 20),
                      ),
                    ),
                  ],
                ),

                if (latestReply != null && docMessages.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.bgCard,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTheme.accentBlue.withOpacity(0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'DOCUMENT ANSWER',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppTheme.accentCyan,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          latestReply.content,
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontSize: 13.5,
                            height: 1.45,
                          ),
                          maxLines: 6,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 18),
                const Text(
                  'RECENT DOCUMENTS',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: docMessages.isEmpty
                      ? const Center(
                          child: Text(
                            'No documents analyzed yet.',
                            style: TextStyle(color: AppTheme.textHint),
                          ),
                        )
                      : ListView.separated(
                          itemCount: docMessages.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final m = docMessages[docMessages.length - 1 - i];
                            return Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: AppTheme.bgCard,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: AppTheme.borderGlow),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.description_rounded,
                                      color: AppTheme.accentCyan),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      m.documentName ?? 'Document',
                                      style: const TextStyle(
                                        color: AppTheme.textPrimary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
