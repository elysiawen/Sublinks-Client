import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:dio/dio.dart';
import 'package:fl_clash/common/avatar_cache.dart';
import 'package:fl_clash/common/cache.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/welcome_banner_cache.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart' as fm;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import 'edit.dart';
import 'style.dart';

const subLinksWelcomeBannerHeight = 160.0;

const _backgroundImageApi = 'https://api.horosama.com/random.php';
const _bannerRandomSource = 'random';
const _hitokotoApi = 'https://v1.hitokoto.cn/';
const _bannerOverlay = Color(0x66000000);
const _bannerBackgroundNetwork = 'network';
const _bannerBackgroundLocal = 'local';
const _bannerBackgroundColor = 'color';
const _bannerBackgroundTypes = [
  _bannerBackgroundNetwork,
  _bannerBackgroundLocal,
  _bannerBackgroundColor,
];
const _bannerColorCustom = 'custom';
const _bannerColorPresets = [
  '#000000',
  '#FFFFFF',
  '#EF5350',
  '#66BB6A',
  '#42A5F5',
  'gradient:#FF5F6D,#FFC371',
  'gradient:#2193b0,#6dd5ed',
  'gradient:#56ab2f,#a8e063',
];

Color? _parseBannerColor(String value) {
  final text = value.trim();
  final hex = text.startsWith('#') ? text.substring(1) : text;
  final expanded = switch (hex.length) {
    6 => 'FF$hex',
    8 => hex,
    _ => null,
  };
  if (expanded == null) {
    return null;
  }
  final parsed = int.tryParse(expanded, radix: 16);
  return parsed == null ? null : Color(parsed);
}

List<Color>? _parseBannerGradient(String value) {
  if (!value.startsWith('gradient:')) {
    return null;
  }
  final parts = value.substring('gradient:'.length).split(',');
  final colors = <Color>[];
  for (final part in parts) {
    final color = _parseBannerColor(part);
    if (color == null) {
      return null;
    }
    colors.add(color);
  }
  return colors.length >= 2 ? colors : null;
}

String _bannerColorLabel(String value) {
  if (value.startsWith('gradient:')) {
    return value.substring('gradient:'.length).replaceAll(',', ' → ');
  }
  return value;
}

String _bannerColorHex(Color color) {
  final hex = color.toARGB32().toRadixString(16).padLeft(8, '0');
  return '#${hex.substring(2).toUpperCase()}';
}

Future<void> showSubLinksAccountSheet(BuildContext context) {
  return showNestedSheet<void>(
    context,
    builder: (_) => const _SubLinksAccountSheet(),
  );
}

Future<void> showSubLinksBannerSettingsSheet(BuildContext context) =>
    showDashboardEditorSheet(context, const _SubLinksBannerSettingsSheet());

class SubLinksWelcomeBanner extends ConsumerStatefulWidget {
  const SubLinksWelcomeBanner({super.key, this.editing = false});

  final bool editing;

  @override
  ConsumerState<SubLinksWelcomeBanner> createState() =>
      _SubLinksWelcomeBannerState();
}

