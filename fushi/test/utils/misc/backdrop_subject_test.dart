import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/utils/misc/backdrop_subject.dart';
import 'package:material_ui/material_ui.dart';

/// 纯色底 [bg] 上画若干实心竖块（[blocks]：列区间 [from, to)、行区间
/// [top, bottom)），非预乘 RGBA。
Uint8List _canvas(
  int width,
  int height, {
  int bg = 0xFFFF2D78,
  List<(int from, int to, int top, int bottom, int color)> blocks =
      const <(int, int, int, int, int)>[],
}) {
  final Uint8List out = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      int c = bg;
      for (final (int from, int to, int top, int bottom, int color) b
          in blocks) {
        if (x >= b.$1 && x < b.$2 && y >= b.$3 && y < b.$4) c = b.$5;
      }
      final int i = (y * width + x) * 4;
      out[i] = (c >> 16) & 0xFF;
      out[i + 1] = (c >> 8) & 0xFF;
      out[i + 2] = c & 0xFF;
      out[i + 3] = (c >> 24) & 0xFF;
    }
  }
  return out;
}

void main() {
  group('backdropSubjectFromRgba', () {
    test('纯色横幅正中的人物：重心与左右缘落在人物上', () {
      // 3:1 横幅缩图（160 × 54），人物占 58～92 列、上沿到底；Horimiya 横幅的形状。
      final BackdropSubject? s = backdropSubjectFromRgba(
        _canvas(
          160,
          54,
          blocks: <(int, int, int, int, int)>[(58, 92, 4, 54, 0xFF2B3A4A)],
        ),
        160,
        54,
      );
      expect(s, isNotNull);
      expect(s!.center, moreOrLessEquals(75 / 160, epsilon: 0.01));
      expect(s.start, inInclusiveRange(58 / 160 - 0.01, 60 / 160));
      expect(s.end, inInclusiveRange(90 / 160, 92 / 160 + 0.01));
    });

    test('角落的版权行（一行细字）不算主体，也不拉偏重心', () {
      final BackdropSubject? s = backdropSubjectFromRgba(
        _canvas(
          160,
          54,
          blocks: <(int, int, int, int, int)>[
            (58, 92, 4, 54, 0xFF2B3A4A),
            (136, 158, 1, 3, 0xFFFFFFFF),
          ],
        ),
        160,
        54,
      );
      expect(s, isNotNull);
      expect(s!.center, moreOrLessEquals(75 / 160, epsilon: 0.01));
      expect(s.end, lessThan(0.6));
    });

    test('满幅照片（边缘没有一致的底色）：没有清楚的主体', () {
      final math.Random random = math.Random(7);
      final Uint8List noise = Uint8List(160 * 90 * 4);
      for (int i = 0; i < noise.length; i += 4) {
        noise[i] = random.nextInt(256);
        noise[i + 1] = random.nextInt(256);
        noise[i + 2] = random.nextInt(256);
        noise[i + 3] = 255;
      }
      expect(backdropSubjectFromRgba(noise, 160, 90), isNull);
    });

    test('纯色空图、前景铺满、主体过宽、透明图：一律 null', () {
      expect(backdropSubjectFromRgba(_canvas(160, 54), 160, 54), isNull);
      // 边框一圈是底色，里面整块是前景（暗角 / 边框式剧照）。
      expect(
        backdropSubjectFromRgba(
          _canvas(
            160,
            54,
            blocks: <(int, int, int, int, int)>[(2, 158, 2, 52, 0xFF203040)],
          ),
          160,
          54,
        ),
        isNull,
      );
      // 两个分在两端的小块：前景不多，但跨度超过 [kBackdropSubjectMaxSpan]。
      expect(
        backdropSubjectFromRgba(
          _canvas(
            160,
            54,
            blocks: <(int, int, int, int, int)>[
              (8, 22, 10, 54, 0xFF203040),
              (138, 152, 10, 54, 0xFF203040),
            ],
          ),
          160,
          54,
        ),
        isNull,
      );
      expect(
        backdropSubjectFromRgba(_canvas(160, 54, bg: 0x00000000), 160, 54),
        isNull,
      );
    });

    test('像素不够 / 尺寸不对：null，不抛', () {
      expect(backdropSubjectFromRgba(Uint8List(16), 160, 54), isNull);
      expect(backdropSubjectFromRgba(_canvas(4, 4), 4, 4), isNull);
    });
  });

  test('mirrored：左右缘对调、重心镜像', () {
    const BackdropSubject s = BackdropSubject(
      center: 0.4,
      start: 0.3,
      end: 0.6,
    );
    expect(
      s.mirrored,
      const BackdropSubject(center: 0.6, start: 0.4, end: 0.7),
    );
  });

  group('BackdropSubjectCache', () {
    const BackdropSubject subject = BackdropSubject(
      center: 0.5,
      start: 0.4,
      end: 0.6,
    );

    test('同一张图只算一次（含并发请求）；没有主体也记住', () async {
      final Map<ImageProvider, int> calls = <ImageProvider, int>{};
      final MemoryImage a = MemoryImage(Uint8List.fromList(<int>[1]));
      final MemoryImage b = MemoryImage(Uint8List.fromList(<int>[2]));
      final BackdropSubjectCache cache = BackdropSubjectCache(
        analyze: (ImageProvider image) async {
          calls.update(image, (int n) => n + 1, ifAbsent: () => 1);
          return image == a ? subject : null;
        },
      );
      expect(cache.isResolved(a), isFalse);
      final List<BackdropSubject?> both = await Future.wait(
        <Future<BackdropSubject?>>[cache.resolve(a), cache.resolve(a)],
      );
      expect(both, <BackdropSubject?>[subject, subject]);
      expect(await cache.resolve(b), isNull);
      expect(await cache.resolve(b), isNull);
      expect(calls, <ImageProvider, int>{a: 1, b: 1});
      expect(cache.isResolved(b), isTrue);
      expect(cache.peek(a), subject);
    });

    test('分析抛错记 null、不再重试', () async {
      int calls = 0;
      final BackdropSubjectCache cache = BackdropSubjectCache(
        analyze: (ImageProvider _) async {
          calls++;
          throw StateError('decode failed');
        },
      );
      final MemoryImage a = MemoryImage(Uint8List.fromList(<int>[1]));
      expect(await cache.resolve(a), isNull);
      expect(await cache.resolve(a), isNull);
      expect(calls, 1);
    });

    test('超过上限按最近使用淘汰', () async {
      final BackdropSubjectCache cache = BackdropSubjectCache(
        capacity: 2,
        analyze: (ImageProvider _) async => subject,
      );
      final List<MemoryImage> images = <MemoryImage>[
        for (int i = 0; i < 3; i++) MemoryImage(Uint8List.fromList(<int>[i])),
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

    testWidgets('默认实现：真实解码 → 缩图 → 定位', (WidgetTester tester) async {
      final BackdropSubject? s = await tester.runAsync<BackdropSubject?>(
        () async {
          // 960 × 320（3:1）粉底，人物在 360～540 列。
          final ui.PictureRecorder recorder = ui.PictureRecorder();
          Canvas(recorder)
            ..drawRect(
              const Rect.fromLTWH(0, 0, 960, 320),
              Paint()..color = const Color(0xFFFF2D78),
            )
            ..drawRect(
              const Rect.fromLTWH(360, 30, 180, 290),
              Paint()..color = const Color(0xFF2B3A4A),
            );
          final ui.Image image = await recorder.endRecording().toImage(
            960,
            320,
          );
          final ByteData? png = await image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          image.dispose();
          final BackdropSubjectCache cache = BackdropSubjectCache()
            ..loadTimeout = null;
          return cache.resolve(MemoryImage(png!.buffer.asUint8List()));
        },
      );
      expect(s, isNotNull);
      expect(s!.center, moreOrLessEquals(450 / 960, epsilon: 0.015));
    });
  });
}
