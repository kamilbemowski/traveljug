import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../database/app_database.dart';
import '../models/timeline_day.dart';
import 'pace_config.dart';

// ── API key ──

/// OpenRouter API key, injected at build time via:
///   flutter run --dart-define=OPENROUTER_API_KEY=...
const String kOpenRouterApiKey = String.fromEnvironment('OPENROUTER_API_KEY');

// ── Data types ──

/// A single AI-suggested attraction.
class SuggestionAttraction {
  final String name;
  final String category;
  final int estimatedDurationMin;
  final String reason;
  final String priceTier;
  final String? placeName;

  const SuggestionAttraction({
    required this.name,
    required this.category,
    required this.estimatedDurationMin,
    required this.reason,
    required this.priceTier,
    this.placeName,
  });
}

/// Result from a suggestForDay call.
class SuggestionsResult {
  final List<SuggestionAttraction> attractions;

  const SuggestionsResult({required this.attractions});
}

// ── Exception types ──

/// Thrown when OpenRouter returns HTTP 429 — too many requests.
class AiRateLimitException implements Exception {
  final int? retryAfterSeconds;

  const AiRateLimitException({this.retryAfterSeconds});

  @override
  String toString() =>
      'AiRateLimitException(retryAfterSeconds: $retryAfterSeconds)';
}

/// Thrown when OpenRouter returns a non-200, non-429 status.
class AiApiException implements Exception {
  final int statusCode;
  final String body;

  const AiApiException(this.statusCode, this.body);

  @override
  String toString() => 'AiApiException($statusCode): $body';
}

/// Thrown when the HTTP client itself fails (no network, DNS error, etc.).
class AiNetworkException implements Exception {
  final Object cause;

  const AiNetworkException(this.cause);

  @override
  String toString() => 'AiNetworkException: $cause';
}

// ── Service ──

/// Wraps the OpenRouter chat completions API for AI-powered attraction
/// suggestions and day recalculation.
///
/// Uses plain HTTP (OpenAI-compatible schema). Follows the [PlacesService]
/// pattern: instance class with constructor injection, module-level singleton,
/// and a [visibleForTesting] seam for the HTTP call.
class OpenRouterService {
  final String _apiKey;
  final http.Client _client;

  OpenRouterService({String? apiKey, http.Client? client})
      : _apiKey = apiKey ?? kOpenRouterApiKey,
        _client = client ?? http.Client();

  bool get isAvailable => _apiKey.isNotEmpty;

  // ── Public API ──

  /// Suggests attractions for a single day in a trip.
  ///
  /// Sends the day's context (existing attractions, free time, pace) to
  /// OpenRouter and returns parsed suggestions with AI-estimated durations.
  Future<SuggestionsResult> suggestForDay({
    required Trip trip,
    required TimelineDay day,
    required List<Attraction> existingAttractions,
    required PaceConfig pace,
  }) async {
    if (!isAvailable) {
      return const SuggestionsResult(attractions: []);
    }

    final systemPrompt = _systemPrompt;
    final userMessage = _buildDayContext(trip, day, existingAttractions, pace);
    final jsonSchema = _suggestionsSchema;

    final rawContent = await _callApi(systemPrompt, userMessage, jsonSchema);
    final parsed = parseAndRepair(rawContent);
    final attractions = parsed.map((json) {
      final category = _normalizeCategory(json['category'] as String? ?? '');
      final duration = (json['estimatedDurationMin'] as num?)?.toInt() ?? 60;
      return SuggestionAttraction(
        name: (json['name'] as String?) ?? '',
        category: category,
        estimatedDurationMin: duration.clamp(15, 480),
        reason: (json['reason'] as String?) ?? '',
        priceTier: (json['priceTier'] as String?) ?? '',
        placeName: json['placeName'] as String?,
      );
    }).toList();

    return SuggestionsResult(attractions: attractions);
  }

  /// Reorders existing attractions in a day for optimal travel.
  ///
  /// Returns the reordered list of attraction IDs.
  Future<List<int>> recalculateDay({
    required Trip trip,
    required TimelineDay day,
    required PaceConfig pace,
  }) async {
    if (!isAvailable) return day.slots.map((s) => s.attraction.id).toList();

    final systemPrompt = _recalculateSystemPrompt;
    final userMessage = _buildRecalculateContext(trip, day, pace);
    final jsonSchema = _recalculateSchema;

    final rawContent = await _callApi(systemPrompt, userMessage, jsonSchema);
    final parsed = parseAndRepair(rawContent);

    final ids = <int>[];
    for (final entry in parsed) {
      final id = (entry['attractionId'] as num?)?.toInt();
      if (id != null) ids.add(id);
    }
    return ids;
  }

