import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'analytics/analytics.dart';
import 'api/discovery_api_client.dart';
import 'config/app_config.dart';
import 'deep_links/store_deep_link.dart';
import 'deep_links/store_link_source.dart';
import 'l10n/app_localizations.dart';
import 'location/location_service.dart';
import 'map/store_map_view.dart';
import 'navigation/navigation_service.dart';
import 'personalization/preference_profile.dart';
import 'share/store_share_service.dart';

class RecentSearch {
  const RecentSearch({
    required this.query,
    required this.category,
    required this.area,
  });

  final String query;
  final String category;
  final String area;

  String get label =>
      [query, category, area].where((value) => value.isNotEmpty).join(' · ');

  bool matches(String otherQuery, String otherCategory, String otherArea) =>
      query == otherQuery && category == otherCategory && area == otherArea;
}

void main() {
  final config = AppConfig.fromEnvironment();
  runApp(
    StoreDiscoveryApp(
      apiClient: config.isConfigured
          ? DiscoveryApiClient(baseUri: config.apiUri)
          : null,
      locationService: const DeviceLocationService(),
    ),
  );
}

class StoreDiscoveryApp extends StatefulWidget {
  const StoreDiscoveryApp({
    super.key,
    this.apiClient,
    this.locationService,
    this.locale,
    this.linkSource,
    this.shareService,
    this.navigationService,
    this.analytics,
  });

  final DiscoveryApiClient? apiClient;
  final LocationService? locationService;
  final Locale? locale;
  final StoreLinkSource? linkSource;
  final StoreShareService? shareService;
  final NavigationService? navigationService;
  final Analytics? analytics;

  @override
  State<StoreDiscoveryApp> createState() => _StoreDiscoveryAppState();
}

class _StoreDiscoveryAppState extends State<StoreDiscoveryApp> {
  final navigatorKey = GlobalKey<NavigatorState>();
  late final Analytics analytics =
      widget.analytics ?? Analytics.platformDefault();
  late final StoreLinkSource linkSource;
  late final StreamSubscription<Uri> linkSubscription;
  Uri? pendingLink;
  String? lastHandledLink;

  @override
  void initState() {
    super.initState();
    linkSource = widget.linkSource ?? AppLinksStoreLinkSource();
    linkSubscription = linkSource.linkStream.listen(
      handleIncomingLink,
      onError: (_) {},
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final pending = pendingLink;
      pendingLink = null;
      if (pending != null) handleIncomingLink(pending);
      await loadInitialLink();
    });
  }

  @override
  void dispose() {
    linkSubscription.cancel();
    super.dispose();
  }

  Future<void> loadInitialLink() async {
    final uri = await linkSource.initialLink();
    if (mounted && uri != null) handleIncomingLink(uri);
  }

  void handleIncomingLink(Uri uri) {
    if (navigatorKey.currentState == null) {
      pendingLink = uri;
      return;
    }

    final linkKey = uri.toString();
    if (linkKey == lastHandledLink) return;
    lastHandledLink = linkKey;

    final storeId = StoreDeepLink.storeIdFrom(uri);
    final context = navigatorKey.currentContext;
    if (storeId == null) {
      if (context != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).invalidStoreLink),
          ),
        );
      }
      return;
    }

    final apiClient = widget.apiClient;
    final navigator = navigatorKey.currentState;
    if (apiClient == null || navigator == null) {
      if (context != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context).storeLinkUnavailable),
          ),
        );
      }
      return;
    }

    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => StoreDetailPage(
          apiClient: apiClient,
          storeId: storeId,
          source: StoreOpenSource.deepLink,
          shareService: widget.shareService,
          navigationService: widget.navigationService,
          analytics: analytics,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: widget.locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      localeResolutionCallback: (locale, _) => locale?.languageCode == 'zh'
          ? const Locale('zh', 'TW')
          : const Locale('en'),
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: DiscoveryHomePage(
        apiClient: widget.apiClient,
        locationService: widget.locationService,
        shareService: widget.shareService,
        navigationService: widget.navigationService,
        analytics: analytics,
      ),
    );
  }
}

class DiscoveryHomePage extends StatefulWidget {
  const DiscoveryHomePage({
    super.key,
    required this.analytics,
    this.apiClient,
    this.locationService,
    this.shareService,
    this.navigationService,
  });