class _SubLinksWelcomeBannerState extends ConsumerState<SubLinksWelcomeBanner> {
  String? _hitokoto;
  var _hitokotoFailed = false;
  var _reloadTick = 0;
  String? _bannerSource;
  Uint8List? _bannerBytes;
  var _bannerInitStarted = false;
  Future<Uint8List?>? _prefetchFuture;
  var _prefetchGeneration = 0;
  var _rotatingBanner = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHitokoto());
    unawaited(_ensureCachedBanner());
    ref.listenManual(
      appSettingProvider.select(
        (state) => (
          state.welcomeBannerBackgroundType,
          state.welcomeBannerImageUrl.trim(),
        ),
      ),
      (previous, next) {
        if (previous == null || previous == next) {
          return;
        }
        if (next.$1 != _bannerBackgroundNetwork) {
          return;
        }
        unawaited(_resetBannerSource());
      },
    );
  }

  String _customBannerSource(String url) => 'custom:$url';

  bool _isActiveSource(String source) {
    if (!mounted) {
      return false;
    }
    final settings = ref.read(appSettingProvider);
    if (settings.welcomeBannerBackgroundType != _bannerBackgroundNetwork) {
      return false;
    }
    final customUrl = settings.welcomeBannerImageUrl.trim();
    final currentSource = customUrl.isEmpty
        ? _bannerRandomSource
        : _customBannerSource(customUrl);
    return currentSource == source && _bannerSource == source;
  }

  Future<void> _resetBannerSource() async {
    _bannerInitStarted = false;
    _prefetchFuture = null;
    _prefetchGeneration++;
    _bannerSource = null;
    if (mounted) {
      setState(() => _bannerBytes = null);
    }
    await _ensureCachedBanner();
  }

  Future<Uint8List?> _downloadBannerImage([String? url]) async {
    try {
      final response = await request.dio
          .get<List<int>>(
            url ?? _backgroundImageApi,
            options: Options(responseType: ResponseType.bytes),
          )
          .timeout(const Duration(seconds: 15));
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        return null;
      }
      return Uint8List.fromList(bytes);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _startPrefetch(Future<Uint8List?> Function() task) {
    final pending = _prefetchFuture;
    if (pending != null) {
      return pending;
    }
    final generation = ++_prefetchGeneration;
    final future = () async {
      try {
        return await task();
      } finally {
        if (generation == _prefetchGeneration) {
          _prefetchFuture = null;
        }
      }
    }();
    _prefetchFuture = future;
    return future;
  }

  Future<Uint8List?> _prefetchNextBanner() {
    return _startPrefetch(() async {
      final bytes = await _downloadBannerImage();
      if (bytes != null && _isActiveSource(_bannerRandomSource)) {
        await writeWelcomeBannerSlot(welcomeBannerNextSlot, bytes);
      }
      return bytes;
    });
  }

  Future<void> _promoteRandomAndPrefetch(Uint8List bytes) async {
    if (!_isActiveSource(_bannerRandomSource)) {
      return;
    }
    await writeWelcomeBannerSlot(welcomeBannerCurrentSlot, bytes);
    await deleteWelcomeBannerSlot(welcomeBannerNextSlot);
    if (_isActiveSource(_bannerRandomSource)) {
      await _prefetchNextBanner();
    }
  }

  Future<void> _ensureCachedBanner() async {
    if (_bannerInitStarted || !mounted) {
      return;
    }
    final settings = ref.read(appSettingProvider);
    if (settings.welcomeBannerBackgroundType != _bannerBackgroundNetwork) {
      return;
    }
    _bannerInitStarted = true;
    final customUrl = settings.welcomeBannerImageUrl.trim();
    if (customUrl.isEmpty) {
      _bannerSource = _bannerRandomSource;
      await _initRandomBanner();
    } else {
      _bannerSource = _customBannerSource(customUrl);
      await _initCustomBanner(customUrl);
    }
  }

  Future<void> _initRandomBanner() async {
    const source = _bannerRandomSource;
    final next = await readWelcomeBannerSlot(welcomeBannerNextSlot);
    if (next != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = next);
      unawaited(_promoteRandomAndPrefetch(next));
      return;
    }
    final current = await readWelcomeBannerSlot(welcomeBannerCurrentSlot);
    if (current != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = current);
      unawaited(_prefetchNextBanner());
      return;
    }
    final bytes = await _downloadBannerImage();
    if (bytes != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = bytes);
      unawaited(_promoteRandomAndPrefetch(bytes));
      return;
    }
    if (_bannerSource == source) {
      unawaited(_prefetchNextBanner());
    }
  }

  Future<void> _initCustomBanner(String url) async {
    final source = _customBannerSource(url);
    final storedUrl = await readWelcomeBannerText(welcomeBannerCustomUrlSlot);
    if (!mounted || _bannerSource != source) {
      return;
    }
    if (storedUrl != url) {
      await deleteWelcomeBannerSlot(welcomeBannerCustomCurrentSlot);
      await deleteWelcomeBannerSlot(welcomeBannerCustomNextSlot);
      await deleteWelcomeBannerSlot(welcomeBannerCustomStaticSlot);
      if (!mounted || _bannerSource != source) {
        return;
      }
      await writeWelcomeBannerText(welcomeBannerCustomUrlSlot, url);
      if (!mounted || _bannerSource != source) {
        return;
      }
    }
    final next = await readWelcomeBannerSlot(welcomeBannerCustomNextSlot);
    if (next != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = next);
      unawaited(_promoteCustomAndPrefetch(url, next));
      return;
    }
    final current = await readWelcomeBannerSlot(welcomeBannerCustomCurrentSlot);
    if (current != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = current);
      final isStatic = await _isCustomBannerStatic();
      if (isStatic || !mounted || _bannerSource != source) {
        return;
      }
      unawaited(_prefetchCustomNext(url, baseline: current));
      return;
    }
    final bytes = await _downloadBannerImage(url);
    if (bytes != null) {
      if (!mounted || _bannerSource != source) {
        return;
      }
      setState(() => _bannerBytes = bytes);
      unawaited(_promoteCustomAndPrefetch(url, bytes));
      return;
    }
    if (_bannerSource == source) {
      unawaited(_prefetchCustomNext(url));
    }
  }

  Future<bool> _isCustomBannerStatic() async {
    return await readWelcomeBannerText(welcomeBannerCustomStaticSlot) == '1';
  }

  Future<void> _promoteCustomAndPrefetch(String url, Uint8List bytes) async {
    final source = _customBannerSource(url);
    if (!_isActiveSource(source)) {
      return;
    }
    await writeWelcomeBannerSlot(welcomeBannerCustomCurrentSlot, bytes);
    await deleteWelcomeBannerSlot(welcomeBannerCustomNextSlot);
    if (_isActiveSource(source)) {
      await _prefetchCustomNext(url, baseline: bytes);
    }
  }

  Future<Uint8List?> _prefetchCustomNext(String url, {Uint8List? baseline}) {
    final source = _customBannerSource(url);
    return _startPrefetch(() async {
      final bytes = await _downloadBannerImage(url);
      if (bytes == null) {
        return null;
      }
      if (!_isActiveSource(source)) {
        return bytes;
      }
      final reference =
          baseline ??
          await readWelcomeBannerSlot(welcomeBannerCustomCurrentSlot);
      if (!_isActiveSource(source)) {
        return bytes;
      }
      if (reference != null && listEquals(reference, bytes)) {
        await writeWelcomeBannerText(welcomeBannerCustomStaticSlot, '1');
        await deleteWelcomeBannerSlot(welcomeBannerCustomNextSlot);
      } else {
        await writeWelcomeBannerSlot(welcomeBannerCustomNextSlot, bytes);
        await deleteWelcomeBannerSlot(welcomeBannerCustomStaticSlot);
      }
      return bytes;
    });
  }

  Future<void> _rotateCachedBanner() async {
    if (_rotatingBanner) {
      return;
    }
    _rotatingBanner = true;
    try {
      final pending = _prefetchFuture;
      if (pending != null) {
        await pending;
      }
      final source = _bannerSource;
      if (source == null) {
        return;
      }
      if (source == _bannerRandomSource) {
        await _rotateRandomBanner();
        return;
      }
      final settings = ref.read(appSettingProvider);
      final customUrl = settings.welcomeBannerImageUrl.trim();
      if (customUrl.isEmpty) {
        return;
      }
      await _rotateCustomBanner(customUrl);
    } finally {
      _rotatingBanner = false;
    }
  }

  Future<void> _rotateRandomBanner() async {
    if (!_isActiveSource(_bannerRandomSource)) {
      return;
    }
    var next = await readWelcomeBannerSlot(welcomeBannerNextSlot);
    if (next != null) {
      await writeWelcomeBannerSlot(welcomeBannerCurrentSlot, next);
      await deleteWelcomeBannerSlot(welcomeBannerNextSlot);
    } else {
      final bytes = await _downloadBannerImage();
      if (bytes == null) {
        if (_isActiveSource(_bannerRandomSource)) {
          unawaited(_prefetchNextBanner());
        }
        return;
      }
      next = bytes;
      if (!_isActiveSource(_bannerRandomSource)) {
        return;
      }
      await writeWelcomeBannerSlot(welcomeBannerCurrentSlot, bytes);
    }
    if (mounted && _isActiveSource(_bannerRandomSource)) {
      setState(() => _bannerBytes = next);
    }
    if (_isActiveSource(_bannerRandomSource)) {
      unawaited(_prefetchNextBanner());
    }
  }

  Future<void> _rotateCustomBanner(String url) async {
    final source = _customBannerSource(url);
    if (!_isActiveSource(source)) {
      return;
    }
    var next = await readWelcomeBannerSlot(welcomeBannerCustomNextSlot);
    if (next != null) {
      await writeWelcomeBannerSlot(welcomeBannerCustomCurrentSlot, next);
      await deleteWelcomeBannerSlot(welcomeBannerCustomNextSlot);
    } else {
      final bytes = await _downloadBannerImage(url);
      if (bytes == null) {
        if (_isActiveSource(source)) {
          unawaited(_prefetchCustomNext(url));
        }
        return;
      }
      next = bytes;
      if (!_isActiveSource(source)) {
        return;
      }
      await writeWelcomeBannerSlot(welcomeBannerCustomCurrentSlot, bytes);
      await deleteWelcomeBannerSlot(welcomeBannerCustomStaticSlot);
    }
    if (mounted && _isActiveSource(source)) {
      setState(() => _bannerBytes = next);
    }
    if (_isActiveSource(source)) {
      unawaited(_prefetchCustomNext(url, baseline: next));
    }
  }

  Future<void> _loadHitokoto() async {
    try {
      final response = await request.dio
          .get<Map<String, dynamic>>(
            _hitokotoApi,
            options: Options(responseType: ResponseType.json),
          )
          .timeout(const Duration(seconds: 10));
      final text = response.data?['hitokoto']?.toString().trim() ?? '';
      if (!mounted) {
        return;
      }
      setState(() {
        if (text.isEmpty) {
          _hitokotoFailed = true;
        } else {
          _hitokoto = text;
        }
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _hitokotoFailed = true);
    }
  }

  void _refreshBackground() {
    final settings = ref.read(appSettingProvider);
    if (settings.welcomeBannerBackgroundType == _bannerBackgroundNetwork) {
      unawaited(_rotateCachedBanner());
    }
    setState(() => _reloadTick++);
  }

  Widget _avatar(BuildContext context, SubLinksUser? user, double side) {
    final placeholder = Container(
      width: side,
      height: side,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0x33FFFFFF),
      ),
      child: Center(
        child: GlyphIcon(
          AppGlyphs.account,
          size: side * 0.45,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );
    return _CachedAvatar(
      url: user?.avatar ?? '',
      side: side,
      placeholder: placeholder,
      border: Border.all(color: const Color(0x66FFFFFF), width: 2),
    );
  }

  Widget _blurredImage(Widget image, double blur) {
    if (blur <= 0) {
      return image;
    }
    return Transform.scale(
      scale: 1.15,
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: image,
      ),
    );
  }

  Widget _cachedNetworkBackground(Uint8List? bytes, double blur) {
    final data = bytes;
    if (data == null) {
      return const SizedBox.shrink();
    }
    return _blurredImage(
      Image.memory(
        data,
        fit: BoxFit.cover,
        cacheHeight: welcomeBannerCacheHeight,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
      blur,
    );
  }

  Widget _localBackground(String path, double blur, int reloadTick) {
    if (path.isEmpty) {
      return const SizedBox.shrink();
    }
    return _blurredImage(
      Image.file(
        File(path),
        key: ValueKey('$path#$reloadTick'),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
      blur,
    );
  }

  Widget _defaultBackground(LinearGradient gradient) {
    return DecoratedBox(decoration: BoxDecoration(gradient: gradient));
  }

  String _greeting(AppLocalizations l10n, String name) {
    final hour = DateTime.now().hour;
    if (hour < 5) {
      return l10n.subLinksGreetingEarlyMorning(name);
    }
    if (hour < 9) {
      return l10n.subLinksGreetingMorning(name);
    }
    if (hour < 11) {
      return l10n.subLinksGreetingForenoon(name);
    }
    if (hour < 13) {
      return l10n.subLinksGreetingNoon(name);
    }
    if (hour < 18) {
      return l10n.subLinksGreetingAfternoon(name);
    }
    if (hour < 20) {
      return l10n.subLinksGreetingEvening(name);
    }
    if (hour < 23) {
      return l10n.subLinksGreetingNight(name);
    }
    return l10n.subLinksGreetingLateNight(name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final account = ref.watch(subLinksAuthProvider);
    final settings = ref.watch(appSettingProvider);
    final nickname = account.user?.nickname ?? '';
    final name = nickname.isEmpty ? l10n.subLinksGuest : nickname;
    final hitokoto =
        _hitokoto ??
        (_hitokotoFailed
            ? l10n.subLinksHitokotoFailed
            : l10n.subLinksHitokotoLoading);
    final primary = context.colorScheme.primary;
    final defaultGradient = LinearGradient(
      begin: AlignmentDirectional.topStart,
      end: AlignmentDirectional.bottomEnd,
      colors: [primary, Color.alphaBlend(const Color(0x59000000), primary)],
    );
    final backgroundType = settings.welcomeBannerBackgroundType;
    final blur = settings.welcomeBannerBlurRadius.clamp(0, 25).toDouble();
    final Widget background;
    if (backgroundType == _bannerBackgroundColor) {
      final colorValue = settings.welcomeBannerColor.trim();
      final colors = _parseBannerGradient(colorValue);
      final color = _parseBannerColor(colorValue);
      background = colors == null && color == null
          ? _defaultBackground(defaultGradient)
          : DecoratedBox(
              decoration: BoxDecoration(
                color: color,
                gradient: colors == null
                    ? null
                    : LinearGradient(
                        begin: AlignmentDirectional.topCenter,
                        end: AlignmentDirectional.bottomCenter,
                        colors: colors,
                      ),
              ),
            );
    } else if (backgroundType == _bannerBackgroundLocal) {
      background = Stack(
        fit: StackFit.expand,
        children: [
          _defaultBackground(defaultGradient),
          _localBackground(
            settings.welcomeBannerLocalImage.trim(),
            blur,
            _reloadTick,
          ),
        ],
      );
    } else {
      final customUrl = settings.welcomeBannerImageUrl.trim();
      final source = customUrl.isEmpty
          ? _bannerRandomSource
          : _customBannerSource(customUrl);
      background = Stack(
        fit: StackFit.expand,
        children: [
          _defaultBackground(defaultGradient),
          _cachedNetworkBackground(
            _bannerSource == source ? _bannerBytes : null,
            blur,
          ),
        ],
      );
    }
    final showAvatar = settings.welcomeBannerShowAvatar;
    final showGreeting = settings.welcomeBannerShowGreeting;
    final showHitokoto = settings.welcomeBannerShowHitokoto;
    final showRefresh = settings.welcomeBannerShowRefresh;
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => showSubLinksAccountSheet(context),
      child: ClipRSuperellipse(
        borderRadius: AppRadius.md,
        child: SizedBox(
          height: subLinksWelcomeBannerHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              background,
              const ColoredBox(color: _bannerOverlay),
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 480;
                  return Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      compact ? 20 : 32,
                      0,
                      compact ? 20 : 32,
                      0,
                    ),
                    child: Row(
                      children: [
                        if (showAvatar) ...[
                          _avatar(context, account.user, compact ? 48 : 56),
                          SizedBox(width: compact ? 12 : 16),
                        ],
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (showGreeting)
                                Text(
                                  _greeting(l10n, name),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      AppTextStyle.custom(
                                        context,
                                        size: compact ? 24 : 32,
                                        leading: (compact ? 24 : 32) * 1.2,
                                        weight: FontWeight.w800,
                                      ).copyWith(
                                        color: const Color(0xFFFFFFFF),
                                        shadows: const [
                                          Shadow(
                                            color: Color(0x80000000),
                                            blurRadius: 4,
                                            offset: Offset(0, 2),
                                          ),
                                        ],
                                      ),
                                ),
                              if (showGreeting && showHitokoto)
                                const SizedBox(height: 8),
                              if (showHitokoto)
                                Text(
                                  hitokoto,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style:
                                      AppTextStyle.custom(
                                        context,
                                        size: compact ? 14 : 16,
                                        leading: (compact ? 14 : 16) * 1.35,
                                        weight: FontWeight.w500,
                                      ).copyWith(
                                        color: const Color(0xE6FFFFFF),
                                        fontStyle: FontStyle.italic,
                                        shadows: const [
                                          Shadow(
                                            color: Color(0x80000000),
                                            blurRadius: 2,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              if (showRefresh)
                PositionedDirectional(
                  end: 8,
                  bottom: 8,
                  child: IconButton(
                    tooltip: l10n.subLinksRefreshBackground,
                    onPressed: _refreshBackground,
                    icon: const GlyphIcon(
                      AppGlyphs.refresh,
                      size: 18,
                      color: Color(0xFFFFFFFF),
                    ),
                    style: ButtonStyle.from(
                      foregroundColor: const Color(0xFFFFFFFF),
                      backgroundColor: const Color(0x26FFFFFF),
                      fixedSize: const Size.square(32),
                      minimumSize: const Size.square(32),
                      maximumSize: const Size.square(32),
                      padding: EdgeInsets.zero,
                      shape: AppShape.full,
                      ringStandsOff: true,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      children: [
        AbsorbPointer(absorbing: widget.editing, child: content),
        if (widget.editing)
          PositionedDirectional(
            top: 8,
            end: 8,
            child: DashboardEditBadge(
              glyph: AppGlyphs.sliders,
              tooltip: l10n.subLinksBannerSettings,
              onPressed: () => showSubLinksBannerSettingsSheet(context),
            ),
          ),
      ],
    );
  }
}

class _SubLinksBannerSettingsSheet extends ConsumerWidget {
  const _SubLinksBannerSettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final blur = ref.watch(
      appSettingProvider.select((state) => state.welcomeBannerBlurRadius),
    );
    final backgroundType = ref.watch(
      appSettingProvider.select((state) => state.welcomeBannerBackgroundType),
    );
    return Scaffold(
      backgroundColor: DashboardColors.of(context).page,
      title: l10n.subLinksBannerSettings,
      body: SingleChildScrollView(
        padding: context.listInsets.page().copyWith(
          top: context.contentTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            generateSection(
              items: [
                ConfigToggleItem(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerVisible,
                  ),
                  title: (l10n) => l10n.subLinksBannerVisible,
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) => state.copyWith(welcomeBannerVisible: value),
                      ),
                ),
                ConfigOptionsItem<String>(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerBackgroundType,
                  ),
                  title: (l10n) => l10n.subLinksBannerBackground,
                  options: _bannerBackgroundTypes,
                  textBuilder: (value) => switch (value) {
                    _bannerBackgroundLocal => l10n.localImage,
                    _bannerBackgroundColor => l10n.subLinksBannerBgColor,
                    _ => l10n.subLinksBannerBgNetwork,
                  },
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) =>
                            state.copyWith(welcomeBannerBackgroundType: value),
                      ),
                ),
                switch (backgroundType) {
                  _bannerBackgroundLocal =>
                    const _SubLinksBannerLocalImageItem(),
                  _bannerBackgroundColor => const _SubLinksBannerColorItem(),
                  _ => ConfigTextItem(
                    selector: appSettingProvider.select(
                      (state) => state.welcomeBannerImageUrl,
                    ),
                    title: (l10n) => l10n.subLinksBannerImageUrl,
                    allowEmpty: true,
                    emptyText: l10n.subLinksBannerImageUrlHint,
                    normalize: (value) => value.trim(),
                    onChanged: (ref, value) => ref
                        .read(appSettingProvider.notifier)
                        .update(
                          (state) =>
                              state.copyWith(welcomeBannerImageUrl: value),
                        ),
                  ),
                },
              ],
            ),
            Card(
              radius: AppCorner.xl,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(l10n.subLinksBannerBlurRadius)),
                        Text('$blur'),
                      ],
                    ),
                    Slider(
                      min: 0,
                      max: 25,
                      divisions: 25,
                      value: blur.clamp(0, 25).toDouble(),
                      onChanged: (value) => ref
                          .read(appSettingProvider.notifier)
                          .update(
                            (state) => state.copyWith(
                              welcomeBannerBlurRadius: value.round(),
                            ),
                          ),
                    ),
                  ],
                ),
              ),
            ),
            generateSection(
              items: [
                ConfigToggleItem(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerShowAvatar,
                  ),
                  title: (l10n) => l10n.subLinksBannerShowAvatar,
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) =>
                            state.copyWith(welcomeBannerShowAvatar: value),
                      ),
                ),
                ConfigToggleItem(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerShowGreeting,
                  ),
                  title: (l10n) => l10n.subLinksBannerShowGreeting,
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) =>
                            state.copyWith(welcomeBannerShowGreeting: value),
                      ),
                ),
                ConfigToggleItem(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerShowHitokoto,
                  ),
                  title: (l10n) => l10n.subLinksBannerShowHitokoto,
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) =>
                            state.copyWith(welcomeBannerShowHitokoto: value),
                      ),
                ),
                ConfigToggleItem(
                  selector: appSettingProvider.select(
                    (state) => state.welcomeBannerShowRefresh,
                  ),
                  title: (l10n) => l10n.subLinksBannerShowRefresh,
                  onChanged: (ref, value) => ref
                      .read(appSettingProvider.notifier)
                      .update(
                        (state) =>
                            state.copyWith(welcomeBannerShowRefresh: value),
                      ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SubLinksBannerLocalImageItem extends ConsumerWidget {
  const _SubLinksBannerLocalImageItem();

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) {
        return;
      }
      final home = await appPath.homeDirPath;
      final target = p.join(
        home,
        'welcome_banner_${DateTime.now().millisecondsSinceEpoch}'
        '${p.extension(picked.path)}',
      );
      await File(picked.path).copy(target);
      if (!context.mounted) {
        return;
      }
      final previous = ref
          .read(appSettingProvider)
          .welcomeBannerLocalImage
          .trim();
      ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(welcomeBannerLocalImage: target));
      dialogs.showBanner(
        currentAppLocalizations.subLinksBannerLocalImageUpdated,
        level: BannerLevel.success,
      );
      if (previous.isNotEmpty && previous != target) {
        try {
          await File(previous).safeDelete();
        } catch (_) {}
      }
    } catch (error) {
      commonPrint.log(
        'pick banner image error $error',
        logLevel: LogLevel.warning,
      );
      dialogs.showBanner(
        currentAppLocalizations.subLinksBannerPickImageFailed,
        level: BannerLevel.error,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final path = ref.watch(
      appSettingProvider.select((state) => state.welcomeBannerLocalImage),
    );
    final name = path.trim().isEmpty ? null : p.basename(path.trim());
    return ListItem(
      title: Text(l10n.subLinksBannerBrowseImage),
      subtitle: Text(name ?? l10n.subLinksBannerBrowseImageHint),
      onTap: () => unawaited(_pick(context, ref)),
    );
  }
}