  // ── Overridable HTTP seam ──

  /// Calls the OpenRouter API. Overridable so tests can intercept without
  /// hitting the real network.
  @visibleForTesting
  Future<http.Response> callOpenRouter(
      Map<String, dynamic> requestBody) async {
    return _client.post(
      Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
      headers: {
        'Authorization': 'Bearer $_apiKey',
        'Content-Type': 'application/json',
        'HTTP-Referer': 'https://traveljug.app',
        'X-OpenRouter-Title': 'TravelJug',
      },
      body: jsonEncode(requestBody),
    );
  }

  // ── Private helpers ──

  static const _systemPrompt =
      'You are a local travel expert. Suggest attractions as valid JSON '
      'matching the provided schema. Return ONLY the JSON object — no '
      'markdown fences, no extra text. Include a "placeName" field with '
      'a Google-Places-searchable name + city (e.g. "Louvre Museum, Paris").';

  static const _recalculateSystemPrompt =
      'You are a travel logistics expert. Reorder the provided attractions '
      'for optimal travel efficiency considering proximity and opening hours '
      'logic. Return ONLY a JSON object matching the schema — no markdown '
      'fences, no extra text.';

  static const _suggestionsSchema = '''
{
  "type": "object",
  "properties": {
    "attractions": {
      "type": "array",
      "items": {
        "type": "object",
        "properties": {
          "name": {"type": "string"},
          "category": {"type": "string", "enum": ["museum", "restaurant", "nature", "landmark", "other"]},
          "estimatedDurationMin": {"type": "integer"},
          "reason": {"type": "string"},
          "priceTier": {"type": "string", "enum": ["free", "cheap", "expensive"]},
          "placeName": {"type": "string"}
        },
        "required": ["name", "category", "estimatedDurationMin", "reason"]
      }
    }
  },
  "required": ["attractions"]
}''';

  static const _recalculateSchema = '''
{
  "type": "object",
  "properties": {
    "order": {
      "type": "array",
      "items": {
        "type": "object",
        "properties": {
          "attractionId": {"type": "integer"}
        },
        "required": ["attractionId"]
      }
    }
  },
  "required": ["order"]
}''';

