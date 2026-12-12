/// 背景图（横版剧照 / 横幅）里主体的水平位置：色块按它把背景图挪开，让主体
/// 落在文字与封面之外的空处，而不是一律靠右铺。与设计系统无关（纯数据层）。
///
/// 为什么要它：色块的背景图槽按原比例靠右铺满整高（[FushiCoverBlock]）。这对
/// 16:9 剧照没问题（多数比色块窄，整张都露出来），但 MangaBaka / AniList 的横幅
/// 宽到 3:1～4.75:1、主体多在正中——靠右铺正好把人物压在起始侧渐隐与标题下面，
/// 右半边只剩纯色底（2026-12-12 用户：Horimiya 横幅）。
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'package:fushi/src/utils/misc/image_provider_rgba.dart';

/// 主体分析的缩图长边：3:1 横幅约 160 × 54，够定位、量化开销可忽略。
const int kBackdropSubjectSampleSide = 160;

/// 与底色的 RGB 欧氏距离超过它的像素算前景（JPEG / WebP 压缩噪点与轻微渐变
/// 都在它以内）。
const int kBackdropSubjectTolerance = 40;

/// 边缘像素至少这么多与底色一致才算「纯色 / 简单底上的主体」；低于它是满幅
/// 照片，主体位置说不清，不挪。
const double kBackdropSubjectMinBorderAgreement = 0.6;

/// 一列里前景像素占比低于它视为零：滤掉版权行这类细文字（3:1 缩图里一行字
/// 只占两三个像素高）。
const double kBackdropSubjectMinColumnMass = 0.08;

/// 前景总量占整图的下限 / 上限：太少是空图，太多说明边缘那圈只是暗角 / 边框、
/// 前景铺满全图。
const double kBackdropSubjectMinCoverage = 0.03;
const double kBackdropSubjectMaxCoverage = 0.5;

/// 主体（前景质量 5%～95% 分位）最宽占图宽的比例：再宽就是铺满的场景，按原样
/// 靠右铺。
const double kBackdropSubjectMaxSpan = 0.6;

/// 主体在图里的水平位置（占图宽的比例，0 = 左缘，1 = 右缘）。
@immutable
class BackdropSubject {
  const BackdropSubject({
    required this.center,
    required this.start,
    required this.end,
  }) : assert(start <= center && center <= end);

  /// 前景质量的重心。
  final double center;

  /// 前景质量 5% 分位处（主体左缘）。
  final double start;

  /// 前景质量 95% 分位处（主体右缘）。
  final double end;

  /// 水平镜像（RTL：几何按 LTR 算再整体镜像，图本身不镜像）。
  BackdropSubject get mirrored =>
      BackdropSubject(center: 1 - center, start: 1 - end, end: 1 - start);

  @override
  bool operator ==(Object other) =>
      other is BackdropSubject &&
      other.center == center &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(center, start, end);

  @override
  String toString() => 'BackdropSubject($start–$end, center $center)';
}

/// 非预乘 RGBA 像素（[width] × [height]）→ 主体位置；没有清楚的主体返回 null。
///
/// 底色取四条边像素逐通道的中位数；边缘与底色一致的比例不够
/// （[kBackdropSubjectMinBorderAgreement]）就是满幅照片，返回 null。逐列数与底色
/// 差得远的像素（半透明像素算底色），列质量过低的清零，按列质量求重心与
/// 5% / 95% 分位。前景过少 / 过多、主体过宽同样返回 null。
BackdropSubject? backdropSubjectFromRgba(
  Uint8List rgba,
  int width,
  int height,
) {
  if (width < 8 || height < 4 || rgba.length < width * height * 4) {
    return null;
  }
  final List<int> rs = <int>[];
  final List<int> gs = <int>[];
  final List<int> bs = <int>[];
  void addBorder(int x, int y) {
    final int i = (y * width + x) * 4;
    if (rgba[i + 3] < 128) return;
    rs.add(rgba[i]);
    gs.add(rgba[i + 1]);
    bs.add(rgba[i + 2]);
  }

  for (int x = 0; x < width; x++) {
    addBorder(x, 0);
    addBorder(x, height - 1);
  }
  for (int y = 1; y < height - 1; y++) {
    addBorder(0, y);
    addBorder(width - 1, y);
  }
  if (rs.isEmpty) return null;
  int median(List<int> v) => (v..sort())[v.length ~/ 2];
  final int br = median(rs);
  final int bg = median(gs);
  final int bb = median(bs);
  const int tolerance2 = kBackdropSubjectTolerance * kBackdropSubjectTolerance;
  bool foreground(int i) {
    if (rgba[i + 3] < 128) return false;
    final int dr = rgba[i] - br;
    final int dg = rgba[i + 1] - bg;
    final int db = rgba[i + 2] - bb;
    return dr * dr + dg * dg + db * db > tolerance2;
  }

  int borderAgree = 0;
  for (int k = 0; k < rs.length; k++) {
    final int dr = rs[k] - br;
    final int dg = gs[k] - bg;
    final int db = bs[k] - bb;
    if (dr * dr + dg * dg + db * db <= tolerance2) borderAgree++;
  }
  if (borderAgree / rs.length < kBackdropSubjectMinBorderAgreement) {
    return null;
  }

  final List<double> mass = List<double>.filled(width, 0);
  double total = 0;
  for (int x = 0; x < width; x++) {
    int n = 0;
    for (int y = 0; y < height; y++) {
      if (foreground((y * width + x) * 4)) n++;
    }
    final double m = n / height;
    if (m < kBackdropSubjectMinColumnMass) continue;
    mass[x] = m;
    total += m;
  }
  final double coverage = total / width;
  if (total == 0 ||
      coverage < kBackdropSubjectMinCoverage ||
      coverage > kBackdropSubjectMaxCoverage) {
    return null;
  }
  double weighted = 0;
  double acc = 0;
  double? start;
  double? end;
  for (int x = 0; x < width; x++) {
    weighted += (x + 0.5) * mass[x];
    acc += mass[x];
    if (start == null && acc >= total * 0.05) start = x / width;
    if (end == null && acc >= total * 0.95) end = (x + 1) / width;
  }
  final double center = weighted / total / width;
  final double s = math.min(start ?? 0, center);
  final double e = math.max(end ?? 1, center);
  if (e - s > kBackdropSubjectMaxSpan) return null;
  return BackdropSubject(center: center, start: s, end: e);
}

