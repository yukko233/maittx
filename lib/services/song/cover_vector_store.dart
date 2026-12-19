import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// 单条量化后的封面特征向量（L2 归一化后按每向量最大绝对值量化为 Int8）。
class QuantizedCoverVector {
  final double scale;
  final Int8List values;

  const QuantizedCoverVector({
    required this.scale,
    required this.values,
  });

  int get dimension => values.length;

  /// 从未归一化或已归一化的浮点特征向量构建量化向量。
  factory QuantizedCoverVector.fromFloat32(Float32List raw) {
    final normalized = l2Normalize(raw);
    double maxAbs = 0.0;
    for (int i = 0; i < normalized.length; i++) {
      final a = normalized[i].abs();
      if (a > maxAbs) maxAbs = a;
    }

    final values = Int8List(normalized.length);
    if (maxAbs <= 1e-12) {
      return QuantizedCoverVector(scale: 0.0, values: values);
    }

    final scale = maxAbs / 127.0;
    final invScale = 127.0 / maxAbs;
    for (int i = 0; i < normalized.length; i++) {
      values[i] = (normalized[i] * invScale).round().clamp(-127, 127);
    }
    return QuantizedCoverVector(scale: scale, values: values);
  }

  /// 与 L2 归一化浮点查询向量计算余弦相似度（范围 [-1, 1]）。
  double cosineSimilarityWith(Float32List normalizedQuery) {
    if (scale == 0.0 || normalizedQuery.length != values.length) {
      return 0.0;
    }
    double dot = 0.0;
    for (int i = 0; i < values.length; i++) {
      dot += normalizedQuery[i] * values[i];
    }
    return (dot * scale).clamp(-1.0, 1.0);
  }

  /// 对浮点向量做 L2 归一化。
  static Float32List l2Normalize(Float32List vector) {
    double sumSq = 0.0;
    for (int i = 0; i < vector.length; i++) {
      final v = vector[i];
      sumSq += v * v;
    }
    final out = Float32List(vector.length);
    if (sumSq <= 1e-12) {
      return out;
    }
    final invNorm = 1.0 / math.sqrt(sumSq);
    for (int i = 0; i < vector.length; i++) {
      out[i] = vector[i] * invNorm;
    }
    return out;
  }
}

/// 封面向量检索命中项（按 imageUrl 聚合）。
class CoverVectorMatch {
  final String imageUrl;
  final double similarity;

  const CoverVectorMatch({
    required this.imageUrl,
    required this.similarity,
  });
}

/// 本地封面特征向量二进制索引仓库（纯 Dart 实现，便于持久化与单元测试）。
///
/// 二进制格式（Little Endian）：
/// - 4 bytes: Magic "MCVI"
/// - 4 bytes: uint32 formatVersion (1)
/// - 4 bytes: uint32 modelVersion
/// - 4 bytes: uint32 embeddingDim
/// - 4 bytes: uint32 entryCount
/// - Repeated entryCount times:
///   - 2 bytes: uint16 urlUtf8ByteLength
///   - N bytes: url UTF-8 bytes
///   - 4 bytes: float32 scale
///   - embeddingDim bytes: int8 quantized vector
class CoverVectorIndexStore {
  static const List<int> _magic = [0x4D, 0x43, 0x56, 0x49]; // "MCVI"
  static const int formatVersion = 1;

  final int modelVersion;
  int _embeddingDim = 0;
  final Map<String, QuantizedCoverVector> _vectors = {};

  CoverVectorIndexStore({required this.modelVersion});

  int get embeddingDim => _embeddingDim;
  int get length => _vectors.length;
  bool get isEmpty => _vectors.isEmpty;

  bool containsUrl(String imageUrl) => _vectors.containsKey(imageUrl);

  void putVector(String imageUrl, Float32List rawVector) {
    if (imageUrl.isEmpty || rawVector.isEmpty) return;
    if (_embeddingDim == 0) {
      _embeddingDim = rawVector.length;
    } else if (_embeddingDim != rawVector.length) {
      // 维度不一致时清空旧索引防止混用
      _vectors.clear();
      _embeddingDim = rawVector.length;
    }
    _vectors[imageUrl] = QuantizedCoverVector.fromFloat32(rawVector);
  }

  void clear() {
    _vectors.clear();
    _embeddingDim = 0;
  }

