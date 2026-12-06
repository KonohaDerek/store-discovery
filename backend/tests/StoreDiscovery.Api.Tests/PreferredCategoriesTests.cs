using System.Net;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;
using Xunit;
using static StoreDiscovery.Api.Tests.DiscoveryTestHelpers;

namespace StoreDiscovery.Api.Tests;

public sealed class PreferredCategoriesTests
{
    public static TheoryData<string, bool> RankingFixtures => new()
    {
        { "q=a&area=Taipei", false },
        { "category=food.cafe&area=Taipei", false },
        { "q=a&lat=25.0478&lng=121.5170&radiusMeters=5000", false },
        { $"intent={Uri.EscapeDataString("營業中的咖啡")}&area=Taipei", false },
        { "q=a&area=Taipei", true },
        { "category=food.cafe&area=Taipei", true },
    };

    [Theory]
    [MemberData(nameof(RankingFixtures))]
    public async Task Responses_are_byte_for_byte_unchanged_with_preferred_categories(string query, bool fixedProvider)
    {
        using var factory = Factory(fixedProvider ? MixedStores() : null);
        using var client = factory.CreateClient();

        var baseline = await client.GetStringAsync($"/api/v1/stores/discover?{query}");

        foreach (var preferred in new[]
                 {
                     "preferredCategories=lodging.hotel,food.bar",
                     "preferredCategories=food.cafe&preferredCategories=retail.shopping",
                     "preferredCategories=",
                     "preferredCategories=%20,",
                 })
        {
            Assert.Equal(baseline, await client.GetStringAsync($"/api/v1/stores/discover?{query}&{preferred}"));
        }
    }

    [Theory]
    [InlineData("preferredCategories=Food.Cafe,food.bakery&preferredCategories=food.cafe", new[] { "food.cafe", "food.bakery" })]
    [InlineData("preferredCategories=%20food.bar%20,,LODGING.HOTEL", new[] { "food.bar", "lodging.hotel" })]
    [InlineData(
        "preferredCategories=food.cafe,food.bar,food.bakery,health.clinic,lodging.hotel",
        new[] { "food.cafe", "food.bar", "food.bakery", "health.clinic", "lodging.hotel" })]
    [InlineData(
        "preferredCategories=food.cafe,food.bar,food.bakery,health.clinic,lodging.hotel,FOOD.CAFE",
        new[] { "food.cafe", "food.bar", "food.bakery", "health.clinic", "lodging.hotel" })]
    public async Task Preferred_categories_reach_the_ranker_canonical_deduplicated_and_in_order(
        string preferred,
        string[] expected)
    {
        var ranker = new RecordingPreferenceRanker();
        using var factory = Factory(ranker: ranker);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync($"/api/v1/stores/discover?q=a&area=Taipei&{preferred}");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(expected, Assert.Single(ranker.Calls));
    }

    [Fact]
    public async Task Intent_search_keeps_the_preferred_categories()
    {
        var ranker = new RecordingPreferenceRanker();
        using var factory = Factory(ranker: ranker);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(
            $"/api/v1/stores/discover?intent={Uri.EscapeDataString("咖啡")}&area=Taipei&preferredCategories=food.bar");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(["food.bar"], Assert.Single(ranker.Calls));
    }

    [Theory]
    [InlineData("")]
    [InlineData("&preferredCategories=")]
    [InlineData("&preferredCategories=,%20,")]
    [InlineData("&preferredCategories=&preferredCategories=%20")]
    public async Task Absent_or_empty_preferred_categories_skip_the_ranker(string preferred)
    {
        var ranker = new RecordingPreferenceRanker();
        using var factory = Factory(ranker: ranker);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync($"/api/v1/stores/discover?q=a&area=Taipei{preferred}");

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Empty(ranker.Calls);
    }

