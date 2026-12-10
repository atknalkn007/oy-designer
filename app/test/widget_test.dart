import 'package:flutter_test/flutter_test.dart';
import 'package:oy_designer/oy_designer.dart';

void main() {
  test('Standalone app imports oy_designer public entrypoint cleanly', () {
    const params = OrthoticParams();
    expect(params.footLengthMm, greaterThan(0));
  });
}
