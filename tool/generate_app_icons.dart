import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'generate_status_icons.dart' as status_icons;
import 'src/icons/ico.dart';

const _source = 'assets_source/images/icon/app.svg';
const _res = 'android/app/src/main/res';
const _macIcon = 'macos/Runner/AppIcon.icon';
const _touchIconPx = 180.0;
const _iconPx = 512;
const _macIconPx = 1024;
const _adaptiveArtPx = 432;
const _playStorePx = 512;

// The adaptive foreground carries the art smaller than the launcher icon: the
// phone art fills about half the 432 px canvas, the TV art a third more.
const _adaptiveArtScale = 0.505;
const _tvArtScale = 0.668;

const _densities = {
  'mdpi': 1.0,
  'hdpi': 1.5,
  'xhdpi': 2.0,
  'xxhdpi': 3.0,
  'xxxhdpi': 4.0,
};

Future<void> main() async {
  for (final tool in ['rsvg-convert', 'cwebp']) {
    if ((await Process.run('which', [tool])).exitCode != 0) {
      stderr.writeln('$tool is required (librsvg and webp).');
      exitCode = 1;
      return;
    }
  }
  final source = File(_source).readAsStringSync();
  final icon = _AppIcon.parse(source);
  final temp = await Directory.systemTemp.createTemp('app_icons_');
  final out = _Output(icon, temp);
  try {
    await out.png(
      'assets/images/icon.png',
      icon.document(_iconPx, _iconPx, icon.art(_iconPx)),
    );
    final ico = buildIco([
      for (final size in icoSizes)
        IcoEntry(
          size: size,
          png: await out.render(icon.document(size, size, icon.art(size))),
        ),
    ]);
    for (final path in [
      'assets/images/icon.ico',
      'windows/runner/resources/app_icon.ico',
    ]) {
      File(path).writeAsBytesSync(ico);
      stdout.writeln('Generated $path');
    }

    await _writeMacIcon(icon, out);
    await out.png(
      'site/icon.png',
      icon.document(_touchIconPx, _touchIconPx, icon.flattened(_touchIconPx)),
    );

    _writePlate('$_res/drawable/ic_launcher_plate.xml');
    _writeSplashColor('$_res/values/ic_launcher_background.xml');
    await out.webp(
      '$_res/drawable-xxxhdpi/ic_launcher_art.webp',
      icon.document(
        _adaptiveArtPx,
        _adaptiveArtPx,
        icon.scaledArt(_adaptiveArtPx, _adaptiveArtScale),
      ),
    );
    await out.webp(
      '$_res/drawable-xxxhdpi/ic_launcher_art_tv.webp',
      icon.document(
        _adaptiveArtPx,
        _adaptiveArtPx,
        icon.scaledArt(_adaptiveArtPx, _tvArtScale),
      ),
    );
    _writeForeground(
      '$_res/drawable/ic_launcher_foreground.xml',
      '@drawable/ic_launcher_art',
    );
    _writeForeground(
      '$_res/drawable/ic_launcher_foreground_tv.xml',
      '@drawable/ic_launcher_art_tv',
    );
    _writeMonochrome('$_res/drawable/ic_launcher_monochrome.xml');

    for (final MapEntry(key: density, value: scale) in _densities.entries) {
      final size = 48 * scale;
      await out.png(
        '$_res/mipmap-$density/ic_launcher.png',
        icon.document(size, size, icon.art(size)),
      );
      await out.png(
        '$_res/mipmap-$density/ic_launcher_round.png',
        icon.document(size, size, icon.art(size)),
      );
      final tv = 80 * scale;
      await out.webp(
        '$_res/mipmap-television-$density/ic_launcher.webp',
        icon.document(tv, tv, icon.art(tv)),
      );
    }

    await out.png(
      'android/app/src/main/ic_launcher-playstore.png',
      icon.document(_playStorePx, _playStorePx, icon.art(_playStorePx)),
    );
  } finally {
    await temp.delete(recursive: true);
  }

  await status_icons.main();
}

Future<void> _writeMacIcon(_AppIcon icon, _Output out) async {
  Directory('$_macIcon/Assets').createSync(recursive: true);
  await out.png(
    '$_macIcon/Assets/art.png',
    icon.document(_macIconPx, _macIconPx, icon.art(_macIconPx)),
  );
  await out.png(
    '$_macIcon/Assets/plate.png',
    icon.document(_macIconPx, _macIconPx, icon.layer('plate-fill', _macIconPx)),
  );
  File('$_macIcon/icon.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({
      'groups': [
        for (final name in ['art', 'plate']) {
            'layers': [
              {'glass': false, 'image-name': '$name.png', 'name': name},
            ],
            'shadow': {'kind': 'none', 'opacity': 0},
            'specular': false,
            'translucency': {'enabled': false, 'value': 0.5},
          },
      ],
      'supported-platforms': {
        'squares': ['macOS'],
      },
    })}\n',
  );
  stdout.writeln('Generated $_macIcon/icon.json');
}

