/// Constants for message role strings used throughout the application.
///
/// Using these constants instead of raw string literals prevents typos
/// and makes it easy to refactor role names in the future.
class MessageRole {
  MessageRole._();

  /// Role for user-sent messages.
  static const String user = 'user';

  /// Role for AI-generated assistant messages.
  static const String assistant = 'assistant';

  /// Role for system prompts / instructions to the AI.
  static const String system = 'system';

  /// Role for a result returned by a model-requested tool.
  static const String tool = 'tool';

  /// Role for chapter boundary/header markers in the timeline.
  static const String border = 'border';

  /// Role for break/divider markers between message groups.
  static const String breakRole = 'break';
}
