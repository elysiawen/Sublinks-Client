import 'package:flutter_cache_manager/flutter_cache_manager.dart';

final avatarCacheManager = CacheManager(
  Config(
    'sublinks_avatars',
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 30,
  ),
);

Future<void> clearAvatarCache() async {
  try {
    await avatarCacheManager.emptyCache();
  } catch (_) {}
}