  final DiscoveryApiClient? apiClient;
  final LocationService? locationService;
  final StoreShareService? shareService;
  final NavigationService? navigationService;
  final Analytics analytics;

  @override
  State<DiscoveryHomePage> createState() => _DiscoveryHomePageState();
}

class _DiscoveryHomePageState extends State<DiscoveryHomePage> {
  static const maxRecentSearches = 5;
  static const maxQueryLength = 200;

  final queryController = TextEditingController();
  final categoryController = TextEditingController();
  final radiusController = TextEditingController();
  final areaController = TextEditingController();
  final favoriteStores = <StoreSummary>[];
  final recentSearches = <RecentSearch>[];
  final preferences = PreferenceProfile();
  List<StoreSummary> results = const [];
  DiscoveryInterpretation? interpretation;
  RankingStrategy? ranking;
  // Controls the last interpretation filled in. While a control still holds
  // that value it is not sent as an explicit filter, so a new sentence can
  // change it.
  DiscoveryConstraints? prefilled;
  String? errorMessage;
  String? locationMessage;
  LocationPoint? location;
  bool isLoading = false;
  bool isLocating = false;
  bool hasSearched = false;
  bool openNow = false;

  @override
  void dispose() {
    queryController.dispose();
    categoryController.dispose();
    radiusController.dispose();
    areaController.dispose();
    super.dispose();
  }

  Future<void> search() async {
    final l10n = AppLocalizations.of(context);
    final query = queryController.text.trim();
    final inferred = query.isEmpty ? null : prefilled;
    final categoryText = categoryController.text.trim();
    final category = categoryText == inferred?.category ? '' : categoryText;
    final radiusText = radiusController.text.trim();
    final area = areaController.text.trim();
    final parsedRadius = radiusText.isEmpty ? null : int.tryParse(radiusText);
    final radius = parsedRadius == inferred?.radiusMeters ? null : parsedRadius;
    // Turning off an open-now switch the sentence filled in sends false, so it
    // overrides the phrase instead of being filled in again.
    final bool? sendOpenNow = inferred?.openNow == true
        ? (openNow ? null : false)
        : (openNow ? true : null);
    if (widget.apiClient == null) {
      setState(() => errorMessage = l10n.searchNotConfigured);
      return;
    }
    if ((query.isEmpty && category.isEmpty) ||
        (area.isEmpty && location == null)) {
      setState(() => errorMessage = l10n.enterQueryAndArea);
      return;
    }
    if (query.length > maxQueryLength) {
      setState(() => errorMessage = l10n.queryTooLong);
      return;
    }
    if (radiusText.isNotEmpty &&
        (parsedRadius == null || parsedRadius < 1 || parsedRadius > 50000)) {
      setState(() => errorMessage = l10n.enterValidRadius);
      return;
    }
    if (radius != null && location == null) {
      setState(() => errorMessage = l10n.radiusRequiresLocation);
      return;
    }

    widget.analytics.track(
      SearchSubmitted(
        locationSource: location == null
            ? LocationSource.manualArea
            : LocationSource.deviceLocation,
        hasQuery: query.isNotEmpty,
        hasCategory: categoryText.isNotEmpty,
        openNow: openNow,
        radius: RadiusBucket.of(parsedRadius),
      ),
    );
    setState(() {
      isLoading = true;
      errorMessage = null;
      results = const [];
      interpretation = null;
      ranking = null;
      hasSearched = true;
    });

    var completed = const SearchCompleted.error();
    try {
      final response = await widget.apiClient!.discover(
        query: query,
        category: category.isEmpty ? null : category,
        area: area.isEmpty ? null : area,
        latitude: location?.latitude,
        longitude: location?.longitude,
        radiusMeters: radius,
        openNow: sendOpenNow,
        preferredCategories: preferences.preferredCategories,
      );
      completed = SearchCompleted.results(response.items.length);
      if (!mounted) return;
      setState(() {
        final applied = response.interpretation?.applied;
        rememberRecentSearch(query, category, area, applied?.category);
        results = response.items;
        interpretation = response.interpretation;
        ranking = response.ranking;
        prefilled = applied == null
            ? null
            : DiscoveryConstraints(
                category: category.isEmpty ? applied.category : null,
                openNow: sendOpenNow == null ? applied.openNow : null,
                radiusMeters: radius == null ? applied.radiusMeters : null,
              );
        if (applied != null) {
          categoryController.text = applied.category ?? '';
          radiusController.text = applied.radiusMeters?.toString() ?? '';
          openNow = applied.openNow ?? false;
        }
      });
    } on DiscoveryApiException catch (error) {
      if (!mounted) return;
      setState(() => errorMessage = discoveryErrorMessage(error, l10n));
    } catch (_) {
      if (!mounted) return;
      setState(() => errorMessage = l10n.unableReachDiscovery);
    } finally {
      // Exactly one search_completed per search_submitted, set by the API call.
      widget.analytics.track(completed);
      if (mounted) setState(() => isLoading = false);
    }
  }

