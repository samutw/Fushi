import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/utils/components/fushi_continue_card_row.dart'
    show coverColorSchemeCache;
import 'package:fushi/src/utils/cover_image.dart';
import 'package:fushi/src/utils/cover_provider_epoch.dart';
import 'package:fushi/src/utils/misc/backdrop_subject.dart';
import 'package:fushi/src/utils/misc/image_analysis_cache.dart';
import 'package:material_ui/material_ui.dart';

MemoryImage _image(int id) => MemoryImage(Uint8List.fromList(<int>[id]));

void main() {
  tearDown(CoverProviderEpoch.clear);

  test('同一张图只算一次（含并发请求）；没有结论也记住', () async {
    final Map<ImageProvider, int> calls = <ImageProvider, int>{};
    final MemoryImage a = _image(1);
    final MemoryImage b = _image(2);
    final ImageAnalysisCache<String> cache = ImageAnalysisCache<String>(
      analyze: (ImageProvider image, Duration? _) async {
        calls.update(image, (int n) => n + 1, ifAbsent: () => 1);
        return image == a ? 'a' : null;
      },
    );
    expect(cache.isResolved(a), isFalse);
    expect(
      await Future.wait(<Future<String?>>[cache.resolve(a), cache.resolve(a)]),
      <String?>['a', 'a'],
    );
    expect(await cache.resolve(b), isNull);
    expect(await cache.resolve(b), isNull);
    expect(calls, <ImageProvider, int>{a: 1, b: 1});
    expect(cache.isResolved(b), isTrue);
    expect(cache.peek(a), 'a');
  });

  test('分析抛错记 null、不再重试', () async {
    int calls = 0;
    final ImageAnalysisCache<String> cache = ImageAnalysisCache<String>(
      analyze: (ImageProvider _, Duration? __) async {
        calls++;
        throw StateError('decode failed');
      },
    );
    final MemoryImage a = _image(1);
    expect(await cache.resolve(a), isNull);
    expect(await cache.resolve(a), isNull);
    expect(calls, 1);
  });

  test('超过上限按最近使用淘汰', () async {
    final ImageAnalysisCache<String> cache = ImageAnalysisCache<String>(
      capacity: 2,
      analyze: (ImageProvider _, Duration? __) async => 'x',
    );
    final List<MemoryImage> images = <MemoryImage>[
      for (int i = 0; i < 3; i++) _image(i),
    ];
    await cache.resolve(images[0]);
    await cache.resolve(images[1]);
    cache.peek(images[0]); // 0 变成最近使用，1 最旧。
    await cache.resolve(images[2]);
    expect(cache.length, 2);
    expect(cache.isResolved(images[0]), isTrue);
    expect(cache.isResolved(images[1]), isFalse);
    expect(cache.isResolved(images[2]), isTrue);
  });

  test('evictEverywhere：每个实例都丢掉该图的结果，下次重算', () async {
    int calls = 0;
    final MemoryImage a = _image(1);
    final MemoryImage other = _image(2);
    final List<ImageAnalysisCache<String>> caches =
        <ImageAnalysisCache<String>>[
          for (int i = 0; i < 2; i++)
            ImageAnalysisCache<String>(
              analyze: (ImageProvider _, Duration? __) async => 'v${calls++}',
            ),
        ];
    for (final ImageAnalysisCache<String> c in caches) {
      await c.resolve(a);
      await c.resolve(other);
    }
    CoverProviderEpoch.bump(a);
    ImageAnalysisCache.evictEverywhere(a);
    for (final ImageAnalysisCache<String> c in caches) {
      expect(c.isResolved(a), isFalse);
      expect(c.isResolved(other), isTrue);
    }
    final String? again = await caches.first.resolve(a);
    expect(again, isNotNull);
    expect(caches.first.peek(a), again);
  });

  test('换图时正在算的旧结果作废、不进缓存', () async {
    final Completer<String?> slow = Completer<String?>();
    final ImageAnalysisCache<String> cache = ImageAnalysisCache<String>(
      analyze: (ImageProvider _, Duration? __) => slow.future,
    );
    final MemoryImage a = _image(1);
    final Future<String?> inFlight = cache.resolve(a);
    CoverProviderEpoch.bump(a);
    ImageAnalysisCache.evictEverywhere(a);
    slow.complete('old picture');
    expect(await inFlight, isNull);
    expect(cache.isResolved(a), isFalse);
  });

  testWidgets('evictLocalCoverCache 清掉取色与背景图主体两个缓存', (
    WidgetTester tester,
  ) async {
    final String path = '${Directory.systemTemp.path}/fushi_evict_probe.jpg';
    final ImageProvider image = resizedFileImage(File(path));
    coverColorSchemeCache.debugStoreSeed(image, 0xFF336699);
    backdropSubjectCache.store(
      image,
      const BackdropSubject(center: 0.5, start: 0.4, end: 0.6),
    );
    expect(backdropSubjectCache.isResolved(image), isTrue);
    expect(coverColorSchemeCache.peek(image, Brightness.light), isNotNull);

    await tester.runAsync(() => evictLocalCoverCache(path));

    expect(backdropSubjectCache.isResolved(image), isFalse);
    expect(coverColorSchemeCache.peek(image, Brightness.light), isNull);
  });
}
