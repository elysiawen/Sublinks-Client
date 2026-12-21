import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart';
import 'package:setup_hooks/setup_hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (input.userDefines['build_assets'] == false) {
      stdout.writeln('Skipping the Rust build: user-define build_assets=false');
      return;
    }
    await FlutterRustBridgeNativeAssetsBuilder(
      cratePath: _cratePath,
      extraCargoEnvironmentVariables: {
        ..._bindgenEnvironment(input),
        ..._trimmedPathEnvironment(input),
      },
    ).run(input: input, output: output);
  });
}

const _cratePath = 'rust';

Map<String, String> _trimmedPathEnvironment(BuildInput input) {
  if (!input.config.buildCodeAssets) return const {};
  return trimmedPathEnvironment(
    checkoutDir: Directory.fromUri(input.packageRoot.resolve('../..')).path,
    toolchainDir: Directory.fromUri(input.packageRoot.resolve(_cratePath)).path,
    targetTriple: rustTargetTriple(input.config.code),
  );
}

// rquickjs runs bindgen on Android, which must load libclang and know where
// clang's own headers are. Linux NDKs before r26 keep libclang under lib64,
// later ones and every macOS NDK under lib, and Windows NDKs under bin when
// they ship one at all: r28 needs LIBCLANG_PATH to name another install.
Map<String, String> _bindgenEnvironment(BuildInput input) {
  if (!input.config.buildCodeAssets ||
      input.config.code.targetOS != OS.android) {
    return const {};
  }
  final compiler = input.config.code.cCompiler?.compiler;
  if (compiler == null) {
    return const {};
  }
  final llvmRoot = File.fromUri(compiler).parent.parent;
  var libclangDir = '';
  var libclangRoot = llvmRoot.path;
  for (final name in const ['lib', 'lib64', 'bin']) {
    final directory = Directory(
      '${llvmRoot.path}${Platform.pathSeparator}$name',
    );
    if (directory.existsSync() && directory.listSync().any(_isLibclang)) {
      libclangDir = directory.path;
      break;
    }
  }
  if (libclangDir.isEmpty) {
    final fromEnvironment = Platform.environment['LIBCLANG_PATH'];
    if (fromEnvironment == null || fromEnvironment.isEmpty) {
      throw StateError(
        'No libclang under ${llvmRoot.path} (bin, lib or lib64); the NDK '
        'Flutter passed cannot run bindgen for rquickjs',
      );
    }
    libclangDir = fromEnvironment;
    // An LLVM tree keeps clang's headers beside bin.
    final parent = Directory(fromEnvironment).parent.path;
    if (_findResourceDir(parent) != null) {
      libclangRoot = parent;
    }
  }
  final resourceDir =
      _findResourceDir(libclangRoot) ?? _findResourceDir(llvmRoot.path);
  final triple = rustTargetTriple(input.config.code);
  final sysroot = '${llvmRoot.path}/sysroot'.replaceAll(r'\', '/');
  final targetTriple = switch (triple) {
    'armv7-linux-androideabi' => 'arm-linux-androideabi',
    _ => triple,
  };
  return {
    'LIBCLANG_PATH': libclangDir,
    if (resourceDir != null)
      'BINDGEN_EXTRA_CLANG_ARGS_${triple.replaceAll('-', '_')}':
          '--sysroot=$sysroot '
          '-I$sysroot/usr/include/$targetTriple '
          '-resource-dir=${resourceDir.replaceAll(r'\', '/')}',
  };
}

String? _findResourceDir(String llvmRoot) {
  final clangDir = Directory(
    '$llvmRoot${Platform.pathSeparator}lib${Platform.pathSeparator}clang',
  );
  if (!clangDir.existsSync()) return null;
  for (final entity in clangDir.listSync()) {
    if (entity is Directory &&
        Directory(
          '${entity.path}${Platform.pathSeparator}include',
        ).existsSync()) {
      return entity.path;
    }
  }
  return null;
}

bool _isLibclang(FileSystemEntity entity) {
  return entity.path.split(Platform.pathSeparator).last.startsWith('libclang.');
}