  /// A recent search's preference signal lives exactly as long as its entry.
  void rememberRecentSearch(
    String query,
    String category,
    String area,
    String? appliedCategory,
  ) {
    if (area.isEmpty) return;
    recentSearches.removeWhere((recent) {
      final repeated = recent.matches(query, category, area);
      if (repeated) preferences.removeSearch(recent);
      return repeated;
    });
    final entry = RecentSearch(query: query, category: category, area: area);
    recentSearches.insert(0, entry);
    preferences.addSearch(
      entry,
      appliedCategory: appliedCategory,
      typedCategory: category,
    );
    if (recentSearches.length > maxRecentSearches) {
      preferences.removeSearch(recentSearches.removeLast());
    }
  }

  Future<void> repeatRecentSearch(RecentSearch recent) async {
    queryController.text = recent.query;
    categoryController.text = recent.category;
    areaController.text = recent.area;
    radiusController.clear();
    openNow = false;
    prefilled = null;
    location = null;
    locationMessage = null;
    await search();
  }

  void clearRecentSearches() {
    setState(() {
      recentSearches.clear();
      preferences.clearSearches();
    });
  }

  bool isFavorite(StoreSummary store) =>
      favoriteStores.any((favorite) => favorite.storeId == store.storeId);

  void toggleFavorite(StoreSummary store) {
    setState(() {
      final index = favoriteStores.indexWhere(
        (favorite) => favorite.storeId == store.storeId,
      );
      if (index >= 0) {
        favoriteStores.removeAt(index);
        preferences.removeFavorite(store.storeId);
      } else {
        favoriteStores.insert(0, store);
        preferences.addFavorite(store.storeId, store.categories);
      }
    });
  }

