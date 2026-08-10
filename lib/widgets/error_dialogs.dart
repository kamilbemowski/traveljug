import 'package:flutter/material.dart';

/// Typed AI error categories for consistent user-facing messaging.
enum AiError {
  /// No internet connection.
  network,

  /// Daily rate limit exceeded (HTTP 429).
  rateLimited,

  /// AI service returned an unexpected response or is down.
  badResponse,

  /// No free models available on OpenRouter.
  noFreeModels,
}

/// Maps an [AiError] to user-facing title and message.
({String title, String message}) aiErrorInfo(AiError error) {
  return switch (error) {
    AiError.network => (
        title: 'No internet connection',
        message: 'Check your network connection and try again.',
      ),
    AiError.rateLimited => (
        title: 'Daily request limit reached',
        message: 'You\'ve used all your free AI requests for today.\n'
            'Try again later or top up your OpenRouter account.',
      ),
    AiError.badResponse => (
        title: 'AI service unavailable',
        message: 'The AI service returned an unexpected response.\n'
            'Please try again in a moment.',
      ),
    AiError.noFreeModels => (
        title: 'No free models available',
        message: 'All free AI models are currently overloaded.\n'
            'Please try again later.',
      ),
  };
}

/// Shows an error dialog with title, message, Retry, and Cancel buttons.
///
/// Returns `true` if the user tapped Retry, `false` otherwise.
Future<bool> showAiErrorDialog(
  BuildContext context,
  AiError error,
) async {
  final info = aiErrorInfo(error);
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(info.title),
      content: Text(info.message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Retry'),
        ),
      ],
    ),
  );
  return result ?? false;
}
