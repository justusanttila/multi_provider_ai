import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/models/chat_message.dart';

void main() {
  group('ChatMessage', () {
    test('creates with required fields', () {
      final msg = ChatMessage(
        content: 'Hello',
        role: 'user',
      );
      expect(msg.content, equals('Hello'));
      expect(msg.role, equals('user'));
      expect(msg.id, equals(0));
      expect(msg.order, equals(0.0));
      expect(msg.variantIndex, equals(0));
      expect(msg.timestamp, isNotNull);
    });

    test('toJson includes all fields', () {
      final now = DateTime.now();
      final msg = ChatMessage(
        id: 42,
        chapterId: 7,
        content: 'Test content',
        role: 'assistant',
        timestamp: now,
        order: 3.5,
        variantIndex: 1,
        promptId: 10,
        branchId: 99,
        thinkingContent: 'I thought about it',
      );

      final json = msg.toJson();
      expect(json['id'], equals(42));
      // chapterId is stored on the object but not serialized to JSON
      // (it's managed by the repository/database layer separately).
      expect(json['content'], equals('Test content'));
      expect(json['role'], equals('assistant'));
      expect(json['order'], equals(3.5));
      expect(json['variantIndex'], equals(1));
      expect(json['promptId'], equals(10));
      expect(json['branchId'], equals(99));
      expect(json['thinkingContent'], equals('I thought about it'));
    });

    test('fromJson round-trips correctly', () {
      final original = ChatMessage(
        id: 42,
        content: 'Round-trip',
        role: 'user',
        timestamp: DateTime(2026, 1, 15, 12, 30),
        order: 2.0,
        variantIndex: 0,
        promptId: 5,
        branchId: 3,
        thinkingContent: null,
      );

      final json = original.toJson();
      json['chapterId'] = original.chapterId; // fromJson doesn't parse chapterId
      final recreated = ChatMessage.fromJson(json);

      expect(recreated.id, equals(original.id));
      expect(recreated.content, equals(original.content));
      expect(recreated.role, equals(original.role));
      expect(recreated.order, equals(original.order));
      expect(recreated.variantIndex, equals(original.variantIndex));
      expect(recreated.promptId, equals(original.promptId));
      expect(recreated.branchId, equals(original.branchId));
      expect(recreated.thinkingContent, isNull);
    });

    test('fromJson handles missing optional fields', () {
      final json = <String, dynamic>{
        'content': 'Minimal',
        'role': 'user',
        'timestamp': DateTime.now().toIso8601String(),
        'id': 1,
        'branchId': null,
      };
      final msg = ChatMessage.fromJson(json);

      expect(msg.content, equals('Minimal'));
      expect(msg.role, equals('user'));
      expect(msg.id, equals(1));
      expect(msg.variantIndex, equals(0));
      expect(msg.promptId, isNull);
      expect(msg.branchId, isNull);
      expect(msg.thinkingContent, isNull);
    });

    test('fromJson handles null order gracefully', () {
      final json = <String, dynamic>{
        'id': 0,
        'content': 'No order',
        'role': 'assistant',
        'timestamp': DateTime.now().toIso8601String(),
        'order': null,
      };
      final msg = ChatMessage.fromJson(json);
      expect(msg.order, equals(0.0));
    });
  });
}
