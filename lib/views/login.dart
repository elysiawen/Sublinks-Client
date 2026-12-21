import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/error_message.dart';
import 'package:fl_clash/pages/pages.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

enum _LoginMode { browser, password }

/// No session, no app: subscriptions come from the account alone.
class SubLinksAppGate extends ConsumerWidget {
  const SubLinksAppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final restored = ref.watch(
      subLinksAuthProvider.select((state) => state.restored),
    );
    if (!restored) {
      return Surface(
        color: SurfaceLevel.page.colorOf(context.colorScheme),
        child: const SizedBox.expand(),
      );
    }
    final signedIn = ref.watch(
      subLinksAuthProvider.select((state) => state.signedIn),
    );
    final provisioning = ref.watch(
      subLinksProvisionProvider.select((state) => state.active),
    );
    return signedIn && !provisioning ? const HomePage() : const LoginView();
  }
}

/// The only way into the app: without a SubLinks session there are no
/// subscriptions, and every subscription comes from one.
class LoginView extends ConsumerStatefulWidget {
  const LoginView({super.key});

  @override
  ConsumerState<LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends ConsumerState<LoginView> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();

  var _mode = _LoginMode.password;
  var _obscurePassword = true;
  var _requiresTwoFactorCode = false;
  var _busy = false;
  SubLinksDeviceAuthorization? _authorization;
  Timer? _deviceTimer;

  @override
  void dispose() {
    _deviceTimer?.cancel();
    _usernameController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _selectMode(_LoginMode mode) {
    if (_mode == mode) {
      return;
    }
    _deviceTimer?.cancel();
    setState(() {
      _mode = mode;
      _busy = false;
      _authorization = null;
    });
  }

  void _showError(String message, {BannerLevel level = BannerLevel.error}) {
    if (!mounted) {
      return;
    }
    dialogs.showBanner(message, level: level);
  }

  void _reportError(Object error) {
    if (!mounted) {
      return;
    }
    final message = error is SubLinksException
        ? error.message
        : userFacingErrorMessage(error, context.appLocalizations);
    setState(() => _busy = false);
    _showError(message);
  }

  Future<void> _signIn() async {
    if (_busy) {
      return;
    }
    final appLocalizations = context.appLocalizations;
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty) {
      _showError(appLocalizations.emptyTip(appLocalizations.username));
      return;
    }
    if (password.isEmpty) {
      _showError(appLocalizations.emptyTip(appLocalizations.password));
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(subLinksActionProvider)
          .login(
            username: username,
            password: password,
            twoFactorCode: _requiresTwoFactorCode
                ? _codeController.text.trim()
                : null,
          );
      if (!mounted) return;
      if (result.requires2FA) {
        setState(() {
          _busy = false;
          _requiresTwoFactorCode = true;
        });
        _showError(
          result.message ?? appLocalizations.subLinksTwoFactorRequired,
          level: BannerLevel.warning,
        );
        return;
      }
      // Signed in: the gate above swaps this page for the app.
    } catch (error) {
      _reportError(error);
    }
  }