class _SubLinksBannerColorItem extends ConsumerWidget {
  const _SubLinksBannerColorItem();

  Future<void> _select(
    BuildContext context,
    WidgetRef ref,
    String option,
  ) async {
    var next = option;
    if (option == _bannerColorCustom) {
      final current = ref.read(appSettingProvider).welcomeBannerColor.trim();
      final custom = await showFloatingDialog<String>(
        context: Navigator.of(context, rootNavigator: true).context,
        child: _SubLinksBannerColorDialog(initialValue: current),
      );
      if (custom == null || !context.mounted) {
        return;
      }
      next = custom.trim();
    }
    if (context.mounted) {
      ref
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(welcomeBannerColor: next));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.appLocalizations;
    final value = ref.watch(
      appSettingProvider.select((state) => state.welcomeBannerColor),
    );
    final selected = _bannerColorPresets.contains(value)
        ? value
        : _bannerColorCustom;
    return ListItem<String>.options(
      title: Text(l10n.subLinksBannerBackgroundColor),
      subtitle: Text(_bannerColorLabel(value)),
      options: [..._bannerColorPresets, _bannerColorCustom],
      value: selected,
      textBuilder: (option) => option == _bannerColorCustom
          ? l10n.customColor
          : _bannerColorLabel(option),
      onChanged: (option) => unawaited(_select(context, ref, option)),
    );
  }
}

