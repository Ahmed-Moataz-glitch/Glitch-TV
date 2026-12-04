import 'package:glitch_tv/core/services/data_usage_service.dart';
import 'package:http/http.dart' as http;

class AppHttpClient {
  static http.Client? _client;

  static http.Client get client {
    _client ??= _CountingHttpClient(http.Client());
    return _client!;
  }

  static const Map<String, String> defaultHeaders = {
    'Accept-Encoding': 'gzip, deflate, br',
    'User-Agent': 'GlitchTV/1.0 (Linux; Android 14; Mobile)',
    'Accept': 'application/json, text/plain, */*',
  };

  static void reset() {
    _client?.close();
    _client = null;
  }
}

class _CountingHttpClient extends http.BaseClient {
  final http.Client _inner;

  _CountingHttpClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    final reqBytes = request.contentLength ?? 0;
    if (reqBytes > 0) {
      DataUsageService.instance.recordFallbackBytes(reqBytes);
    }
    final stream = response.stream.map((chunk) {
      DataUsageService.instance.recordFallbackBytes(chunk.length);
      return chunk;
    });
    return http.StreamedResponse(
      stream,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() {
    _inner.close();
  }
}