  Future<void> _signInWithBrowser() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    final SubLinksDeviceAuthorization authorization;
    try {
      authorization = await ref.read(subLinksActionProvider).authorizeDevice();
    } catch (error) {
      _reportError(error);
      return;
    }
    unawaited(
      launchUrl(
        Uri.parse(authorization.verificationUri),
        mode: LaunchMode.externalApplication,
      ).catchError((Object _) => false),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _authorization = authorization;
    });
    _pollDevice(authorization);
  }

  Future<void> _openVerificationLink() async {
    final uri = _authorization?.verificationUri;
    if (uri == null) {
      return;
    }
    await launchUrl(
      Uri.parse(uri),
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false);
  }

  Future<void> _copyVerificationLink() async {
    final uri = _authorization?.verificationUri;
    if (uri == null) {
      return;
    }
    await dialogs.copy(uri);
  }

  void _pollDevice(SubLinksDeviceAuthorization authorization) {
    _deviceTimer?.cancel();
    var elapsed = Duration.zero;
    var polling = false;
    _deviceTimer = Timer.periodic(authorization.interval, (timer) async {
      if (polling) {
        return;
      }
      polling = true;
      try {
        elapsed += authorization.interval;
        if (elapsed > authorization.expiresIn) {
          timer.cancel();
          if (mounted) {
            final message = context.appLocalizations.subLinksDeviceExpired;
            setState(() => _authorization = null);
            _showError(message);
          }
          return;
        }
        try {
          final poll = await ref
              .read(subLinksActionProvider)
              .pollDevice(authorization.deviceCode);
          if (!mounted || !timer.isActive) return;
          switch (poll.status) {
            case SubLinksDeviceStatus.approved:
              timer.cancel();
              setState(() => _authorization = null);
            case SubLinksDeviceStatus.pending:
              break;
            case SubLinksDeviceStatus.denied:
              timer.cancel();
              final message = context.appLocalizations.subLinksDeviceDenied;
              setState(() => _authorization = null);
              _showError(message);
            case SubLinksDeviceStatus.expired:
              timer.cancel();
              final message = context.appLocalizations.subLinksDeviceExpired;
              setState(() => _authorization = null);
              _showError(message);
          }
        } catch (error) {
          final transient =
              error is SubLinksException &&
              (error.statusCode == null || error.statusCode! >= 500);
          if (transient) {
            return;
          }
          timer.cancel();
          if (!mounted) return;
          setState(() => _authorization = null);
          _reportError(error);
        }
      } finally {
        polling = false;
      }
    });
  }

  void _cancelDeviceLogin() {
    _deviceTimer?.cancel();
    setState(() => _authorization = null);
  }

  Widget _buildInput({
    required TextEditingController controller,
    required String label,
    bool obscure = false,
    TextInputType? keyboardType,
    ValueChanged<String>? onSubmitted,
  }) {
    return FilledInputTheme(
      borderRadius: AppRadius.lg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboardType,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(hintText: label),
      ),
    );
  }

  Widget _buildPasswordField(String label) {
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        _buildInput(
          controller: _passwordController,
          label: label,
          obscure: _obscurePassword,
          onSubmitted: (_) => _signIn(),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 4),
          child: IconButton(
            icon: GlyphIcon(
              _obscurePassword ? AppGlyphs.eye : AppGlyphs.eyeOff,
            ),
            onPressed: () {
              setState(() => _obscurePassword = !_obscurePassword);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildPasswordForm(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        _buildInput(
          controller: _usernameController,
          label: appLocalizations.username,
          keyboardType: TextInputType.text,
        ),
        _buildPasswordField(appLocalizations.password),
        if (_requiresTwoFactorCode)
          _buildInput(
            controller: _codeController,
            label: appLocalizations.twoFactorCode,
            keyboardType: TextInputType.number,
            onSubmitted: (_) => _signIn(),
          ),
        const SizedBox(height: 4),
        FilledButton(
          onPressed: _signIn,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              if (_busy)
                ActivityIndicator(
                  size: 18,
                  color: context.colorScheme.onPrimary,
                ),
              Text(appLocalizations.signIn),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDeviceForm(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final authorization = _authorization;
    if (authorization == null) {
      if (_busy) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            const Center(
              child: SizedBox(
                width: 56,
                height: 56,
                child: Center(child: ActivityIndicator(size: 52)),
              ),
            ),
            Text(
              appLocalizations.subLinksBrowserWaiting,
              textAlign: TextAlign.center,
              style: AppTextStyle.title2.of(context, emphasized: true),
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          FilledButton.icon(
            onPressed: _signInWithBrowser,
            icon: const GlyphIcon(AppGlyphs.openExternal, size: 18, fill: 1),
            label: Text(appLocalizations.subLinksBrowserLoginTab),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Center(
          child: SizedBox(
            width: 56,
            height: 56,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const ActivityIndicator(size: 52),
                GlyphIcon(
                  AppGlyphs.openExternal,
                  size: 20,
                  color: colorScheme.primary,
                ),
              ],
            ),
          ),
        ),
        Text(
          appLocalizations.subLinksBrowserWaiting,
          textAlign: TextAlign.center,
          style: AppTextStyle.title2.of(context, emphasized: true),
        ),
        DecoratedBox(
          decoration: ShapeDecoration(
            shape: AppShape.md.copyWith(
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  appLocalizations.subLinksBrowserManualCopy,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote.of(context).toLighter,
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _openVerificationLink,
                      icon: const GlyphIcon(AppGlyphs.openExternal, size: 16),
                      label: Text(appLocalizations.subLinksOpen),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyVerificationLink,
                      icon: const GlyphIcon(AppGlyphs.copy, size: 16),
                      label: Text(appLocalizations.copy),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        TextButton(
          onPressed: _cancelDeviceLogin,
          child: Text(appLocalizations.cancel),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final provision = ref.watch(subLinksProvisionProvider);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme),
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SafeArea(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const ClampingScrollPhysics(),
              slivers: [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: 24,
                      right: 24,
                      top: context.contentTopPadding + 24,
                      bottom: 32 + context.bottomInset,
                    ),
                    child: Align(
                      alignment: const Alignment(0, -0.12),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Center(
                              child: Image.asset(
                                'assets/images/icon.png',
                                width: 72,
                                height: 72,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              appName,
                              textAlign: TextAlign.center,
                              style: AppTextStyle.title2.of(
                                context,
                                emphasized: true,
                              ),
                            ),
                            if (provision.active) ...[
                              const SizedBox(height: 24),
                              _ProvisionProgress(state: provision),
                            ] else ...[
                              const SizedBox(height: 20),
                              Container(
                                padding: const EdgeInsets.all(4),
                                decoration: ShapeDecoration(
                                  color: context.colorScheme.onSurface
                                      .withValues(alpha: 0.06),
                                  shape: AppShape.md,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _LoginModeTab(
                                        selected: _mode == _LoginMode.browser,
                                        glyph: AppGlyphs.openExternal,
                                        label: context
                                            .appLocalizations
                                            .subLinksBrowserLoginTab,
                                        onPressed: () =>
                                            _selectMode(_LoginMode.browser),
                                      ),
                                    ),
                                    Expanded(
                                      child: _LoginModeTab(
                                        selected: _mode == _LoginMode.password,
                                        glyph: AppGlyphs.key,
                                        label: context
                                            .appLocalizations
                                            .subLinksPasswordLoginTab,
                                        onPressed: () =>
                                            _selectMode(_LoginMode.password),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                              _mode == _LoginMode.browser
                                  ? _buildDeviceForm(context)
                                  : _buildPasswordForm(context),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProvisionProgress extends StatelessWidget {
  const _ProvisionProgress({required this.state});

  final SubLinksProvisionState state;

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final progress = state.total > 0 ? ' (${state.index}/${state.total})' : '';
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: context.colorScheme.primary.withValues(alpha: 0.08),
        shape: AppShape.md,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            const ActivityIndicator(size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    '${l10n.subLinksDownloadingProfiles}$progress',
                    style: AppTextStyle.footnote.of(context, emphasized: true),
                  ),
                  if (state.label.isNotEmpty)
                    Text(
                      state.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote.of(context).toLighter,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LoginModeTab extends StatelessWidget {
  const _LoginModeTab({
    required this.selected,
    required this.glyph,
    required this.label,
    required this.onPressed,
  });

  final bool selected;
  final Glyph glyph;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final foreground = selected
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.7);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        decoration: ShapeDecoration(
          color: selected ? colorScheme.surface : const Color(0x00000000),
          shape: AppShape.all(10),
          shadows: selected
              ? const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            GlyphIcon(glyph, size: 18, color: foreground),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.footnote
                    .of(context, emphasized: selected)
                    .copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