void _writePlate(String path) {
  File(path).writeAsStringSync(
    '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
    '    android:width="108dp"\n'
    '    android:height="108dp"\n'
    '    android:viewportWidth="240"\n'
    '    android:viewportHeight="240">\n'
    '    <path\n'
    '        android:fillColor="#00000000"\n'
    '        android:pathData="M0,0h240v240h-240z" />\n'
    '</vector>\n',
  );
  stdout.writeln('Generated $path');
}

void _writeSplashColor(String path) {
  File(path).writeAsStringSync(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<resources>\n'
    '    <color name="ic_launcher_background">#FFFFFF</color>\n'
    '</resources>\n',
  );
  stdout.writeln('Generated $path');
}

void _writeForeground(String path, String drawable) {
  File(path).writeAsStringSync(
    '<inset xmlns:android="http://schemas.android.com/apk/res/android"\n'
    '    android:drawable="$drawable"\n'
    '    android:inset="0%" />\n',
  );
  stdout.writeln('Generated $path');
}

void _writeMonochrome(String path) {
  File(path).writeAsStringSync(
    '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
    '    android:width="108dp"\n'
    '    android:height="108dp"\n'
    '    android:viewportWidth="240"\n'
    '    android:viewportHeight="240">\n'
    '    <group\n'
    '        android:scaleX="0.8"\n'
    '        android:scaleY="0.8"\n'
    '        android:translateX="22.4"\n'
    '        android:translateY="22.4">\n'
    '        <path\n'
    '            android:fillColor="#FF000000"\n'
    '            android:pathData="M210,30 L34,118 L110,146 Z" />\n'
    '        <path\n'
    '            android:fillColor="#FF000000"\n'
    '            android:pathData="M210,30 L118,152 L156,214 Z" />\n'
    '    </group>\n'
    '</vector>\n',
  );
  stdout.writeln('Generated $path');
}

// app.svg draws in a 240 unit space: `#art` is the SubLinks illustration over
// a clear canvas and `#plate-fill` is the white plate behind it.
final class _AppIcon {
  const _AppIcon(this.defs);

  factory _AppIcon.parse(String source) {
    final defs = RegExp(r'<defs>([\s\S]*)</defs>').firstMatch(source)?.group(1);
    if (defs == null ||
        !defs.contains('id="art"') ||
        !defs.contains('id="plate-fill"')) {
      throw StateError('$_source needs #art and #plate-fill in <defs>');
    }
    return _AppIcon(defs);
  }

  final String defs;

  String document(num width, num height, String body) =>
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'xmlns:xlink="http://www.w3.org/1999/xlink" '
      'width="$width" height="$height" viewBox="0 0 $width $height">'
      '<defs>$defs</defs>$body</svg>';

  /// [id] drawn so its 240 unit square spans the whole [size] px document.
  String layer(String id, num size) {
    final k = size / 240;
    return '<use xlink:href="#$id" '
        'transform="matrix($k 0 0 $k 0 0)"/>';
  }

  String art(num size) => layer('art', size);

  String scaledArt(num size, double scale) {
    final center = size / 2;
    return '<g transform="translate($center $center) scale($scale) '
        'translate(${-center} ${-center})">${art(size)}</g>';
  }

  String flattened(num size) => '${layer('plate-fill', size)}${art(size)}';
}

final class _Output {
  _Output(this.icon, this.temp);

  final _AppIcon icon;
  final Directory temp;
  int _sequence = 0;

  Future<Uint8List> render(String svg) async {
    final input = File('${temp.path}/${_sequence++}.svg')
      ..writeAsStringSync(svg);
    final output = File('${input.path}.png');
    final result = await Process.run('rsvg-convert', [
      '-o',
      output.path,
      input.path,
    ]);
    if (result.exitCode != 0) {
      stderr.writeln(result.stderr);
      exit(result.exitCode);
    }
    return output.readAsBytesSync();
  }

  Future<void> png(String path, String svg) async {
    File(path).writeAsBytesSync(await render(svg));
    stdout.writeln('Generated $path');
  }

  Future<void> webp(String path, String svg) async {
    final png = File('${temp.path}/${_sequence++}.png')
      ..writeAsBytesSync(await render(svg));
    final result = await Process.run('cwebp', [
      '-quiet',
      '-lossless',
      '-exact',
      '-z',
      '9',
      png.path,
      '-o',
      path,
    ]);
    if (result.exitCode != 0) {
      stderr.writeln(result.stderr);
      exit(result.exitCode);
    }
    stdout.writeln('Generated $path');
  }
}