/// 背景图 → 主体位置的进程内缓存（同一张背景图在首页 / 库页来回切换不重算）。
///
/// 结构同 `CoverColorSchemeCache`：已算好的按最近使用淘汰（LRU，上限
/// [capacity]），正在算的请求共用一个 Future、不计入上限；加载失败 / 没有清楚的
/// 主体都记 null，不再重试。缩图 160 像素长边、逐像素一次距离判断，最多约 2.5
/// 万像素，在 UI isolate 上远低于 1 ms，不另起 isolate。
class BackdropSubjectCache {
  BackdropSubjectCache({this.capacity = 256, this.analyze})
    : assert(capacity > 0);

  /// 最多保留多少个已算好的结果。
  final int capacity;

  /// 分析实现（测试注入）；null = 缩图后 [backdropSubjectFromRgba]。
  final Future<BackdropSubject?> Function(ImageProvider image)? analyze;

  /// 默认实现等图片加载的超时；null = 不设超时（测试套件统一置 null，见
  /// `test/flutter_test_config.dart` 的 `installNoCoverSeedLoadTimeout`）。
  @visibleForTesting
  Duration? loadTimeout = const Duration(seconds: 10);

  // 默认 Map 按插入顺序迭代，命中时删了重插即「最近使用」。
  final Map<ImageProvider, BackdropSubject?> _done =
      <ImageProvider, BackdropSubject?>{};
  final Map<ImageProvider, Future<BackdropSubject?>> _pending =
      <ImageProvider, Future<BackdropSubject?>>{};

  /// 当前缓存的已算好条目数（测试用）。
  @visibleForTesting
  int get length => _done.length;

  /// 已经算过（有没有主体都算）。
  bool isResolved(ImageProvider image) => _done.containsKey(image);

  /// 已算好的结果；没算过 / 没有清楚的主体返回 null。
  BackdropSubject? peek(ImageProvider image) {
    if (!_done.containsKey(image)) return null;
    final BackdropSubject? value = _done.remove(image);
    _done[image] = value;
    return value;
  }

  Future<BackdropSubject?> resolve(ImageProvider image) {
    if (_done.containsKey(image)) {
      return Future<BackdropSubject?>.value(peek(image));
    }
    return _pending[image] ??= _compute(image);
  }

  Future<BackdropSubject?> _compute(ImageProvider image) async {
    BackdropSubject? subject;
    try {
      final Future<BackdropSubject?> Function(ImageProvider image)? inject =
          analyze;
      if (inject != null) {
        subject = await inject(image);
      } else {
        final ImageRgba? sample = await sampleImageProviderRgba(
          image,
          maxSide: kBackdropSubjectSampleSide,
          loadTimeout: loadTimeout,
        );
        subject = sample == null
            ? null
            : backdropSubjectFromRgba(
                sample.pixels,
                sample.width,
                sample.height,
              );
      }
    } on Object {
      subject = null;
    }
    _done[image] = subject;
    while (_done.length > capacity) {
      _done.remove(_done.keys.first);
    }
    _pending.remove(image);
    return subject;
  }

  /// 清空（测试用）。
  @visibleForTesting
  void clear() {
    _done.clear();
    _pending.clear();
  }
}

/// 全局缓存：[FushiCoverBlock] 的背景图槽读它。
final BackdropSubjectCache backdropSubjectCache = BackdropSubjectCache();
