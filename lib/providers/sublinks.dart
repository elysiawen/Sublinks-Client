import 'package:fl_clash/common/common.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What this install holds of a SubLinks account.
///
/// [restored] tells "signed out" apart from "the saved session is not read
/// yet", so the gate never shows the sign-in screen to someone who has it.
@immutable
class SubLinksAccount {
  const SubLinksAccount({
    this.restored = false,
    this.token,
    this.refreshToken,
    this.user,
  });

  final bool restored;
  final String? token;
  final String? refreshToken;
  final SubLinksUser? user;

  bool get signedIn => token != null && token!.isNotEmpty;
}

/// Written by `SubLinksAction` alone; the preferences file is its store.
class SubLinksAuth extends Notifier<SubLinksAccount> {
  @override
  SubLinksAccount build() => const SubLinksAccount();

  Future<void> restore() async {
    final token = await preferences.getSubLinksToken();
    final refreshToken = await preferences.getSubLinksRefreshToken();
    final user = await preferences.getSubLinksUser();
    state = SubLinksAccount(
      restored: true,
      token: token,
      refreshToken: refreshToken,
      user: user == null ? null : SubLinksUser(user),
    );
  }

  Future<void> adopt(SubLinksSession session) async {
    await preferences.saveSubLinksToken(session.token);
    await preferences.saveSubLinksRefreshToken(session.refreshToken);
    await preferences.saveSubLinksUser(session.user);
    state = SubLinksAccount(
      restored: true,
      token: session.token,
      refreshToken: session.refreshToken,
      user: session.user == null ? null : SubLinksUser(session.user!),
    );
  }

  Future<void> saveToken(String token) async {
    await preferences.saveSubLinksToken(token);
    state = SubLinksAccount(
      restored: true,
      token: token,
      refreshToken: state.refreshToken,
      user: state.user,
    );
  }

  Future<void> saveUser(Map<String, Object?>? user) async {
    await preferences.saveSubLinksUser(user);
    state = SubLinksAccount(
      restored: true,
      token: state.token,
      refreshToken: state.refreshToken,
      user: user == null ? null : SubLinksUser(user),
    );
  }

  Future<void> forget() async {
    await preferences.clearSubLinksSession();
    state = const SubLinksAccount(restored: true);
  }
}

final subLinksAuthProvider = NotifierProvider<SubLinksAuth, SubLinksAccount>(
  SubLinksAuth.new,
);

/// Whether a subscription sync is under way, for the buttons that start one.
class SubLinksSync extends Notifier<bool> {
  @override
  bool build() => false;

  void start() => state = true;

  void stop() => state = false;
}

final subLinksSyncProvider = NotifierProvider<SubLinksSync, bool>(
  SubLinksSync.new,
);

/// What the sign-in screen shows while the account's subscriptions are being
/// downloaded, before the app itself opens.
@immutable
class SubLinksProvisionState {
  const SubLinksProvisionState({
    this.active = false,
    this.label = '',
    this.index = 0,
    this.total = 0,
  });

  final bool active;
  final String label;
  final int index;
  final int total;
}

class SubLinksProvision extends Notifier<SubLinksProvisionState> {
  @override
  SubLinksProvisionState build() => const SubLinksProvisionState();

  void start() => state = const SubLinksProvisionState(active: true);

  void progress({
    required String label,
    required int index,
    required int total,
  }) {
    state = SubLinksProvisionState(
      active: true,
      label: label,
      index: index,
      total: total,
    );
  }

  void finish() => state = const SubLinksProvisionState();
}

final subLinksProvisionProvider =
    NotifierProvider<SubLinksProvision, SubLinksProvisionState>(
      SubLinksProvision.new,
    );
