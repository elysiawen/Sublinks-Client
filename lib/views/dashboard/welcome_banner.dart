import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import 'edit.dart';
import 'style.dart';

const subLinksWelcomeBannerHeight = 160.0;

const _backgroundImageApi = 'https://api.horosama.com/random.php';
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

  @override
  void initState() {
    super.initState();
    unawaited(_loadHitokoto());
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureSeed());
  }

  void _ensureSeed() {
    if (!mounted) {
      return;
    }
    final settings = ref.read(appSettingProvider);
    if (settings.welcomeBannerSeed.isNotEmpty) {
      return;
    }
    ref
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.welcomeBannerSeed.isEmpty
              ? state.copyWith(welcomeBannerSeed: _newSeed())
              : state,
        );
  }

  String _newSeed() =>
      '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 20)}';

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
      final customUrl = settings.welcomeBannerImageUrl.trim();
      if (customUrl.isNotEmpty) {
        unawaited(NetworkImage(customUrl).evict());
      } else {
        ref
            .read(appSettingProvider.notifier)
            .update((state) => state.copyWith(welcomeBannerSeed: _newSeed()));
      }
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
    final avatar = user?.avatar ?? '';
    if (avatar.isEmpty) {
      return placeholder;
    }
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x66FFFFFF), width: 2),
      ),
      child: ClipOval(
        child: Image.network(
          avatar,
          width: side,
          height: side,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => placeholder,
        ),
      ),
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

  Widget _networkBackground(String? url, double blur, int reloadTick) {
    if (url == null) {
      return const SizedBox.shrink();
    }
    return _blurredImage(
      Image.network(
        url,
        key: ValueKey('$url#$reloadTick'),
        fit: BoxFit.cover,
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
      final seed = settings.welcomeBannerSeed;
      final backgroundUrl = customUrl.isNotEmpty
          ? customUrl
          : (seed.isEmpty ? null : '$_backgroundImageApi?seed=$seed');
      background = Stack(
        fit: StackFit.expand,
        children: [
          _defaultBackground(defaultGradient),
          _networkBackground(backgroundUrl, blur, _reloadTick),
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
                                  style: TextStyle(
                                    color: const Color(0xFFFFFFFF),
                                    fontSize: compact ? 24 : 32,
                                    fontWeight: FontWeight.w800,
                                    height: 1.2,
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
                                  style: TextStyle(
                                    color: const Color(0xE6FFFFFF),
                                    fontSize: compact ? 14 : 16,
                                    fontWeight: FontWeight.w500,
                                    fontStyle: FontStyle.italic,
                                    height: 1.35,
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
              atTop: true,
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
      final l10n = context.appLocalizations;
      final current = ref.read(appSettingProvider).welcomeBannerColor.trim();
      final initial =
          _parseBannerGradient(current) == null &&
              _parseBannerColor(current) != null
          ? current
          : '#42A5F5';
      final custom = await showFloatingDialog<String>(
        context: Navigator.of(context, rootNavigator: true).context,
        child: Builder(
          builder: (dialogContext) => InputDialog(
            title: dialogContext.appLocalizations.subLinksBannerBackgroundColor,
            value: initial,
            hintText: l10n.subLinksBannerColorHint,
            validator: (value) {
              final text = value?.trim() ?? '';
              if (text.isEmpty) {
                return dialogContext.appLocalizations.emptyTip(
                  dialogContext.appLocalizations.subLinksBannerBackgroundColor,
                );
              }
              final valid =
                  _parseBannerGradient(text) != null ||
                  _parseBannerColor(text) != null;
              return valid
                  ? null
                  : dialogContext.appLocalizations.subLinksBannerColorInvalid;
            },
          ),
        ),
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
          ? l10n.subLinksBannerColorCustom
          : _bannerColorLabel(option),
      onChanged: (option) => unawaited(_select(context, ref, option)),
    );
  }
}

class _SubLinksAccountSheet extends ConsumerWidget {
  const _SubLinksAccountSheet();

  Future<void> _sync(WidgetRef ref) async {
    if (ref.read(subLinksSyncProvider) ||
        ref.read(loadingProvider(LoadingTag.profiles))) {
      return;
    }
    await globalState.loadingRun(
      () => ref.read(subLinksActionProvider).sync(refresh: true),
      tag: LoadingTag.profiles,
    );
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    if (ref.read(subLinksSyncProvider) ||
        ref.read(loadingProvider(LoadingTag.profiles))) {
      return;
    }
    final l10n = context.appLocalizations;
    final res = await dialogs.showMessage(
      title: l10n.signOut,
      message: TextSpan(text: l10n.subLinksSignOutTip),
      destructive: true,
      confirmText: l10n.signOut,
    );
    if (res != true) {
      return;
    }
    if (context.mounted) {
      Navigator.of(context).maybePop();
    }
    await globalState.loadingRun(
      () => ref.read(subLinksActionProvider).signOut(),
      tag: LoadingTag.profiles,
    );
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
    final avatar = user?.avatar ?? '';
    if (avatar.isEmpty) {
      return placeholder;
    }
    return ClipOval(
      child: Image.network(
        avatar,
        width: side,
        height: side,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
              label: l10n.sync,
              onPressed: () => unawaited(_sync(ref)),
            ),
            TonalButton(
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.power,
              label: l10n.signOut,
              onPressed: () => unawaited(_signOut(context, ref)),
            ),
          ],
        ),
      ),
    );
  }
}
