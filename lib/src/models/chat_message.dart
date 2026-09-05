import 'tool_calling.dart';

class ChatMessage {
  int id;
  int chapterId;
  String content;
  String role;
  DateTime timestamp;
  double order;
  int
  variantIndex; // For assistant messages: tracks retries (0 = original, 1+ = alternatives)
  int?
  promptId; // For assistant messages: links to the user message ID this responds to
  int? branchId; // For branching: associates message with a specific branch
  String? thinkingContent; // For AI thinking/reasoning process
  String? toolCallId;
  List<ToolCall> toolCalls;

  ChatMessage({
    this.id = 0,
    this.chapterId = 0, // Default to 0 for temporary/non-persisted messages
    required this.content,
    required this.role,
    DateTime? timestamp,
    this.order = 0.0,
    this.variantIndex = 0,
    this.promptId,
    this.branchId,
    this.thinkingContent,
    this.toolCallId,
    this.toolCalls = const [],
  }) : timestamp = timestamp ?? DateTime.now();

  /// Creates the tool-result message that continues a model tool-use turn.
  factory ChatMessage.toolResult({
    required String toolCallId,
    required String content,
  }) => ChatMessage(
    content: content,
    role: 'tool',
    toolCallId: toolCallId,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'content': content,
    'role': role,
    'timestamp': timestamp.toIso8601String(),
    'order': order,
    'variantIndex': variantIndex,
    'promptId': promptId,
    'branchId': branchId,
    'thinkingContent': thinkingContent,
    'toolCallId': toolCallId,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) =>
      ChatMessage(
          content: json['content'],
          role: json['role'],
          timestamp: DateTime.parse(json['timestamp']),
          order: (json['order'] as num?)?.toDouble() ?? 0.0,
          variantIndex: json['variantIndex'] ?? 0,
          promptId: json['promptId'],
          thinkingContent: json['thinkingContent'],
          toolCallId: json['toolCallId'],
        )
        ..id = json['id']
        ..branchId = json['branchId'];
}
