import 'package:dio/dio.dart';

/// Centralized error messages for consistent UX
class ErrorMessages {
  ErrorMessages._();

  // Settings errors
  static const String settingsLoadFailed = 'Failed to load settings';
  static const String settingsSaveFailed = 'Failed to save settings';

  // Story errors
  static const String storiesLoadFailed = 'Failed to load stories';
  static const String storyCreationFailed = 'Failed to create story';
  static const String storyUpdateFailed = 'Failed to update story';
  static const String storyDeleteFailed = 'Failed to delete story';
  static const String modelsFetchFailed = 'Failed to fetch models';

  // Chapter errors
  static const String chapterCreationFailed = 'Failed to create chapter';
  static const String chapterLoadFailed = 'Failed to load chapters';

  // AI generation errors
  static const String generationFailed =
      'Generation failed. Check connection or API key.';
  static const String summarizationFailed =
      'Error summarizing chapter. Check your connection or API key.';

  // Network errors
  static const String networkError =
      'Network error. Please check your connection.';

  // Database errors
  static const String databaseError = 'Database error occurred.';
  static const String databaseDeleteSuccess = 'Database deleted';

  // Generic error
  static const String genericError = 'An error occurred. Please try again.';

  /// Formats DioException into user-friendly error messages
  static String formatDioError(DioException e) {
    switch (e.type) {
      case DioExceptionType.badResponse:
        // Try to extract error message from API response
        final response = e.response;
        final statusCode = response?.statusCode;

        // Handle specific status codes
        if (statusCode == 429) {
          return 'Rate limit exceeded. Please wait a moment before trying again.';
        }
        if (statusCode == 401) {
          return 'Authentication failed. Please check your API key.';
        }
        if (statusCode == 403) {
          return 'Access forbidden. Please check your API permissions.';
        }
        if (statusCode == 500) {
          return 'Server error. Please try again later.';
        }

        if (response?.data is Map<String, dynamic>) {
          final data = response!.data as Map<String, dynamic>;
          final error = data['error'];
          if (error is Map<String, dynamic> && error['message'] != null) {
            return error['message'] as String;
          }
          if (data['message'] != null) {
            return data['message'] as String;
          }
        }
        return 'API error: ${response?.statusCode ?? 'Unknown'}';
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return 'Request timed out. Please check your connection.';
      case DioExceptionType.connectionError:
        return 'Connection failed. Please check your internet connection.';
      case DioExceptionType.cancel:
        return 'Request was cancelled.';
      default:
        return 'Network error occurred.';
    }
  }
}