  /// Only current results show reasons: a favorite's reasons belong to the
  /// search it was saved from.
  Widget storeTile(
    StoreSummary store,
    AppLocalizations l10n, {
    required StoreOpenSource source,
  }) {
    final withReasons = source == StoreOpenSource.searchResults;
    final categories = store.categories.join(', ');
    final distance = store.distanceMeters == null
        ? l10n.distanceUnknown
        : l10n.meters(store.distanceMeters!);
    final openState = l10n.openState(store.openState);
    final reasons = withReasons ? l10n.reasonsLine(store.reasons) : '';
    final favorite = isFavorite(store);
    return Semantics(
      button: true,
      label: l10n.resultLabel(
        store.name,
        categories,
        distance,
        openState,
        reasons,
      ),
      hint: l10n.openStoreDetails,
      child: Card(
        child: ListTile(
          title: Text(store.name),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$categories · $distance\n'
                '${store.addressSummary}\n$openState',
              ),
              // The tile's label already carries the reasons, so they are
              // read once.
              if (reasons.isNotEmpty) ExcludeSemantics(child: Text(reasons)),
            ],
          ),
          trailing: IconButton(
            icon: Icon(favorite ? Icons.star : Icons.star_border),
            tooltip: l10n.favoriteAction(favorite),
            onPressed: () => toggleFavorite(store),
          ),
          onTap: widget.apiClient == null
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => StoreDetailPage(
                      apiClient: widget.apiClient!,
                      storeId: store.storeId,
                      source: source,
                      shareService: widget.shareService,
                      navigationService: widget.navigationService,
                      analytics: widget.analytics,
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Future<void> useCurrentLocation() async {
    final l10n = AppLocalizations.of(context);
    final service = widget.locationService;
    if (service == null) {
      setState(() => locationMessage = l10n.locationNotConfigured);
      return;
    }

    setState(() {
      isLocating = true;
      locationMessage = null;
      errorMessage = null;
    });
    final areaBefore = areaController.text;

    try {
      final current = await service.currentLocation();
      if (!mounted) return;
      // An area typed while locating wins over the late device location.
      if (areaController.text != areaBefore) return;
      setState(() {
        location = current;
        areaController.clear();
        locationMessage = l10n.usingDeviceLocation;
      });
    } on LocationException catch (error) {
      if (!mounted) return;
      setState(() {
        location = null;
        locationMessage = locationErrorMessage(error, l10n);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        location = null;
        locationMessage = l10n.unableReadLocation;
      });
    } finally {
      if (mounted) setState(() => isLocating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Semantics(header: true, child: Text(l10n.intro)),
          const SizedBox(height: 16),
          TextField(
            controller: queryController,
            decoration: InputDecoration(
              labelText: l10n.queryLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: categoryController,
            decoration: InputDecoration(
              labelText: l10n.categoryLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: radiusController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: l10n.radiusLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: areaController,
            onChanged: (value) {
              if (value.trim().isEmpty ||
                  (location == null && locationMessage == null)) {
                return;
              }
              setState(() {
                location = null;
                locationMessage = null;
              });
            },
            decoration: InputDecoration(
              labelText: l10n.areaLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: isLocating ? null : useCurrentLocation,
            icon: const Icon(Icons.my_location),
            label: Text(isLocating ? l10n.locating : l10n.useLocation),
          ),
          if (locationMessage != null) ...[
            const SizedBox(height: 8),
            Semantics(liveRegion: true, child: Text(locationMessage!)),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.openNow),
            value: openNow,
            onChanged: isLoading || isLocating
                ? null
                : (value) => setState(() => openNow = value),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: isLoading || isLocating ? null : search,
            child: Text(isLoading ? l10n.searching : l10n.search),
          ),
          if (recentSearches.isNotEmpty) ...[
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Semantics(header: true, child: Text(l10n.recentSearches)),
                TextButton(
                  onPressed: clearRecentSearches,
                  child: Text(l10n.clearRecentSearches),
                ),
              ],
            ),
            ...recentSearches.map(
              (recent) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history),
                title: Text(recent.label),
                onTap: () => repeatRecentSearch(recent),
              ),
            ),
          ],
          if (favoriteStores.isNotEmpty) ...[
            const SizedBox(height: 24),
            Semantics(header: true, child: Text(l10n.favorites)),
            ...favoriteStores.map(
              (store) =>
                  storeTile(store, l10n, source: StoreOpenSource.favorites),
            ),
          ],
          if (errorMessage != null) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: Text(
                errorMessage!,
                style: TextStyle(color: Colors.red.shade700),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: isLoading ? null : search,
              child: Text(l10n.retry),
            ),
          ],
          if (interpretation case final interpreted?) ...[
            const SizedBox(height: 16),
            if (l10n.appliedConstraints(interpreted.applied) case final line
                when line.isNotEmpty)
              Text(line),
            ...interpreted.unsupported.map(
              (unsupported) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline),
                title: Text(l10n.unsupportedNotice(unsupported)),
              ),
            ),
          ],
          if (results.isNotEmpty)
            if (ranking case final ranking?)
              if (l10n.rankingSummary(ranking) case final line
                  when line.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(line),
              ],
          ...results.map(
            (store) =>
                storeTile(store, l10n, source: StoreOpenSource.searchResults),
          ),
          if (hasSearched && results.isEmpty && errorMessage == null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(l10n.noStores),
            ),
        ],
      ),
    );
  }
}

class StoreDetailPage extends StatefulWidget {
  const StoreDetailPage({
    super.key,
    required this.apiClient,
    required this.storeId,
    required this.source,
    required this.analytics,
    this.shareService,
    this.navigationService,
  });

  final DiscoveryApiClient apiClient;
  final String storeId;
  final StoreOpenSource source;
  final Analytics analytics;
  final StoreShareService? shareService;
  final NavigationService? navigationService;

  @override
  State<StoreDetailPage> createState() => _StoreDetailPageState();
}

class _StoreDetailPageState extends State<StoreDetailPage> {
  late Future<StoreDetail> detailFuture;

  @override
  void initState() {
    super.initState();
    widget.analytics.track(StoreOpened(widget.source));
    loadDetail();
  }

  void loadDetail() {
    detailFuture = widget.apiClient.getStore(widget.storeId);
  }