class _SubLinksBannerColorDialog extends StatefulWidget {
  const _SubLinksBannerColorDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_SubLinksBannerColorDialog> createState() =>
      _SubLinksBannerColorDialogState();
}

class _SubLinksBannerColorDialogState
    extends State<_SubLinksBannerColorDialog> {
  late final TextEditingController _textController;
  late final ValueNotifier<Color> _controller;
  var _fromText = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final value = widget.initialValue.trim();
    final gradient = _parseBannerGradient(value);
    final solid = _parseBannerColor(value);
    final initialColor = gradient?.first ?? solid ?? const Color(0xFF42A5F5);
    _controller = ValueNotifier(initialColor);
    _textController = TextEditingController(
      text: gradient != null || solid != null
          ? value
          : _bannerColorHex(initialColor),
    );
    _controller.addListener(_onColorChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onColorChanged);
    _controller.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _onColorChanged() {
    if (_fromText) {
      return;
    }
    final hex = _bannerColorHex(_controller.value);
    if (_textController.text.trim().toLowerCase() == hex.toLowerCase()) {
      return;
    }
    _textController.value = TextEditingValue(
      text: hex,
      selection: TextSelection.collapsed(offset: hex.length),
    );
    if (_error != null) {
      setState(() => _error = null);
    }
  }

  void _onTextChanged(String text) {
    final value = text.trim();
    final valid =
        value.isEmpty ||
        _parseBannerGradient(value) != null ||
        _parseBannerColor(value) != null;
    if (_error != null && valid) {
      setState(() => _error = null);
    }
    if (_parseBannerGradient(value) != null) {
      return;
    }
    final color = _parseBannerColor(value);
    if (color != null && color != _controller.value) {
      _fromText = true;
      _controller.value = color;
      _fromText = false;
    }
  }

  void _confirm() {
    final text = _textController.text.trim();
    if (text.isNotEmpty &&
        _parseBannerGradient(text) == null &&
        _parseBannerColor(text) == null) {
      setState(
        () => _error = context.appLocalizations.subLinksBannerColorInvalid,
      );
      return;
    }
    Navigator.of(
      context,
    ).pop(text.isEmpty ? _bannerColorHex(_controller.value) : text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return AlertDialog(
      title: l10n.customColor,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _confirm, child: Text(l10n.confirm)),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Palette(controller: _controller),
          const SizedBox(height: 16),
          TextField(
            controller: _textController,
            onChanged: _onTextChanged,
            onSubmitted: (_) => _confirm(),
            decoration: InputDecoration(
              hintText: l10n.subLinksBannerColorHint,
              errorText: _error,
            ),
          ),
        ],
      ),
    );
  }
}

