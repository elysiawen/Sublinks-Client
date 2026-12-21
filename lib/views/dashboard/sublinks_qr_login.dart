import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/error_message.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/pages/pages.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> startSubLinksQrLogin(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final token = await navigator.push<String>(
    PagedSheetRoute<String>(builder: (_) => const ScanPage(login: true)),
  );
  if (token == null || token.isEmpty) {
    return;
  }
  final SubLinksQrScanInfo info;
  try {
    info = await ref.read(subLinksActionProvider).scanLoginQr(token);
  } catch (error) {
    final message = error is SubLinksException
        ? error.message
        : userFacingErrorMessage(error, currentAppLocalizations);
    dialogs.showBanner(
      currentAppLocalizations.subLinksScanLoginFailed(message),
      level: BannerLevel.error,
    );
    return;
  }
  if (!navigator.mounted) {
    return;
  }
  await navigator.push<bool>(
    PagedSheetRoute<bool>(
      builder: (_) => _SubLinksQrConfirmPage(token: token, info: info),
    ),
  );
}

enum _QrAction { confirm, reject }

class _SubLinksQrConfirmPage extends ConsumerStatefulWidget {
  const _SubLinksQrConfirmPage({required this.token, required this.info});

  final String token;
  final SubLinksQrScanInfo info;

  @override
  ConsumerState<_SubLinksQrConfirmPage> createState() =>
      _SubLinksQrConfirmPageState();
}

