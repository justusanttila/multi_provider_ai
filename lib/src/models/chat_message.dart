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

  /// The provider's reasoning blocks for an assistant turn, sent back
  /// unchanged before its text and tool calls ([ToolTurn.thinkingBlocks]).
  List<Map<String, dynamic>> thinkingBlocks;
  String? toolCallId;
  List<ToolCall> toolCalls;
  bool toolResultIsError;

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
    this.thinkingBlocks = const [],
    this.toolCallId,
    this.toolCalls = const [],
    this.toolResultIsError = false,
  }) : timestamp = timestamp ?? DateTime.now();

  /// Creates the tool-result message that continues a model tool-use turn.
  factory ChatMessage.toolResult({
    required String toolCallId,
    required String content,
    bool isError = false,
  }) => ChatMessage(
    content: content,
    role: 'tool',
    toolCallId: toolCallId,
    toolResultIsError: isError,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'chapterId': chapterId,
    'content': content,
    'role': role,
    'timestamp': timestamp.toIso8601String(),
    'order': order,
    'variantIndex': variantIndex,
    'promptId': promptId,
    'branchId': branchId,
    'thinkingContent': thinkingContent,
    if (thinkingBlocks.isNotEmpty) 'thinkingBlocks': thinkingBlocks,
    'toolCallId': toolCallId,
    'toolCalls': toolCalls.map((call) => call.toJson()).toList(),
    'toolResultIsError': toolResultIsError,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) =>
      ChatMessage(
          chapterId: json['chapterId'] as int? ?? 0,
          content: json['content'] as String? ?? '',
          role: json['role'] as String? ?? 'user',
          timestamp: json['timestamp'] is String
              ? DateTime.parse(json['timestamp'] as String)
              : DateTime.now(),
          order: (json['order'] as num?)?.toDouble() ?? 0.0,
          variantIndex: json['variantIndex'] ?? 0,
          promptId: json['promptId'],
          thinkingContent: json['thinkingContent'],
          thinkingBlocks: thinkingBlocksFromJson(json['thinkingBlocks']),
          toolCallId: json['toolCallId'],
          toolCalls: (json['toolCalls'] as List? ?? const []).map((value) {
            if (value is! Map) {
              throw ToolFormatException(
                'Chat message toolCalls must contain objects.',
              );
            }
            return ToolCall.fromJson(Map<String, dynamic>.from(value));
          }).toList(),
          toolResultIsError: json['toolResultIsError'] == true,
        )
        ..id = json['id'] as int? ?? 0
        ..branchId = json['branchId'];
}
