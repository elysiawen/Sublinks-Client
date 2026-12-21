part of '../action.dart';

/// Everything that talks to the SubLinks service: the session, the account's
/// subscriptions, and the update the service offers.
class SubLinksAction {
  SubLinksAction(this.ref);

  final Ref ref;

  SubLinksApi? _api;
  bool _syncing = false;

  /// One client for the whole run, so its connections are reused.
  SubLinksApi get api => _api ??= SubLinksApi.direct(
    baseUrl: subLinksApiUrl,
    userAgent: globalState.ua,
  );

  SubLinksAuth get _auth => ref.read(subLinksAuthProvider.notifier);

  Future<String> _deviceInfo() async {
    if (Platform.isAndroid) {
      final deviceInfo = await app?.getSubLinksDeviceInfo();
      if (deviceInfo != null && deviceInfo.trim().isNotEmpty) {
        return deviceInfo.trim();
      }
    }
    return SubLinksDevice.hostname;
  }

  Future<SubLinksLoginResult> login({
    required String username,
    required String password,
    String? twoFactorCode,
  }) async {
    final deviceInfo = await _deviceInfo();
    final device = await SubLinksDevice.load(deviceInfo);
    final result = await api.login(
      username: username.trim(),
      password: password,
      deviceInfo: deviceInfo,
      clientId: device.clientId,
      twoFactorCode: twoFactorCode,
    );
    if (result.session case final session?) {
      await _enter(session);
    }
    return result;
  }

  Future<SubLinksDeviceAuthorization> authorizeDevice() async {
    final deviceInfo = await _deviceInfo();
    final device = await SubLinksDevice.load(deviceInfo);
    return api.authorizeDevice(
      deviceInfo: deviceInfo,
      clientId: device.clientId,
    );
  }

  Future<SubLinksDevicePoll> pollDevice(String deviceCode) async {
    final poll = await api.pollDevice(deviceCode);
    if (poll.status == SubLinksDeviceStatus.approved) {
      if (poll.session case final session?) {
        await _enter(session);
      }
    }
    return poll;
  }

  Future<SubLinksQrScanInfo> scanLoginQr(String token) {
    return api.scanQrLogin(token.trim());
  }

  Future<String?> confirmLoginQr(String token) {
    return _authorized((auth) => api.confirmQrLogin(auth, token.trim()));
  }

