import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the app icon source carries the SubLinks art and plate layers', () {
    final source = File('assets_source/images/icon/app.svg').readAsStringSync();

    expect(source, contains('<g id="art">'));
    expect(source, contains('<g id="plate-fill">'));
    expect(source, contains('data:image/png;base64,'));
    expect(source, isNot(contains('FlClash')));
  });

  test('the tray sources keep the paper-plane geometry', () {
    for (final name in [
      'glyph',
      'status_1',
      'status_2',
      'status_3',
      'status_4',
    ]) {
      final source = File(
        'assets_source/images/icon/$name.svg',
      ).readAsStringSync();
      expect(source, contains('M210,30 L34,118 L110,146 Z'), reason: name);
      expect(source, contains('M210,30 L118,152 L156,214 Z'), reason: name);
      expect(source, isNot(contains('FlClash')), reason: name);
    }
  });

  test('the macOS icon uses the SubLinks art and plate layers', () {
    const icon = 'macos/Runner/AppIcon.icon';
    final document =
        jsonDecode(File('$icon/icon.json').readAsStringSync())
            as Map<String, dynamic>;
    final layers = {
      for (final group in document['groups'] as List)
        for (final layer in (group as Map)['layers'] as List)
          (layer as Map)['name']: layer,
    };

    expect(layers.keys, ['art', 'plate']);
    for (final name in ['art', 'plate']) {
      expect(layers[name], isNot(contains('image-name-specializations')));
      expect(layers[name]!['image-name'], '$name.png');
      expect(File('$icon/Assets/$name.png').existsSync(), isTrue);
    }
    for (final name in ['art_dark.png', 'plate_dark.png']) {
      expect(File('$icon/Assets/$name').existsSync(), isFalse, reason: name);
    }
  });
}
