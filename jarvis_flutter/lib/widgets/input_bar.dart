import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../theme/app_theme.dart';

class AttachedDocument {
  final String name;
  final List<int> bytes;
  final int size;

  const AttachedDocument({
    required this.name,
    required this.bytes,
    required this.size,
  });
}

typedef InputSubmitCallback = void Function(String text, AttachedDocument? attachment);

class InputBar extends StatefulWidget {
  final InputSubmitCallback onSubmit;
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
  AttachedDocument? _attachedDoc;
  bool _pickingFile = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
    _focus.addListener(() => setState(() {}));
  }

  Future<void> _pickDocument() async {
    if (!widget.enabled || _pickingFile) return;
    setState(() => _pickingFile = true);

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'pdf',
          'txt',
          'md',
          'json',
          'csv',
          'py',
          'dart',
          'doc',
          'docx',
          'jpg',
          'png',
          'jpeg',
        ],
        withData: true,
      );

      if (result != null && result.files.isNotEmpty) {
        final file = result.files.first;
        List<int>? bytes = file.bytes;

        // If file.bytes is null on desktop/mobile, read from path
        if (bytes == null && file.path != null) {
          bytes = await File(file.path!).readAsBytes();
        }

        if (bytes != null && bytes.isNotEmpty) {
          setState(() {
            _attachedDoc = AttachedDocument(
              name: file.name,
              bytes: bytes!,
              size: file.size,
            );
          });
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not attach file: $e'),
            backgroundColor: AppTheme.accentRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _pickingFile = false);
    }
  }

  void _removeAttachment() {
    setState(() => _attachedDoc = null);
  }

  void _submit() {
    final text = _controller.text.trim();
    if ((text.isEmpty && _attachedDoc == null) || !widget.enabled) return;

    final doc = _attachedDoc;
    widget.onSubmit(text, doc);

    _controller.clear();
    setState(() => _attachedDoc = null);
    _focus.unfocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  IconData _getFileIcon(String filename) {
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_rounded;
      case 'py':
      case 'dart':
      case 'json':
      case 'csv':
        return Icons.code_rounded;
      case 'png':
      case 'jpg':
      case 'jpeg':
        return Icons.image_rounded;
      default:
        return Icons.description_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = (_hasText || _attachedDoc != null) && widget.enabled;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Attached file preview chip
        if (_attachedDoc != null)
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.bgCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppTheme.accentCyan.withOpacity(0.5),
                  width: 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.accentCyan.withOpacity(0.12),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _getFileIcon(_attachedDoc!.name),
                    size: 16,
                    color: AppTheme.accentCyan,
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      _attachedDoc!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '(${_formatSize(_attachedDoc!.size)})',
                    style: const TextStyle(
                      color: AppTheme.textHint,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: _removeAttachment,
                    borderRadius: BorderRadius.circular(12),
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ).animate().fadeIn(duration: 200.ms).slideY(begin: 0.2, end: 0),
          ),

        // Main input container
        AnimatedContainer(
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
              // Attachment paperclip button
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: IconButton(
                  icon: Icon(
                    _attachedDoc != null
                        ? Icons.attach_file_rounded
                        : Icons.add_circle_outline_rounded,
                    color: _attachedDoc != null
                        ? AppTheme.accentCyan
                        : AppTheme.textSecondary,
                    size: 20,
                  ),
                  tooltip: 'Attach document to analyze',
                  onPressed: widget.enabled ? _pickDocument : null,
                ),
              ),

              // Text input field
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  maxLines: 4,
                  minLines: 1,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submit(),
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontSize: 15,
                    height: 1.4,
                  ),
                  decoration: InputDecoration(
                    hintText: !widget.enabled
                        ? 'Server offline'
                        : _attachedDoc != null
                            ? 'Ask about this document...'
                            : 'Ask ASTRA anything...',
                    hintStyle: TextStyle(
                      color: widget.enabled
                          ? AppTheme.textHint
                          : AppTheme.textHint.withOpacity(0.5),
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

              // Send button
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: canSubmit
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
        ),
      ],
    );
  }
}
