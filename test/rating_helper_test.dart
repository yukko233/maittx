import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/services/song/rating_helper.dart';

void main() {
  group('RatingHelper.calculateDxRating', () {
    test('AP / AP+ 计入单曲 Rating +1 加成', () {
      final base = RatingHelper.calculateDxRating(13.0, 100.0);
      expect(base, greaterThan(0));
      expect(
        RatingHelper.calculateDxRating(13.0, 100.0, fc: 'ap'),
        base + 1,
      );
      expect(
        RatingHelper.calculateDxRating(13.0, 100.0, fc: 'APP'),
        base + 1,
      );
      expect(
        RatingHelper.calculateDxRating(13.0, 100.0, fc: 'ap'),
        RatingHelper.calculateDxRating(13.0, 100.0, fc: 'app'),
      );
    });

    test('非 AP 状态不加成', () {
      final base = RatingHelper.calculateDxRating(13.0, 100.0);
      for (final fc in const ['', 'fc', 'fcp', 'fs', 'fsp', null]) {
        expect(
          RatingHelper.calculateDxRating(13.0, 100.0, fc: fc),
          base,
        );
      }
    });

    test('达成率超过 100.5% 按 100.5% 计算', () {
      expect(
        RatingHelper.calculateDxRating(13.0, 101.0),
        RatingHelper.calculateDxRating(13.0, 100.5),
      );
    });
  });
}
