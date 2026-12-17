import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'path.dart';

const welcomeBannerCacheHeight = 500;
const welcomeBannerCurrentSlot = 'current';
const welcomeBannerNextSlot = 'next';
const welcomeBannerCustomCurrentSlot = 'custom_current';
const welcomeBannerCustomNextSlot = 'custom_next';
const welcomeBannerCustomUrlSlot = 'custom_url';
const welcomeBannerCustomStaticSlot = 'custom_static';

const _bannerCacheDirectory = 'welcome_banner';

Future<Directory> _bannerCacheDir() async {
  final base = await appPath.cacheDir.future;
  final directory = Directory(p.join(base.path, _bannerCacheDirectory));
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }
  return directory;
}

Future<File> _slotFile(String name) async {
  final directory = await _bannerCacheDir();
  return File(p.join(directory.path, name));
}

Future<Uint8List?> readWelcomeBannerSlot(String name) async {
  try {
    final file = await _slotFile(name);
    if (!file.existsSync()) {
      return null;
    }
    final bytes = file.readAsBytesSync();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}

Future<void> writeWelcomeBannerSlot(String name, Uint8List bytes) async {
  try {
    final file = await _slotFile(name);
    final temp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await temp.rename(file.path);
  } catch (_) {}
}

Future<void> deleteWelcomeBannerSlot(String name) async {
  try {
    final file = await _slotFile(name);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {}
}

Future<String?> readWelcomeBannerText(String name) async {
  try {
    final file = await _slotFile(name);
    if (!file.existsSync()) {
      return null;
    }
    return file.readAsStringSync();
  } catch (_) {
    return null;
  }
}

Future<void> writeWelcomeBannerText(String name, String value) async {
  try {
    final file = await _slotFile(name);
    await file.writeAsString(value, flush: true);
  } catch (_) {}
}