class _SubLinksAccountSheet extends ConsumerStatefulWidget {
  const _SubLinksAccountSheet();

  @override
  ConsumerState<_SubLinksAccountSheet> createState() =>
      _SubLinksAccountSheetState();
}

class _SubLinksAccountSheetState extends ConsumerState<_SubLinksAccountSheet> {
  var _syncing = false;

  Future<void> _sync() async {
    if (_syncing ||
        ref.read(subLinksSyncProvider) ||
        ref.read(loadingProvider(LoadingTag.profiles))) {
      return;
    }
    setState(() => _syncing = true);
    try {
      await globalState.loadingRun(
        () => ref.read(subLinksActionProvider).sync(refresh: true),
        tag: LoadingTag.profiles,
      );
    } finally {
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  Future<void> _signOut(BuildContext context) async {
    if (ref.read(subLinksSyncProvider) ||
        ref.read(loadingProvider(LoadingTag.profiles))) {
      return;
    }
    final confirmed = await dialogs.showCommonDialog<bool>(
      dismissible: false,
      child: const _SignOutDialog(),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    Navigator.of(context).maybePop();
  }

  String _subtitle(AppLocalizations l10n, SubLinksUser? user) {
    if (user == null) {
      return '';
    }
    final parts = <String>[
      if (user.level.isNotEmpty) '${l10n.subLinksAccountLevel}: ${user.level}',
      if (user.trafficLeft case final left?)
        '${l10n.subLinksTrafficLeft}: ${left.traffic.show}',
      if (user.expiredAt case final date?)
        date.isBefore(DateTime.now())
            ? l10n.subLinksExpired
            : l10n.subLinksValidUntil(date.show),
    ];
    return parts.join(' · ');
  }

  Widget _avatar(BuildContext context, SubLinksUser? user) {
    const side = 52.0;
    final colorScheme = context.colorScheme;
    final placeholder = Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colorScheme.primary.opacity15,
      ),
      child: Center(
        child: GlyphIcon(
          AppGlyphs.account,
          size: 24,
          color: colorScheme.primary,
        ),
      ),
    );
    return _CachedAvatar(
      url: user?.avatar ?? '',
      side: side,
      placeholder: placeholder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final account = ref.watch(subLinksAuthProvider);
    final user = account.user;
    final title = user == null || user.nickname.isEmpty
        ? l10n.account
        : user.nickname;
    final subtitle = _subtitle(l10n, user);
    return Scaffold(
      title: l10n.account,
      body: SingleChildScrollView(
        padding: context.listInsets.page(
          top: context.contentTopPadding,
          bottom: 20 + context.bottomInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Card(
              radius: AppCorner.xl,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  spacing: 14,
                  children: [
                    _avatar(context, user),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(
                            title,
                            style: AppTextStyle.headline.of(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .toLighter,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            TonalButton(
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.sync,
              label: _syncing ? l10n.subLinksSyncing : l10n.sync,
              onPressed: _syncing ? null : () => unawaited(_sync()),
            ),
            TonalButton(
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.power,
              label: l10n.signOut,
              onPressed: () => unawaited(_signOut(context)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SignOutDialog extends ConsumerStatefulWidget {
  const _SignOutDialog();

  @override
  ConsumerState<_SignOutDialog> createState() => _SignOutDialogState();
}

class _SignOutDialogState extends ConsumerState<_SignOutDialog> {
  var _busy = false;

  Future<void> _confirm() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    await globalState.loadingRun(
      () => ref.read(subLinksActionProvider).signOut(),
      tag: LoadingTag.profiles,
    );
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return AlertDialog(
      title: l10n.signOut,
      destructive: true,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: _busy ? null : _confirm,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (_busy)
                ActivityIndicator(size: 16, color: context.colorScheme.primary),
              Text(_busy ? l10n.subLinksSigningOut : l10n.signOut),
            ],
          ),
        ),
      ],
      child: SelectableText.rich(
        TextSpan(text: l10n.subLinksSignOutTip),
        style: const TextStyle(overflow: TextOverflow.visible),
      ),
    );
  }
}

class _CachedAvatar extends StatefulWidget {
  const _CachedAvatar({
    required this.url,
    required this.side,
    required this.placeholder,
    this.border,
  });

  final String url;
  final double side;
  final Widget placeholder;
  final BoxBorder? border;

  @override
  State<_CachedAvatar> createState() => _CachedAvatarState();
}

class _CachedAvatarState extends State<_CachedAvatar> {
  Uint8List? _bytes;
  StreamSubscription<fm.FileInfo>? _subscription;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CachedAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _load();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _load() {
    _subscription?.cancel();
    _bytes = null;
    final url = widget.url;
    if (url.isEmpty) {
      return;
    }
    _subscription = avatarCacheManager.getFileStreamV2(url).listen((
      info,
    ) async {
      try {
        final bytes = await info.file.readAsBytes();
        if (!mounted || widget.url != url) {
          return;
        }
        setState(() => _bytes = bytes);
      } catch (_) {}
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.url.isEmpty) {
      return widget.placeholder;
    }
    final bytes = _bytes;
    final image = bytes == null
        ? widget.placeholder
        : Image.memory(
            bytes,
            width: widget.side,
            height: widget.side,
            fit: BoxFit.cover,
            cacheWidth: (widget.side * MediaQuery.devicePixelRatioOf(context))
                .round(),
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => widget.placeholder,
          );
    final content = ClipOval(child: image);
    final border = widget.border;
    if (border == null) {
      return content;
    }
    return Container(
      width: widget.side,
      height: widget.side,
      decoration: BoxDecoration(shape: BoxShape.circle, border: border),
      child: content,
    );
  }
}