  Future<void> shareStore() async {
    try {
      final result =
          await (widget.shareService ?? const PlatformStoreShareService())
              .shareStore(widget.storeId);
      // A dismissed share sheet is neither a share nor a failure.
      final outcome = switch (result) {
        ShareResult.shared => ShareOutcome.shared,
        ShareResult.unknown => ShareOutcome.unknown,
        ShareResult.dismissed => null,
      };
      if (outcome != null) widget.analytics.track(StoreShared(outcome));
    } catch (_) {
      widget.analytics.track(const StoreShared(ShareOutcome.failed));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).unableShareStore)),
      );
    }
  }

  Future<void> openNavigation(String target) async {
    try {
      final opened =
          await (widget.navigationService ?? PlatformNavigationService()).open(
            target,
          );
      widget.analytics.track(
        NavigationOpened(
          opened ? NavigationOutcome.opened : NavigationOutcome.failed,
        ),
      );
      if (!mounted || opened) return;
      showNavigationError();
    } catch (_) {
      widget.analytics.track(const NavigationOpened(NavigationOutcome.failed));
      if (mounted) showNavigationError();
    }
  }

  void showNavigationError() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).unableOpenNavigation),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.storeDetails),
        actions: [
          IconButton(
            tooltip: l10n.shareStore,
            icon: const Icon(Icons.share),
            onPressed: shareStore,
          ),
        ],
      ),
      body: FutureBuilder<StoreDetail>(
        future: detailFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            final message = error is DiscoveryApiException
                ? discoveryErrorMessage(error, l10n)
                : l10n.unableLoadDetails;
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(message),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => setState(() => loadDetail()),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            );
          }

          final store = snapshot.data!;
          final address = store.address ?? l10n.unknownValue;
          final businessHours = store.businessHours.isEmpty
              ? l10n.unknownValue
              : store.businessHours.join('\n');
          final phone = store.phone ?? l10n.unknownValue;
          final website = store.website ?? l10n.unknownValue;
          final navigationTarget = store.navigationTarget ?? l10n.unknownValue;
          final attribution = store.attribution ?? l10n.unknownValue;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                store.name,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              Text(l10n.openState(store.openState)),
              const SizedBox(height: 12),
              if (store.location != null)
                StoreMapView(
                  coordinates: store.location!,
                  markerId: widget.storeId,
                  markerTitle: store.name,
                  semanticsLabel: l10n.storeMap(store.name),
                )
              else
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.map_outlined),
                    title: Text(l10n.mapUnavailable),
                  ),
                ),
              if (store.navigationTarget != null) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => openNavigation(store.navigationTarget!),
                  icon: const Icon(Icons.directions),
                  label: Text(l10n.openNavigation),
                ),
              ],
              const SizedBox(height: 12),
              Semantics(
                label: '${l10n.address}: $address',
                child: Text(address),
              ),
              const SizedBox(height: 12),
              Semantics(
                label: '${l10n.businessHours}: $businessHours',
                child: Text(businessHours),
              ),
              Semantics(label: '${l10n.phone}: $phone', child: Text(phone)),
              Semantics(
                label: '${l10n.website}: $website',
                child: Text(website),
              ),
              Semantics(
                label: '${l10n.navigationTarget}: $navigationTarget',
                child: Text(navigationTarget),
              ),
              Semantics(
                label: '${l10n.attribution}: $attribution',
                child: Text(attribution),
              ),
            ],
          );
        },
      ),
    );
  }
}

String discoveryErrorMessage(
  DiscoveryApiException error,
  AppLocalizations l10n,
) => switch (error.failure) {
  DiscoveryFailure.timeout => l10n.discoveryTimedOut,
  DiscoveryFailure.network => l10n.noNetwork,
  DiscoveryFailure.unavailable => l10n.discoveryUnavailable,
  DiscoveryFailure.invalidResponse => l10n.invalidDiscoveryResponse,
  DiscoveryFailure.unsupportedIntent => l10n.unsupportedIntent,
};

String locationErrorMessage(LocationException error, AppLocalizations l10n) =>
    switch (error.failure) {
      LocationFailure.servicesDisabled => l10n.locationServicesDisabled,
      LocationFailure.permissionDenied => l10n.locationPermissionDenied,
      LocationFailure.permissionDeniedForever =>
        l10n.locationPermissionDisabled,
      LocationFailure.unknown => l10n.unableReadLocation,
    };