  Future<void> rejectLoginQr(String token) async {
    try {
      await _authorized((auth) => api.rejectQrLogin(auth, token.trim()));
    } catch (error) {
      commonPrint.log(
        'rejecting QR login failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  /// A session is only worth keeping once its subscriptions are here, so the
  /// account card and the profile list arrive together.
  Future<void> _enter(SubLinksSession session) async {
    final provision = ref.read(subLinksProvisionProvider.notifier);
    provision.start();
    try {
      await _auth.adopt(session);
      await refreshUser();
      dialogs.showBanner(
        currentAppLocalizations.subLinksSignInSuccess,
        level: BannerLevel.success,
      );
      try {
        await sync(notify: false);
      } catch (error) {
        commonPrint.log(
          'subscriptions sync failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
        dialogs.showBanner(
          currentAppLocalizations.subLinksSyncFailed(
            userFacingErrorMessage(error, currentAppLocalizations),
          ),
          level: BannerLevel.error,
        );
      }
    } finally {
      provision.finish();
    }
    unawaited(ref.read(updateActionProvider.notifier).checkUpdate());
  }

  Future<void> refreshUser() async {
    try {
      final user = await _authorized(api.fetchUser);
      if (user != null) {
        await _auth.saveUser(user);
      }
    } on SubLinksException catch (error) {
      commonPrint.log(
        'fetching the account failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  /// The server's list becomes this device's profiles: new subscriptions are
  /// added, renamed ones take the server's name, and dropped ones go.
  ///
  /// [refresh] also downloads the profiles already here, which is what the
  /// sync button does.
  Future<void> sync({bool refresh = false, bool notify = true}) async {
    if (_syncing) return;
    _syncing = true;
    final syncState = ref.read(subLinksSyncProvider.notifier)..start();
    var synced = false;
    try {
      final subscriptions = await _authorized(api.fetchSubscriptions);
      synced = await _reconcile(subscriptions, refresh: refresh);
    } finally {
      _syncing = false;
      syncState.stop();
    }
    if (synced && notify) {
      dialogs.showBanner(
        currentAppLocalizations.subLinksSyncSuccess,
        level: BannerLevel.success,
      );
    }
  }

  Future<bool> _reconcile(
    List<SubLinksSubscription> subscriptions, {
    required bool refresh,
  }) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final profiles = [
      for (final profile in ref.read(profilesProvider))
        if (profile.type == ProfileType.url) profile,
    ];
    final serverUrls = {
      for (final subscription in subscriptions) subscription.url,
    };
    for (final profile in profiles) {
      if (!serverUrls.contains(profile.url)) {
        await profilesAction.deleteProfile(profile.id);
      }
    }
    final existing = {
      for (final profile in profiles)
        if (serverUrls.contains(profile.url)) profile.url: profile,
    };
    final added = <Profile>[];
    for (final subscription in subscriptions) {
      final name = subscription.name;
      final profile = existing[subscription.url];
      if (profile == null) {
        final created = Profile.normal(label: name, url: subscription.url);
        profilesAction.putProfile(created);
        added.add(created);
        existing[subscription.url] = created;
        continue;
      }
      if (name.isNotEmpty && profile.label != name) {
        ref.read(profilesProvider.notifier).put(profile.copyWith(label: name));
      }
    }
    final downloads = [
      ...added,
      if (refresh)
        for (final profile in existing.values)
          if (!added.any((item) => item.url == profile.url)) profile,
    ];
    if (downloads.isEmpty) return true;
    final provision = ref.read(subLinksProvisionProvider.notifier);
    final provisioning = ref.read(subLinksProvisionProvider).active;
    final failures = <UpdatingMessage>[];
    for (var i = 0; i < downloads.length; i++) {
      final profile = downloads[i];
      if (provisioning) {
        provision.progress(
          label: profile.realLabel,
          index: i + 1,
          total: downloads.length,
        );
      }
      try {
        await profilesAction.updateProfile(profile);
      } catch (error) {
        failures.add(
          UpdatingMessage(
            label: profile.realLabel,
            message: userFacingErrorMessage(error, currentAppLocalizations),
          ),
        );
        if (added.contains(profile)) {
          try {
            await profilesAction.deleteProfile(profile.id);
          } catch (_) {}
        }
      }
    }
    dialogs.showFailures(failures);
    return failures.isEmpty;
  }

  /// Signs out, on purpose or because the server no longer accepts the
  /// session, and takes the subscriptions with it.
  Future<void> signOut({bool local = false}) async {
    final account = ref.read(subLinksAuthProvider);
    if (!local) {
      await api.logout(account.refreshToken);
    }
    await _auth.forget();
    await clearAvatarCache();
    final profiles = [
      for (final profile in ref.read(profilesProvider))
        if (profile.type == ProfileType.url) profile,
    ];
    final deletingCurrent = profiles.any(
      (profile) => profile.id == ref.read(currentProfileIdProvider),
    );
    if (deletingCurrent) {
      ref.read(currentProfileIdProvider.notifier).value = null;
    }
    for (final profile in profiles) {
      await ref.read(profilesActionProvider.notifier).deleteProfile(profile.id);
    }
    // Without a profile there is no config to run, so the Core stops carrying
    // the subscriptions this account no longer has.
    if (deletingCurrent) {
      ref.read(currentProfileIdProvider.notifier).value = ref
          .read(profilesProvider)
          .firstOrNull
          ?.id;
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
    dialogs.showBanner(
      local
          ? currentAppLocalizations.subLinksSessionExpired
          : currentAppLocalizations.subLinksSignedOut,
      level: local ? BannerLevel.warning : BannerLevel.success,
    );
  }

  /// Runs [run] with the session's token, renewing it once on a 401/403 and
  /// signing out when the refresh token is no good either.
  Future<T> _authorized<T>(Future<T> Function(String token) run) async {
    final account = ref.read(subLinksAuthProvider);
    final token = account.token;
    if (token == null || token.isEmpty) {
      throw const SubLinksException(
        'Not signed in',
        statusCode: HttpStatus.unauthorized,
      );
    }
    try {
      return await run(token);
    } on SubLinksException catch (error) {
      if (!error.isUnauthorized) rethrow;
      final renewed = await _renew(account.refreshToken);
      if (renewed == null) {
        await signOut(local: true);
        rethrow;
      }
      try {
        return await run(renewed);
      } on SubLinksException catch (retryError) {
        if (retryError.isUnauthorized) {
          await signOut(local: true);
        }
        rethrow;
      }
    }
  }

  Future<String?> _renew(String? refreshToken) async {
    if (refreshToken == null || refreshToken.isEmpty) return null;
    final token = await api.refresh(refreshToken);
    if (token == null) return null;
    await _auth.saveToken(token);
    return token;
  }
}

final subLinksActionProvider = Provider<SubLinksAction>(SubLinksAction.new);