    [Theory]
    [InlineData("food.cafe,food.bar,food.bakery,health.clinic,lodging.hotel,service.laundry", "service.laundry")]
    [InlineData("food.cafe,zz.unknown", "zz.unknown")]
    [InlineData("other", "other")]
    [InlineData("cafe", "cafe")]
    [InlineData("food.cafe&preferredCategories=food.cafe.x", "food.cafe.x")]
    public async Task Invalid_preferred_categories_are_rejected_without_naming_the_value(string preferred, string value)
    {
        var provider = new CountingStoreProvider();
        var ranker = new RecordingPreferenceRanker();
        using var factory = Factory(provider, ranker);
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(
            $"/api/v1/stores/discover?q=a&area=Taipei&preferredCategories={preferred}");
        var error = JsonNode.Parse(await response.Content.ReadAsStringAsync())!["error"]!;

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("INVALID_PREFERRED_CATEGORIES", error["code"]!.GetValue<string>());
        Assert.DoesNotContain(value, error["message"]!.GetValue<string>(), StringComparison.OrdinalIgnoreCase);
        Assert.False(string.IsNullOrEmpty(error["correlationId"]!.GetValue<string>()));
        Assert.Equal(0, provider.Calls);
        Assert.Empty(ranker.Calls);
    }

    [Fact]
    public async Task Existing_query_validation_runs_first()
    {
        using var factory = Factory();
        using var client = factory.CreateClient();

        using var response = await client.GetAsync("/api/v1/stores/discover?q=a&preferredCategories=other");
        var error = JsonNode.Parse(await response.Content.ReadAsStringAsync())!["error"]!;

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("INVALID_DISCOVERY_QUERY", error["code"]!.GetValue<string>());
    }

    [Fact]
    public async Task Provider_gets_the_same_query_with_or_without_preferred_categories()
    {
        var provider = new CountingStoreProvider();
        using var factory = Factory(provider);
        using var client = factory.CreateClient();

        await client.GetStringAsync("/api/v1/stores/discover?category=food.cafe&lat=25.04&lng=121.51&radiusMeters=900");
        await client.GetStringAsync(
            "/api/v1/stores/discover?category=food.cafe&lat=25.04&lng=121.51&radiusMeters=900&preferredCategories=food.bar");

        Assert.Equal(2, provider.Calls);
        Assert.Equal(provider.Queries[0], provider.Queries[1]);
    }