  Future<String> _callApi(
    String systemPrompt,
    String userMessage,
    String jsonSchema,
  ) async {
    final body = <String, dynamic>{
      'models': [
        'google/gemma-4-31b-it:free',
        'openai/gpt-oss-20b:free',
        'openrouter/free',
      ],
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userMessage},
      ],
      'temperature': 0.7,
      'max_tokens': 1200,
      'response_format': {
        'type': 'json_object',
      },
    };

    final response = await callOpenRouter(body);

    if (response.statusCode == 429) {
      final retryAfter = response.headers['retry-after'];
      throw AiRateLimitException(
        retryAfterSeconds: retryAfter != null ? int.tryParse(retryAfter) : null,
      );
    }
    if (response.statusCode != 200) {
      throw AiApiException(response.statusCode, response.body);
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>;
    final message =
        (choices.first as Map<String, dynamic>)['message'] as Map<String, dynamic>;
    final content = message['content'] as String? ?? '';
    debugPrint('OpenRouter: raw content (${content.length} chars): ${content.length > 200 ? content.substring(0, 200) : content}');
    return content;
  }

  /// Extracts and validates JSON from an AI response.
  ///
  /// Handles: markdown-fenced JSON (```json ... ```), stray text
  /// around the JSON block, invalid category values (maps to "other"),
  /// missing required fields (entry is dropped).
  // visibleForTesting — used by tests to verify JSON repair edge cases.
  List<Map<String, dynamic>> parseAndRepair(String rawContent) {
    var content = rawContent.trim();

    // Strip markdown fences if present.
    if (content.startsWith('```')) {
      final end = content.indexOf('```', 3);
      if (end != -1) {
        content = content.substring(content.indexOf('\n', 3) + 1, end).trim();
      }
    }

    Map<String, dynamic> root;
    try {
      root = jsonDecode(content) as Map<String, dynamic>;
    } catch (_) {
      // Try to extract a JSON object from surrounding text.
      final start = content.indexOf('{');
      final end = content.lastIndexOf('}');
      if (start != -1 && end > start) {
        try {
          root = jsonDecode(content.substring(start, end + 1))
              as Map<String, dynamic>;
        } catch (_) {
          debugPrint('OpenRouterService: failed to parse JSON from: '
              '${content.substring(0, 200)}');
          return [];
        }
      } else {
        debugPrint('OpenRouterService: no JSON object found in response');
        return [];
      }
    }

    // The schema nests results under either "attractions" or "order".
    final listKey =
        root.containsKey('attractions') ? 'attractions' : 'order';
    final rawList = root[listKey];
    if (rawList is! List) return [];

    final results = <Map<String, dynamic>>[];
    for (final entry in rawList) {
      if (entry is! Map<String, dynamic>) continue;
      // Drop entries missing required fields (name for attractions,
      // attractionId for recalculate order).
      if (listKey == 'attractions') {
        if (entry['name'] is! String || (entry['name'] as String).isEmpty) {
          continue;
        }
      } else {
        if (entry['attractionId'] == null) continue;
      }
      results.add(entry);
    }
    return results;
  }

  /// Normalizes an AI-returned category string to a valid [AttractionCategory] name.
  /// Unknown or invalid values map to "other".
  String _normalizeCategory(String raw) {
    const valid = {'museum', 'restaurant', 'nature', 'landmark', 'other'};
    final lower = raw.toLowerCase().trim();
    if (valid.contains(lower)) return lower;
    // Handle common AI variations.
    const aliases = {
      'museums': 'museum',
      'restaurants': 'restaurant',
      'restauracja': 'restaurant',
      'muzeum': 'museum',
      'natura': 'nature',
      'przyroda': 'nature',
      'punkt orientacyjny': 'landmark',
      'zabytek': 'landmark',
      'inne': 'other',
    };
    return aliases[lower] ?? 'other';
  }

  String _buildDayContext(
    Trip trip,
    TimelineDay day,
    List<Attraction> existing,
    PaceConfig pace,
  ) {
    final freeMin = pace.wakingMinutes - day.totalMin;
    final existingList = existing.isEmpty
        ? 'None yet — this day is empty.'
        : existing.map((a) {
            final coords =
                a.latitude != null ? ' (has coordinates)' : ' (no coordinates)';
            return '- ${a.name} (${a.category}, ${a.durationMin}min)$coords';
          }).join('\n');

    return 'Destination: ${trip.destination}\n'
        'Date: ${day.date.toIso8601String().split('T').first}\n'
        'Travel pace: ${trip.pace}\n'
        'Travel context: ${trip.travelContext ?? 'city'}\n'
        'Waking minutes in day: ${pace.wakingMinutes}\n'
        'Already planned minutes: ${day.totalMin}\n'
        'Free minutes available: $freeMin\n'
        '\n'
        'Existing attractions in this day:\n'
        '$existingList\n'
        '\n'
        'Suggest new attractions that fit within the available free time '
        '($freeMin minutes). Each suggestion should have an estimated '
        'visit duration. Prefer attractions that match the travel context '
        'and are near ${trip.destination}. Include a Google-Places-searchable '
        'placeName for each suggestion.\n'
        '\n'
        'Return ONLY a JSON object (no markdown, no extra text) like:\n'
        '{"attractions":[{"name":"Place Name","category":"museum","estimatedDurationMin":60,"reason":"why visit","priceTier":"cheap","placeName":"Place Name, City"}]}';
  }

  String _buildRecalculateContext(
    Trip trip,
    TimelineDay day,
    PaceConfig pace,
  ) {
    final slots = day.slots.asMap().entries.map((e) {
      final s = e.value;
      final pos = e.key;
      final lat = s.attraction.latitude;
      final lng = s.attraction.longitude;
      final coords =
          lat != null && lng != null ? ', lat: $lat, lng: $lng' : '';
      return '  $pos: ${s.attraction.name} (id: ${s.attraction.id}, '
          '${s.attraction.category}, ${s.attraction.durationMin}min$coords)';
    }).join('\n');

    return 'Destination: ${trip.destination}\n'
        'Date: ${day.date.toIso8601String().split('T').first}\n'
        'Travel context: ${trip.travelContext ?? 'city'}\n'
        'Waking minutes: ${pace.wakingMinutes}\n'
        '\n'
        'Current attraction order:\n'
        '$slots\n'
        '\n'
        'Reorder these attractions for optimal travel efficiency. '
        'Return the attraction IDs in the new order. Consider travel '
        'distances between attractions based on their coordinates '
        'when available.';
  }
}

// ── Singleton for production & test injection ──

OpenRouterService? _openRouterInstance;

OpenRouterService getOpenRouterService() {
  _openRouterInstance ??= OpenRouterService();
  return _openRouterInstance!;
}

void setTestOpenRouterService(OpenRouterService service) {
  _openRouterInstance = service;
}

void clearTestOpenRouterService() {
  _openRouterInstance = null;
}
