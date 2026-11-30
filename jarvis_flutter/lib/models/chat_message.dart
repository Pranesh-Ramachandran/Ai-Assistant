
enum MessageRole { user, assistant, system }
enum MessageStatus { sending, sent, error }

class ChatMessage {
  final String id;
  final MessageRole role;
  String content;
  final DateTime timestamp;
  MessageStatus status;
  bool isVoice; // was this sent via microphone?
  final String? documentName;
  final int? documentSize;

  ChatMessage({
    String? id,
    required this.role,
    required this.content,
    DateTime? timestamp,
    this.status = MessageStatus.sent,
    this.isVoice = false,
    this.documentName,
    this.documentSize,
  })  : id = id ?? _generateId(),
        timestamp = timestamp ?? DateTime.now();

  bool get isUser => role == MessageRole.user;
  bool get isAssistant => role == MessageRole.assistant;
  bool get isSystem => role == MessageRole.system;
  bool get hasDocument => documentName != null && documentName!.isNotEmpty;

  static String _generateId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  ChatMessage copyWith({
    String? content,
    MessageStatus? status,
    bool? isVoice,
    String? documentName,
    int? documentSize,
  }) =>
      ChatMessage(
        id: id,
        role: role,
        content: content ?? this.content,
        timestamp: timestamp,
        status: status ?? this.status,
        isVoice: isVoice ?? this.isVoice,
        documentName: documentName ?? this.documentName,
        documentSize: documentSize ?? this.documentSize,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'content': content,
        'timestamp': timestamp.toIso8601String(),
        'isVoice': isVoice,
        if (documentName != null) 'documentName': documentName,
        if (documentSize != null) 'documentSize': documentSize,
      };
}

