/// 按 [ImageProvider] 缓存一张图的派生分析结果（封面取色种子、背景图主体位置…）
/// 的唯一一份实现。与设计系统无关（纯数据层）。
///
/// 每个实例在构造时登记进 [ImageAnalysisCache.evictEverywhere]：同路径覆盖写图
/// 后的 `evictLocalCoverCache` 一次清掉所有这类缓存里该图的结果，新加的缓存只要
/// 用这个类就不会漏清（此前的封面取色缓存就漏了：换封面后卡面一直是旧封面的色，
/// 直到重启）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'package:fushi/src/utils/cover_provider_epoch.dart';

/// 分析一张图；[loadTimeout] 是等图片加载的超时（null = 不设）。返回 null =
/// 「没有结论」（无可用像素、没有清楚的主体…），同样会被记住。
typedef ImageAnalysis<T extends Object> =
    Future<T?> Function(ImageProvider image, Duration? loadTimeout);

/// 已算好的按最近使用淘汰（LRU，上限 [capacity]）；正在算的请求共用一个 Future，
/// 不计入上限（同一时刻在屏的卡片数量本身有限）。分析抛错记 null、不再重试。
///
/// 换图：[evict] 丢掉已算好的与正在算的；正在算的那份回来时按 [CoverProviderEpoch]
/// 校验（开算时记下代际号，回来时不一致 = 期间换过图），作废、不进缓存，与
/// `CoverProbeMemo` 同一口径。
class ImageAnalysisCache<T extends Object> {
  ImageAnalysisCache({required ImageAnalysis<T> analyze, this.capacity = 256})
    : assert(capacity > 0),
      _analyze = analyze {
    _instances.add(WeakReference<ImageAnalysisCache<Object>>(this));
  }

  /// 所有实例（弱引用：测试里临时建的缓存不被这张表留住）。
  static final List<WeakReference<ImageAnalysisCache<Object>>> _instances =
      <WeakReference<ImageAnalysisCache<Object>>>[];

  /// 换图后清掉每个缓存里 [provider] 的结果（`evictLocalCoverCache` 调）。
  /// 调用方须先推进 [CoverProviderEpoch]，让飞行中的旧结果作废。
  static void evictEverywhere(ImageProvider provider) {
    _instances.removeWhere(
      (WeakReference<ImageAnalysisCache<Object>> r) => r.target == null,
    );
    for (final WeakReference<ImageAnalysisCache<Object>> ref in _instances) {
      ref.target?.evict(provider);
    }
  }

  final ImageAnalysis<T> _analyze;

  /// 最多保留多少个已算好的结果。
  final int capacity;

  /// 等图片加载的超时；null = 不设超时。
  ///
  /// 缓存是进程级的，按设计不随页面销毁。组件测试跑在 FakeAsync 里，真实图永远
  /// 加载不完，10 秒超时定时器会挂到 widget 树销毁之后（`A Timer is still
  /// pending`）。测试套件统一置 null（`test/flutter_test_config.dart` 的
  /// `installNoCoverSeedLoadTimeout`）：加载不完的请求只是一直挂着。
  @visibleForTesting
  Duration? loadTimeout = const Duration(seconds: 10);

  // 默认 Map 按插入顺序迭代，命中时删了重插即「最近使用」。
  final Map<ImageProvider, T?> _done = <ImageProvider, T?>{};
  final Map<ImageProvider, Future<T?>> _pending = <ImageProvider, Future<T?>>{};

  /// 当前缓存的已算好条目数（测试用）。
  @visibleForTesting
  int get length => _done.length;

  /// 已经算过（有没有结论都算）。
  bool isResolved(ImageProvider image) => _done.containsKey(image);

  /// 已算好的结果；没算过 / 没有结论返回 null。
  T? peek(ImageProvider image) {
    if (!_done.containsKey(image)) return null;
    final T? value = _done.remove(image);
    _done[image] = value;
    return value;
  }

  /// 结果（已算好直接给，否则算一次；并发请求共用一份）。
  Future<T?> resolve(ImageProvider image) {
    if (_done.containsKey(image)) return Future<T?>.value(peek(image));
    return _pending[image] ??= _compute(image);
  }

  Future<T?> _compute(ImageProvider image) async {
    final int epoch = CoverProviderEpoch.of(image);
    T? value;
    try {
      value = await _analyze(image, loadTimeout);
    } on Object {
      value = null;
    }
    final bool current = CoverProviderEpoch.of(image) == epoch;
    if (current) {
      store(image, value);
      _pending.remove(image);
    }
    return current ? value : null;
  }

  /// 直接写入一条结果（测试用；正常路径经 [resolve]）。
  @visibleForTesting
  void store(ImageProvider image, T? value) {
    _done.remove(image);
    _done[image] = value;
    while (_done.length > capacity) {
      _done.remove(_done.keys.first);
    }
  }

  /// 丢掉 [image] 已算好的与正在算的结果（换图后由 [evictEverywhere] 调）。
  void evict(ImageProvider image) {
    _done.remove(image);
    _pending.remove(image);
  }

  /// 清空（测试用）。
  @visibleForTesting
  void clear() {
    _done.clear();
    _pending.clear();
  }
}
