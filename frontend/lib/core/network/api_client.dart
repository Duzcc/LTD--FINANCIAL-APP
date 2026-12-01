import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, [this.body]);
  final int status;
  final String code, message;
  final Map<String, dynamic>? body;
  bool get isNetwork => status == 0;
  bool get isUnauthorized => status == 401;
  @override
  String toString() => message;
}

extension OrNullOnApiError<T> on Future<T> {
  Future<T?> orNullOnApiError() => then<T?>((value) => value).onError<ApiException>((_, __) => null);
}

class ApiClient {
  ApiClient({http.Client? client, this.timeout = const Duration(seconds: 15)}) : _client = client ?? http.Client();
  final http.Client _client;
  final Duration timeout;

  static const _fromEnvironment = String.fromEnvironment('API_URL');
  static String get defaultBaseUrl {
    if (_fromEnvironment.isNotEmpty) return _fromEnvironment;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:3000';
    }
    return 'http://localhost:3000';
  }

  static String normalize(String url) {
    var u = url.trim();
    if (u.isEmpty) return defaultBaseUrl;
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'http://$u';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.endsWith('/api')) u = u.substring(0, u.length - 4);
    return u;
  }

  static Uri _uri(String baseUrl, String path) {
    final uri = Uri.parse('${normalize(baseUrl)}/api$path');
    const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
    if (!kDebugMode && uri.scheme != 'https' && !localHosts.contains(uri.host.toLowerCase())) {
      throw const ApiException(0, 'HTTPS_REQUIRED', 'Máy chủ phải sử dụng HTTPS để bảo vệ thông tin đăng nhập.');
    }
    return uri;
  }

  /// Nhận luồng sự kiện "data: {...}" (SSE) để hiện câu trả lời dần dần.
  Stream<Map<String, dynamic>> events(String baseUrl, String path, {Object? body, String? token}) async* {
    final request = http.Request('POST', _uri(baseUrl, path));
    request.headers['Accept'] = 'text/event-stream';
    request.headers['Content-Type'] = 'application/json; charset=utf-8';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    request.body = jsonEncode(body);
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on Exception {
      throw const ApiException(0, 'NETWORK', 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.');
    }
    if (response.statusCode >= 400) {
      await response.stream.drain<void>();
      throw ApiException(
          response.statusCode, 'HTTP_${response.statusCode}', 'Có lỗi xảy ra (mã ${response.statusCode}).');
    }
    await for (final line in response.stream.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line.startsWith('data: ')) yield (jsonDecode(line.substring(6)) as Map).cast<String, dynamic>();
    }
  }

  Future<Map<String, dynamic>> send(String method, String baseUrl, String path,
      {Object? body, String? token, Duration? timeout}) async {
    final request = http.Request(method, _uri(baseUrl, path));
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }
    http.Response response;
    // gom lỗi mạng về ApiException cho màn hình dễ xử lý
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(timeout ?? this.timeout));
    } on TimeoutException {
      throw const ApiException(0, 'TIMEOUT', 'Kết nối quá chậm. Vui lòng kiểm tra mạng và thử lại.');
    } on Exception {
      throw const ApiException(0, 'NETWORK', 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.');
    }
    Map<String, dynamic> data = {};
    if (response.bodyBytes.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) data = decoded;
      } on FormatException {
        // nhận về HTML thay vì JSON, thường do sai địa chỉ
        if (response.statusCode < 400) {
          throw const ApiException(0, 'BAD_RESPONSE', 'Dịch vụ tạm thời không khả dụng. Vui lòng thử lại sau.');
        }
      }
    }
    if (response.statusCode >= 400) {
      final error = data['error'];
      throw ApiException(
          response.statusCode,
          error is Map ? '${error['code']}' : 'HTTP_${response.statusCode}',
          error is Map ? '${error['message']}' : 'Có lỗi xảy ra (mã ${response.statusCode}). Vui lòng thử lại sau.',
          data);
    }
    return data;
  }
}
