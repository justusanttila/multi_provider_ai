import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/utils/context_builder.dart';
import 'package:multi_provider_ai/src/models/chat_message.dart';
import 'package:multi_provider_ai/src/models/ai_context_result.dart';
import 'package:multi_provider_ai/src/constants/message_roles.dart';

void main() {
  group('ContextBuilder', () {
    test('builds basic context with system prompt and messages', () {
      final messages = [
        ChatMessage(content: 'Hello', role: MessageRole.user),
        ChatMessage(content: 'Hi there!', role: MessageRole.assistant),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'You are helpful.',
        messages: messages,
        prefix: '',
      );

      expect(result, isA<MessagesContext>());
      final msgContext = result as MessagesContext;
      expect(msgContext.messages.length, equals(3)); // system + 2
      expect(msgContext.messages[0].role, equals(MessageRole.system));
      expect(msgContext.messages[0].content, equals('You are helpful.'));
      expect(msgContext.messages[1].content, equals('Hello'));
      expect(msgContext.messages[2].content, equals('Hi there!'));
    });

    test('filters out border and break markers', () {
      final messages = [
        ChatMessage(content: 'Chapter 1', role: MessageRole.border),
        ChatMessage(content: 'Hello', role: MessageRole.user),
        ChatMessage(content: '---', role: MessageRole.breakRole),
        ChatMessage(content: 'Hi!', role: MessageRole.assistant),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System',
        messages: messages,
        prefix: '',
      );

      final msgContext = result as MessagesContext;
      // system + user + assistant (border and break filtered)
      expect(msgContext.messages.length, equals(3));
      expect(
        msgContext.messages.any((m) => m.role == MessageRole.border),
        isFalse,
      );
      expect(
        msgContext.messages.any((m) => m.role == MessageRole.breakRole),
        isFalse,
      );
    });

    test('applies prefix to empty assistant messages', () {
      final messages = [
        ChatMessage(content: 'Prompt', role: MessageRole.user),
        ChatMessage(content: '', role: MessageRole.assistant),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System',
        messages: messages,
        prefix: 'CONTINUE: ',
      );

      final msgContext = result as MessagesContext;
      expect(msgContext.messages.length, equals(3));
      // The empty assistant message should have the prefix applied
      final assistantMsg = msgContext.messages[2];
      expect(assistantMsg.content, equals('CONTINUE: '));
    });

    test('does not apply prefix to non-empty assistant messages', () {
      final messages = [
        ChatMessage(content: 'Prompt', role: MessageRole.user),
        ChatMessage(content: 'Full response', role: MessageRole.assistant),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System',
        messages: messages,
        prefix: 'CONTINUE: ',
      );

      final msgContext = result as MessagesContext;
      expect(msgContext.messages[2].content, equals('Full response'));
    });

    test('includes additionalMessages before the conversation', () {
      final messages = [ChatMessage(content: 'Hello', role: MessageRole.user)];
      final additional = [
        ChatMessage(
          content: 'Setup context',
          role: MessageRole.system,
          chapterId: 0,
        ),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System',
        messages: messages,
        prefix: '',
        additionalMessages: additional,
      );

      final msgContext = result as MessagesContext;
      expect(
        msgContext.messages.length,
        equals(3),
      ); // 1 system prompt + 1 additional + 1 user
      expect(msgContext.messages[0].content, equals('System')); // system prompt
      expect(
        msgContext.messages[1].content,
        equals('Setup context'),
      ); // additional
      expect(msgContext.messages[2].content, equals('Hello'));
    });

    test('includes additionalMessagesAfter after the conversation', () {
      final messages = [ChatMessage(content: 'Hello', role: MessageRole.user)];
      final after = [
        ChatMessage(
          content: 'Post context',
          role: MessageRole.system,
          chapterId: 0,
        ),
      ];

      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System',
        messages: messages,
        prefix: '',
        additionalMessagesAfter: after,
      );

      final msgContext = result as MessagesContext;
      // system + user + post
      expect(msgContext.messages.length, equals(3));
      expect(msgContext.messages[2].content, equals('Post context'));
    });

    test('handles empty messages list', () {
      final result = ContextBuilder.buildAIContext(
        systemPrompt: 'System only',
        messages: [],
        prefix: '',
      );

      final msgContext = result as MessagesContext;
      expect(msgContext.messages.length, equals(1));
      expect(msgContext.messages[0].content, equals('System only'));
    });
  });
}
