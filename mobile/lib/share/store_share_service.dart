import 'package:share_plus/share_plus.dart';

import '../deep_links/store_deep_link.dart';

/// What the platform said about a share sheet once it closed.
enum ShareResult { shared, dismissed, unknown }

abstract interface class StoreShareService {
  Future<ShareResult> shareStore(String storeId);
}

class PlatformStoreShareService implements StoreShareService {
  const PlatformStoreShareService();

  @override
  Future<ShareResult> shareStore(String storeId) async {
    final result = await SharePlus.instance.share(
      ShareParams(uri: StoreDeepLink.forStore(storeId)),
    );
    return switch (result.status) {
      ShareResultStatus.success => ShareResult.shared,
      ShareResultStatus.dismissed => ShareResult.dismissed,
      // The platform cannot tell whether the user completed the share.
      ShareResultStatus.unavailable => ShareResult.unknown,
    };
  }
}
