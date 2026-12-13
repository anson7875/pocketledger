import 'dart:convert';
import 'dart:io';

import '../../domain/errors.dart';

class RemoteShareCreated {
  const RemoteShareCreated({
    required this.shareId,
    required this.editToken,
    required this.version,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String shareId;
  final String editToken;
  final int version;
  final DateTime updatedAt;
  final DateTime? expiresAt;
}

class RemoteShareFetched {
  const RemoteShareFetched({
    required this.shareId,
    required this.ciphertext,
    required this.iv,
    required this.version,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String shareId;
  final String ciphertext;
  final String iv;
  final int version;
  final DateTime updatedAt;
  final DateTime? expiresAt;
}

class RemoteShareUpdated {
  const RemoteShareUpdated({
    required this.shareId,
    required this.version,
    required this.updatedAt,
    required this.expiresAt,
  });

  final String shareId;
  final int version;
  final DateTime updatedAt;
  final DateTime? expiresAt;
}

abstract class ShareApiClient {
  Future<bool> checkHealth(String serverBaseUrl);

  Future<RemoteShareCreated> createShare({
    required String serverBaseUrl,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
  });

  Future<RemoteShareFetched> getShare({
    required String serverBaseUrl,
    required String shareId,
  });

  Future<RemoteShareUpdated> updateShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
    bool updateExpiry = false,
  });

  Future<void> deleteShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
  });
}

class HttpShareApiClient implements ShareApiClient {
  const HttpShareApiClient({this.timeout = const Duration(seconds: 10)});

  final Duration timeout;

  Uri _endpoint(String baseUrl, String path) {
    final cleaned = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return Uri.parse('$cleaned$path');
  }

  Future<(int statusCode, Map<String, dynamic> body)> _sendJson(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    Map<String, Object?>? jsonBody,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (headers != null) {
        headers.forEach((k, v) => request.headers.set(k, v));
      }
      if (jsonBody != null) {
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.add(utf8.encode(jsonEncode(jsonBody)));
      }
      final response = await request.close().timeout(timeout);
      final raw = await utf8.decodeStream(response).timeout(timeout);
      Map<String, dynamic> decoded = const <String, dynamic>{};
      if (raw.trim().isNotEmpty) {
        final obj = jsonDecode(raw);
        if (obj is Map<String, dynamic>) {
          decoded = obj;
        }
      }
      return (response.statusCode, decoded);
    } on DomainError {
      rethrow;
    } on FormatException catch (exc) {
      throw ValidationError('雲端分享伺服器回應格式無效：${exc.message}');
    } on Object catch (exc) {
      throw ValidationError('無法連線到分享伺服器：$exc');
    } finally {
      client.close();
    }
  }

  Never _throwHttpError(int status, Map<String, dynamic> body, String context) {
    final serverErr = body['error']?.toString();
    if (status == 404) {
      throw NotFoundError(serverErr ?? '找不到此唯讀分享連結（可能已被群主停用、重設或過期）。');
    }
    if (status == 403) {
      throw ConflictError(serverErr ?? '更新權杖驗證失敗，僅限群主本人更新。');
    }
    if (status == 413) {
      throw ValidationError(serverErr ?? '群組快照資料過大，超過伺服器上限。');
    }
    throw ValidationError(serverErr ?? '$context失敗（HTTP $status）。');
  }

  @override
  Future<bool> checkHealth(String serverBaseUrl) async {
    final (status, body) = await _sendJson(
      'GET',
      _endpoint(serverBaseUrl, '/health'),
    );
    if (status != 200) {
      return false;
    }
    return body['ok'] == true;
  }

  @override
  Future<RemoteShareCreated> createShare({
    required String serverBaseUrl,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
  }) async {
    final (status, body) = await _sendJson(
      'POST',
      _endpoint(serverBaseUrl, '/api/shares'),
      jsonBody: {
        'ciphertext': ciphertext,
        'iv': iv,
        'expires_in_days': ?expiresInDays,
      },
    );
    if (status != 201 && status != 200) {
      _throwHttpError(status, body, '建立雲端分享');
    }
    return RemoteShareCreated(
      shareId: body['share_id'] as String,
      editToken: body['edit_token'] as String,
      version: (body['version'] as num?)?.toInt() ?? 1,
      updatedAt: DateTime.parse(body['updated_at'] as String),
      expiresAt: body['expires_at'] != null
          ? DateTime.parse(body['expires_at'] as String)
          : null,
    );
  }

  @override
  Future<RemoteShareFetched> getShare({
    required String serverBaseUrl,
    required String shareId,
  }) async {
    final (status, body) = await _sendJson(
      'GET',
      _endpoint(serverBaseUrl, '/api/shares/${Uri.encodeComponent(shareId)}'),
    );
    if (status != 200) {
      _throwHttpError(status, body, '讀取雲端分享');
    }
    return RemoteShareFetched(
      shareId: body['share_id'] as String,
      ciphertext: body['ciphertext'] as String,
      iv: body['iv'] as String,
      version: (body['version'] as num?)?.toInt() ?? 1,
      updatedAt: DateTime.parse(body['updated_at'] as String),
      expiresAt: body['expires_at'] != null
          ? DateTime.parse(body['expires_at'] as String)
          : null,
    );
  }

  @override
  Future<RemoteShareUpdated> updateShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
    required String ciphertext,
    required String iv,
    int? expiresInDays,
    bool updateExpiry = false,
  }) async {
    final payload = <String, Object?>{
      'ciphertext': ciphertext,
      'iv': iv,
      if (updateExpiry) 'expires_in_days': ?expiresInDays,
    };
    final (status, body) = await _sendJson(
      'PUT',
      _endpoint(serverBaseUrl, '/api/shares/${Uri.encodeComponent(shareId)}'),
      headers: {'X-Edit-Token': editToken},
      jsonBody: payload,
    );
    if (status != 200) {
      _throwHttpError(status, body, '同步雲端分享');
    }
    return RemoteShareUpdated(
      shareId: body['share_id'] as String,
      version: (body['version'] as num?)?.toInt() ?? 1,
      updatedAt: DateTime.parse(body['updated_at'] as String),
      expiresAt: body['expires_at'] != null
          ? DateTime.parse(body['expires_at'] as String)
          : null,
    );
  }

  @override
  Future<void> deleteShare({
    required String serverBaseUrl,
    required String shareId,
    required String editToken,
  }) async {
    final (status, body) = await _sendJson(
      'DELETE',
      _endpoint(serverBaseUrl, '/api/shares/${Uri.encodeComponent(shareId)}'),
      headers: {'X-Edit-Token': editToken},
    );
    if (status != 200 && status != 404) {
      _throwHttpError(status, body, '停用雲端分享');
    }
  }
}
