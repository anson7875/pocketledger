import 'package:flutter/services.dart';

import '../../domain/errors.dart';
import '../../domain/ocr_grouping.dart';

/// Abstract interface for on-device zero-disk-retention receipt OCR.
abstract interface class OfflineOcrScanner {
  /// Launch native camera capture in memory and return recognized [OcrBox]es,
  /// or `null` if the user cancelled.
  Future<List<OcrBox>?> scanFromCamera();

  /// Pick an image via OS gallery picker, stream into memory for OCR, and return
  /// recognized [OcrBox]es, or `null` if the user cancelled.
  Future<List<OcrBox>?> scanFromGallery();
}

class MethodChannelOfflineOcrScanner implements OfflineOcrScanner {
  const MethodChannelOfflineOcrScanner();

  static const MethodChannel _channel =
      MethodChannel('pocketledger/offline_ocr');

  @override
  Future<List<OcrBox>?> scanFromCamera() => _invokeScan('scanFromCamera');

  @override
  Future<List<OcrBox>?> scanFromGallery() => _invokeScan('scanFromGallery');

  Future<List<OcrBox>?> _invokeScan(String method) async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(method);
      if (raw == null) {
        return null;
      }
      final boxes = <OcrBox>[];
      for (final item in raw) {
        if (item is! Map<Object?, Object?>) {
          continue;
        }
        final text = (item['text'] as String?)?.trim() ?? '';
        if (text.isEmpty) {
          continue;
        }
        boxes.add(
          OcrBox(
            text: text,
            xLeft: (item['xLeft'] as num?)?.toDouble() ?? 0.0,
            xRight: (item['xRight'] as num?)?.toDouble(),
            yCenter: (item['yCenter'] as num?)?.toDouble() ?? 0.0,
            height: (item['height'] as num?)?.toDouble() ?? 12.0,
            score: (item['score'] as num?)?.toDouble() ?? 0.95,
          ),
        );
      }
      return boxes;
    } on PlatformException catch (exc) {
      final msg = switch (exc.code) {
        'PERMISSION_DENIED' => '尚未取得相機權限，請於系統設定允許相機存取，或改用相簿選圖／貼上文字。',
        'CAMERA_UNAVAILABLE' => '目前裝置無法使用相機（例如模擬器），請改用「相簿選圖」或「貼上收據文字」。',
        'OCR_BUSY' => '正在進行另一筆收據辨識，請稍候。',
        _ => exc.message ?? '本地 OCR 辨識失敗，請重試或改用貼上文字模式。',
      };
      throw ValidationError(msg);
    } on MissingPluginException {
      throw const ValidationError('目前平台不支援原生離線相機 OCR，請改用「貼上收據文字」。');
    }
  }
}
