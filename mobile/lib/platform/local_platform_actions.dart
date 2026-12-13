import 'dart:async';

import 'package:flutter/services.dart';

import '../domain/errors.dart';

/// Zero-permission OS-scoped actions for contact display-name picking, local file
/// import/export, plain-text sharing, offline QR scanning, and deep links.
abstract interface class LocalPlatformActions {
  /// Open OS Contact Picker and return only the chosen contact's display name,
  /// or `null` if cancelled. Never stores phone numbers or email addresses.
  Future<String?> pickContactName();

  /// Prompt OS file-save sheet and write [content] (UTF-8) to the chosen location.
  /// Returns `true` if saved, `false` if cancelled.
  Future<bool> saveTextFile({
    required String filename,
    required String mimeType,
    required String content,
  });

  /// Prompt OS document picker and read the selected text/JSON file into memory,
  /// or return `null` if cancelled.
  Future<String?> pickTextFile({
    List<String> mimeTypes = const ['application/json', 'text/plain'],
  });

  /// Open OS share sheet with plain [text].
  Future<void> shareText({required String text, String? subject});

  /// Scan a QR code in-memory via the native camera and return its payload text,
  /// or `null` if cancelled.
  Future<String?> scanQrCode();

  /// Return the initial `pocketledger://share?url=...` link if the app was cold-started by one.
  Future<String?> getInitialDeepLink();

  /// Stream of incoming `pocketledger://share?url=...` deep links while the app is running.
  Stream<String> get deepLinkStream;
}

class MethodChannelLocalPlatformActions implements LocalPlatformActions {
  MethodChannelLocalPlatformActions() {
    _channel.setMethodCallHandler(_handleIncomingCall);
  }

  static const MethodChannel _channel =
      MethodChannel('pocketledger/local_files');
  static final StreamController<String> _deepLinkController =
      StreamController<String>.broadcast();

  Future<void> _handleIncomingCall(MethodCall call) async {
    if (call.method == 'onDeepLink') {
      final raw = call.arguments?.toString().trim();
      if (raw != null && raw.isNotEmpty) {
        _deepLinkController.add(raw);
      }
    }
  }

  @override
  Future<String?> pickContactName() async {
    try {
      final raw = await _channel.invokeMethod<String>('pickContactName');
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on PlatformException catch (exc) {
      throw ValidationError(exc.message ?? '無法從聯絡人選取名稱，請手動輸入。');
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援系統聯絡人選擇器，請手動輸入成員名稱。');
    }
  }

  @override
  Future<bool> saveTextFile({
    required String filename,
    required String mimeType,
    required String content,
  }) async {
    try {
      final saved = await _channel.invokeMethod<bool>('saveTextFile', {
        'filename': filename,
        'mimeType': mimeType,
        'content': content,
      });
      return saved ?? false;
    } on PlatformException catch (exc) {
      throw ValidationError(exc.message ?? '匯出檔案失敗。');
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援匯出檔案，請改用複製內容。');
    }
  }

  @override
  Future<String?> pickTextFile({
    List<String> mimeTypes = const ['application/json', 'text/plain'],
  }) async {
    try {
      return await _channel.invokeMethod<String>('pickTextFile', {
        'mimeTypes': mimeTypes,
      });
    } on PlatformException catch (exc) {
      throw ValidationError(exc.message ?? '讀取檔案失敗。');
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援檔案選擇器，請改用「貼上 JSON 還原」。');
    }
  }

  @override
  Future<void> shareText({required String text, String? subject}) async {
    try {
      await _channel.invokeMethod<void>('shareText', {
        'text': text,
        'subject': subject,
      });
    } on PlatformException catch (exc) {
      throw ValidationError(exc.message ?? '開啟系統分享失敗。');
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援系統分享，請改用複製文字。');
    }
  }

  @override
  Future<String?> scanQrCode() async {
    try {
      final raw = await _channel.invokeMethod<String>('scanQrCode');
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on PlatformException catch (exc) {
      throw ValidationError(exc.message ?? '開啟相機掃描 QR Code 失敗，請改用貼上連結。');
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援 QR Code 掃描，請直接貼上分享連結。');
    }
  }

  @override
  Future<String?> getInitialDeepLink() async {
    try {
      final raw = await _channel.invokeMethod<String>('getInitialDeepLink');
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on Object {
      return null;
    }
  }

  @override
  Stream<String> get deepLinkStream => _deepLinkController.stream;
}
