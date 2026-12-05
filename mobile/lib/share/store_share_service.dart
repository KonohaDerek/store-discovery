import 'package:share_plus/share_plus.dart';

import '../deep_links/store_deep_link.dart';

abstract interface class StoreShareService {
  /// Returns false when the user dismissed the share sheet without sharing.
  Future<bool> shareStore(String storeId);
}

class PlatformStoreShareService implements StoreShareService {
  const PlatformStoreShareService();

  @override
  Future<bool> shareStore(String storeId) async {
    final result = await SharePlus.instance.share(
      ShareParams(uri: StoreDeepLink.forStore(storeId)),
    );
    // Platforms that cannot report a result say unavailable, not dismissed.
    return result.status != ShareResultStatus.dismissed;
  }
}