class _SubLinksQrConfirmPageState
    extends ConsumerState<_SubLinksQrConfirmPage> {
  String? _location;
  var _locationFailed = false;
  _QrAction? _busyAction;

  bool get _busy => _busyAction != null;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLocation());
  }

  Future<void> _loadLocation() async {
    if (_isPrivateIp(widget.info.ip)) {
      if (mounted) {
        setState(
          () =>
              _location = currentAppLocalizations.subLinksScanLoginLocalNetwork,
        );
      }
      return;
    }
    try {
      final location = await _fetchLocation(widget.info.ip);
      if (!mounted) {
        return;
      }
      setState(() {
        _location =
            location ??
            currentAppLocalizations.subLinksScanLoginUnknownLocation;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _locationFailed = true);
    }
  }

  Future<void> _confirm() async {
    if (_busy) {
      return;
    }
    setState(() => _busyAction = _QrAction.confirm);
    try {
      final message = await ref
          .read(subLinksActionProvider)
          .confirmLoginQr(widget.token);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
      dialogs.showBanner(
        message ?? currentAppLocalizations.subLinksScanLoginSuccess,
        level: BannerLevel.success,
      );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = error is SubLinksException
          ? error.message
          : userFacingErrorMessage(error, currentAppLocalizations);
      setState(() => _busyAction = null);
      dialogs.showBanner(
        currentAppLocalizations.subLinksScanLoginFailed(message),
        level: BannerLevel.error,
      );
    }
  }

  Future<void> _reject() async {
    if (_busy) {
      return;
    }
    setState(() => _busyAction = _QrAction.reject);
    try {
      await ref.read(subLinksActionProvider).rejectLoginQr(widget.token);
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = error is SubLinksException
          ? error.message
          : userFacingErrorMessage(error, currentAppLocalizations);
      setState(() => _busyAction = null);
      dialogs.showBanner(
        currentAppLocalizations.subLinksScanLoginFailed(message),
        level: BannerLevel.error,
      );
      return;
    }
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(false);
    dialogs.showBanner(currentAppLocalizations.subLinksScanLoginRejected);
  }

  Widget _buildHeader(BuildContext context, AppLocalizations l10n) {
    final colorScheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colorScheme.primary.withValues(alpha: 0.12),
            ),
            child: Center(
              child: GlyphIcon(
                AppGlyphs.qrCode,
                size: 34,
                color: colorScheme.primary,
              ),
            ),
          ),
        ),
        Text(
          l10n.subLinksScanLoginConfirmHint,
          textAlign: TextAlign.center,
          style: AppTextStyle.body.of(context).toLighter,
        ),
      ],
    );
  }

  Widget _buildDeviceInfo(BuildContext context, AppLocalizations l10n) {
    final location =
        _location ??
        (_locationFailed
            ? l10n.subLinksScanLoginLocationFailed
            : l10n.subLinksScanLoginLocationLoading);
    final ip = widget.info.ip.isEmpty ? '-' : widget.info.ip;
    return generateSection(
      title: l10n.subLinksScanLoginDeviceInfo,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.computer),
          title: Text(l10n.subLinksScanLoginPlatform),
          subtitle: Text(_platformLabel(widget.info.ua)),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.locate),
          title: Text(l10n.subLinksScanLoginLocation),
          subtitle: Text(
            location,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ListItem(
          leading: const GlyphIcon(AppGlyphs.dns),
          title: Text(l10n.subLinksScanLoginIp),
          subtitle: Text(ip),
        ),
      ],
    );
  }

  Widget _buildActions(BuildContext context, AppLocalizations l10n) {
    final colorScheme = context.colorScheme;
    final confirming = _busyAction == _QrAction.confirm;
    final rejecting = _busyAction == _QrAction.reject;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        FilledButton.icon(
          onPressed: () {
            if (!_busy) {
              unawaited(_confirm());
            }
          },
          icon: confirming
              ? ActivityIndicator(size: 18, color: colorScheme.onPrimary)
              : const GlyphIcon(AppGlyphs.check, size: 18, fill: 1),
          label: Text(
            confirming
                ? l10n.subLinksScanLoginLoading
                : l10n.subLinksScanLoginConfirm,
          ),
        ),
        OutlinedButton.icon(
          onPressed: () {
            if (!_busy) {
              unawaited(_reject());
            }
          },
          icon: rejecting
              ? ActivityIndicator(size: 18, color: colorScheme.primary)
              : const GlyphIcon(AppGlyphs.close, size: 18),
          label: Text(
            rejecting
                ? l10n.subLinksScanLoginRejecting
                : l10n.subLinksScanLoginReject,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        title: l10n.subLinksScanLoginConfirmTitle,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: context.listInsets.page().copyWith(
              top: context.contentTopPadding,
              bottom: 24 + context.bottomInset,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 20,
                  children: [
                    _buildHeader(context, l10n),
                    _buildDeviceInfo(context, l10n),
                    _buildActions(context, l10n),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

bool _isPrivateIp(String ip) {
  final address = InternetAddress.tryParse(ip);
  if (address == null) {
    return false;
  }
  if (address.isLoopback) {
    return true;
  }
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    if (bytes[0] == 10) {
      return true;
    }
    if (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) {
      return true;
    }
    if (bytes[0] == 192 && bytes[1] == 168) {
      return true;
    }
    if (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127) {
      return true;
    }
    if (bytes[0] == 169 && bytes[1] == 254) {
      return true;
    }
    if (bytes[0] == 127 || bytes[0] == 0) {
      return true;
    }
    return false;
  }
  if (bytes.length >= 2) {
    if ((bytes[0] & 0xfe) == 0xfc) {
      return true;
    }
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) {
      return true;
    }
  }
  return false;
}

String _platformLabel(String ua) {
  final lower = ua.toLowerCase();
  if (lower.contains('windows')) {
    return 'Windows';
  }
  if (lower.contains('macintosh') || lower.contains('mac os')) {
    return 'macOS';
  }
  if (lower.contains('android')) {
    return 'Android';
  }
  if (lower.contains('iphone') ||
      lower.contains('ipad') ||
      lower.contains('ios')) {
    return 'iOS';
  }
  if (lower.contains('linux')) {
    return 'Linux';
  }
  return currentAppLocalizations.subLinksScanLoginUnknownDevice;
}

Future<String?> _fetchLocation(String ip) async {
  if (InternetAddress.tryParse(ip) == null) {
    return null;
  }
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..findProxy = ((_) => 'DIRECT'),
  );
  final uri = Uri.parse(
    'http://ip-api.com/json/${Uri.encodeComponent(ip)}?lang=zh-CN',
  );
  final response = await dio.get<dynamic>(uri.toString());
  final data = response.data;
  if (data is! Map || data['status']?.toString() != 'success') {
    return null;
  }
  final city = data['city']?.toString().trim() ?? '';
  final region = data['regionName']?.toString().trim() ?? '';
  final isp = data['isp']?.toString().trim() ?? '';
  final place = [city, region].where((value) => value.isNotEmpty).join(', ');
  final text = [place, isp].where((value) => value.isNotEmpty).join('\n');
  return text.isEmpty ? null : text;
}