  /// 支持多查询视角（例如整图 + 自动裁剪的上半部分封面），对每张封面取最高余弦相似度。
  List<CoverVectorMatch> searchTopK(
    List<Float32List> queryVectors, {
    int topK = 15,
    double minSimilarity = 0.25,
  }) {
    if (_vectors.isEmpty || queryVectors.isEmpty || _embeddingDim == 0) {
      return const [];
    }

    final normalizedQueries = queryVectors
        .where((v) => v.length == _embeddingDim)
        .map(QuantizedCoverVector.l2Normalize)
        .toList(growable: false);

    if (normalizedQueries.isEmpty) {
      return const [];
    }

    final List<CoverVectorMatch> matches = [];
    for (final entry in _vectors.entries) {
      double bestSim = -1.0;
      for (final q in normalizedQueries) {
        final sim = entry.value.cosineSimilarityWith(q);
        if (sim > bestSim) {
          bestSim = sim;
        }
      }
      if (bestSim >= minSimilarity) {
        matches.add(CoverVectorMatch(imageUrl: entry.key, similarity: bestSim));
      }
    }

    matches.sort((a, b) => b.similarity.compareTo(a.similarity));
    if (matches.length > topK) {
      return matches.sublist(0, topK);
    }
    return matches;
  }

  /// 序列化为二进制字节流。
  Uint8List encodeToBytes() {
    final builder = BytesBuilder(copy: false);
    final header = ByteData(20);
    for (int i = 0; i < 4; i++) {
      header.setUint8(i, _magic[i]);
    }
    header.setUint32(4, formatVersion, Endian.little);
    header.setUint32(8, modelVersion, Endian.little);
    header.setUint32(12, _embeddingDim, Endian.little);
    header.setUint32(16, _vectors.length, Endian.little);
    builder.add(header.buffer.asUint8List());

    final lenBuf = ByteData(2);
    final scaleBuf = ByteData(4);
    for (final entry in _vectors.entries) {
      final urlBytes = utf8.encode(entry.key);
      if (urlBytes.length > 65535) continue;
      lenBuf.setUint16(0, urlBytes.length, Endian.little);
      builder.add(Uint8List.fromList(lenBuf.buffer.asUint8List()));
      builder.add(urlBytes);

      scaleBuf.setFloat32(0, entry.value.scale, Endian.little);
      builder.add(Uint8List.fromList(scaleBuf.buffer.asUint8List()));
      builder.add(entry.value.values.buffer.asUint8List(
        entry.value.values.offsetInBytes,
        entry.value.values.lengthInBytes,
      ));
    }

    return builder.toBytes();
  }

  /// 从二进制字节流加载（校验魔数与模型版本，不匹配时返回 false 并保持空库）。
  bool decodeFromBytes(Uint8List bytes) {
    if (bytes.length < 20) return false;
    for (int i = 0; i < 4; i++) {
      if (bytes[i] != _magic[i]) return false;
    }

    final data = ByteData.sublistView(bytes);
    final ver = data.getUint32(4, Endian.little);
    final savedModelVer = data.getUint32(8, Endian.little);
    final dim = data.getUint32(12, Endian.little);
    final count = data.getUint32(16, Endian.little);

    if (ver != formatVersion || savedModelVer != modelVersion || dim <= 0) {
      return false;
    }

    final loaded = <String, QuantizedCoverVector>{};
    int offset = 20;
    for (int i = 0; i < count; i++) {
      if (offset + 2 > bytes.length) return false;
      final urlLen = data.getUint16(offset, Endian.little);
      offset += 2;

      if (offset + urlLen + 4 + dim > bytes.length) return false;
      final url = utf8.decode(bytes.sublist(offset, offset + urlLen));
      offset += urlLen;

      final scale = data.getFloat32(offset, Endian.little);
      offset += 4;

      final vec = Int8List(dim);
      for (int j = 0; j < dim; j++) {
        vec[j] = data.getInt8(offset + j);
      }
      offset += dim;

      loaded[url] = QuantizedCoverVector(scale: scale, values: vec);
    }

    _vectors
      ..clear()
      ..addAll(loaded);
    _embeddingDim = dim;
    return true;
  }

  Future<bool> loadFromFile(File file) async {
    if (!await file.exists()) return false;
    try {
      final bytes = await file.readAsBytes();
      return decodeFromBytes(bytes);
    } catch (_) {
      return false;
    }
  }

  Future<void> saveToFile(File file) async {
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final tmpFile = File('${file.path}.tmp');
    await tmpFile.writeAsBytes(encodeToBytes(), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmpFile.rename(file.path);
  }
}