    [Theory]
    [InlineData("q=a&area=Taipei&preferredCategories=lodging.hotel,service.laundry", false)]
    [InlineData("intent=%E5%92%96%E5%95%A1&area=Taipei&preferredCategories=lodging.hotel,service.laundry", false)]
    [InlineData("q=a&area=Taipei&preferredCategories=lodging.hotel,service.laundry", true)]
    [InlineData("q=a&area=Taipei&preferredCategories=lodging.hotel,service.laundry,zz.sentinel", false)]
    [InlineData("q=a&preferredCategories=lodging.hotel,service.laundry", false)]
    public async Task Preferred_category_values_never_reach_the_logs(string query, bool providerFails)
    {
        var sink = new CapturingLoggerProvider();
        using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.ConfigureLogging(logging => logging.AddProvider(sink).SetMinimumLevel(LogLevel.Trace));
            if (providerFails)
            {
                builder.ConfigureTestServices(services =>
                {
                    services.RemoveAll<IStoreProvider>();
                    services.AddSingleton<IStoreProvider, ThrowingStoreProvider>();
                });
            }
        });
        using var client = factory.CreateClient();

        using var response = await client.GetAsync($"/api/v1/stores/discover?{query}");

        Assert.NotEmpty(sink.Entries);
        foreach (var value in new[] { "lodging.hotel", "service.laundry", "zz.sentinel" })
        {
            Assert.DoesNotContain(sink.Entries, entry => entry.Contains(value, StringComparison.OrdinalIgnoreCase));
        }
    }

    private static WebApplicationFactory<Program> Factory(
        IStoreProvider? provider = null,
        IPreferenceRanker? ranker = null) =>
        new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
            builder.ConfigureTestServices(services =>
            {
                if (provider is not null)
                {
                    services.RemoveAll<IStoreProvider>();
                    services.AddSingleton(provider);
                }

                if (ranker is not null)
                {
                    services.RemoveAll<IPreferenceRanker>();
                    services.AddSingleton(ranker);
                }
            }));

    private static FixedStoreProvider MixedStores() =>
        new(
            Store("closed-bar", "closed", 50, categories: ["food.bar"]),
            Store("open-hotel", "open", 900, categories: ["lodging.hotel"]),
            Store("unknown-shop", "unknown", null, categories: ["retail.shopping"]),
            Store("open-cafe", "open", 120, name: "a cafe"),
            Store("open-cafe-2", "open", 120, name: "A cafe"));

    private sealed class RecordingPreferenceRanker : IPreferenceRanker
    {
        public List<string[]> Calls { get; } = [];

        public IReadOnlyList<StoreSummary> Rank(IReadOnlyList<StoreSummary> ranked, IReadOnlyList<string> preferredCategories)
        {
            Calls.Add(preferredCategories.ToArray());
            return ranked;
        }
    }

    private sealed class CountingStoreProvider : IStoreProvider
    {
        public int Calls => Queries.Count;

        public List<string> Queries { get; } = [];

        public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(DiscoveryQuery query, CancellationToken cancellationToken)
        {
            Queries.Add($"{query.Q}|{query.Category}|{query.Lat}|{query.Lng}|{query.RadiusMeters}|{query.OpenNow}|{query.Area}|{query.Cursor}|{query.Intent}");
            return Task.FromResult<IReadOnlyList<StoreSummary>>([Store("open-cafe", "open", 10)]);
        }

        public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
            Task.FromResult<StoreDetail?>(null);
    }

    private sealed class ThrowingStoreProvider : IStoreProvider
    {
        public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(DiscoveryQuery query, CancellationToken cancellationToken) =>
            Task.FromException<IReadOnlyList<StoreSummary>>(
                new StoreProviderException("discover", new InvalidOperationException()));

        public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
            Task.FromResult<StoreDetail?>(null);
    }

    // Records each message, its structured state and its scopes, so a value cannot hide in any of them.
    private sealed class CapturingLoggerProvider : ILoggerProvider, ISupportExternalScope
    {
        private IExternalScopeProvider scopes = new LoggerExternalScopeProvider();

        public List<string> Entries { get; } = [];

        public ILogger CreateLogger(string categoryName) => new CapturingLogger(this);

        public void SetScopeProvider(IExternalScopeProvider scopeProvider) => scopes = scopeProvider;

        public void Dispose()
        {
        }

        private sealed class CapturingLogger(CapturingLoggerProvider provider) : ILogger
        {
            public IDisposable? BeginScope<TState>(TState state)
                where TState : notnull => provider.scopes.Push(state);

            public bool IsEnabled(LogLevel logLevel) => true;

            public void Log<TState>(
                LogLevel logLevel,
                EventId eventId,
                TState state,
                Exception? exception,
                Func<TState, Exception?, string> formatter)
            {
                var parts = new List<string?> { formatter(state, exception), exception?.ToString() };
                if (state is IEnumerable<KeyValuePair<string, object?>> values)
                {
                    parts.AddRange(values.Select(value => $"{value.Key}={value.Value}"));
                }

                provider.scopes.ForEachScope((scope, list) => list.Add(Describe(scope)), parts);
                lock (provider.Entries)
                {
                    provider.Entries.Add(string.Join('\n', parts));
                }
            }

            private static string? Describe(object? scope) => scope is IEnumerable<KeyValuePair<string, object>> values
                ? string.Join(',', values.Select(value => $"{value.Key}={value.Value}"))
                : scope?.ToString();
        }
    }
}
