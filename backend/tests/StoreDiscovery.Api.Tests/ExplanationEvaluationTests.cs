using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Xunit;

namespace StoreDiscovery.Api.Tests;

// Every reason must be backed by the item and the applied query, and the order must follow ranking.strategy.
public sealed class ExplanationEvaluationTests
{
    private const string Coordinates = "lat=25.0478&lng=121.5170";

    private static readonly IReadOnlyList<IntentCase> Cases = File
        .ReadLines(Path.Combine(AppContext.BaseDirectory, "IntentEvaluation", "discovery-intents.jsonl"))
        .Where(line => !string.IsNullOrWhiteSpace(line))
        .Select(line => JsonSerializer.Deserialize<IntentCase>(line, new JsonSerializerOptions(JsonSerializerDefaults.Web))!)
        .ToArray();

    [Fact]
    public async Task Eval_set_reasons_are_source_backed_and_order_follows_the_strategy()
    {
        using var factory = WithProvider(new SampleStoreProvider());
        using var client = factory.CreateClient();
        using var shuffledFactory = WithProvider(new ReversedSampleProvider());
        using var shuffledClient = shuffledFactory.CreateClient();
        using var unfilteredFactory = WithProvider(new UnfilteredSampleProvider());
        using var unfilteredClient = unfilteredFactory.CreateClient();
        var skipped = 0;
        var categoryMatches = 0;
        var failures = new List<string>();

        foreach (var testCase in Cases)
        {
            var path = Discover($"intent={Uri.EscapeDataString(testCase.Text)}&{(testCase.HasCoordinates ? Coordinates : "area=Taipei")}");
            using var response = await client.GetAsync(path);
            var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;
            if (response.StatusCode == HttpStatusCode.BadRequest &&
                body["error"]!["code"]!.GetValue<string>() == "UNSUPPORTED_DISCOVERY_INTENT")
            {
                skipped++;
                continue;
            }

            var applied = body["interpretation"]!["applied"]!;
            var unsupported = body["interpretation"]!["unsupported"]!.AsArray()
                .Select(phrase => phrase!["phrase"]!.GetValue<string>())
                .ToArray();
            var unfiltered = JsonNode.Parse(await unfilteredClient.GetStringAsync(path))!;
            foreach (var (label, result) in new[] { ("sample", body), ("unfiltered", unfiltered) })
            {
                failures.AddRange(Violations(
                    result,
                    applied["category"]?.GetValue<string>(),
                    applied["q"]?.GetValue<string>(),
                    unsupported).Select(violation => $"{testCase.Id} ({label}): {violation}"));
            }

            categoryMatches += Reasons(body).Count(reason => reason["signal"]!.GetValue<string>() == "categoryMatch");

            var shuffled = JsonNode.Parse(await shuffledClient.GetStringAsync(path));
            if (!JsonNode.DeepEquals(body, shuffled))
            {
                failures.Add($"{testCase.Id}: a reordered provider result changed the response");
            }
        }

        Assert.True(failures.Count == 0, string.Join(Environment.NewLine, failures));
        Assert.Equal(Cases.Count(testCase => testCase.Error == "UNSUPPORTED_DISCOVERY_INTENT"), skipped);
        Assert.True(Cases.Count - skipped >= 90, $"Only {Cases.Count - skipped} cases were evaluated.");
        Assert.True(categoryMatches > 0, "No case produced a categoryMatch reason.");
    }

    public static TheoryData<string> ScenarioNames => new(Scenarios.Keys);

    [Theory]
    [MemberData(nameof(ScenarioNames))]
    public async Task Scenario_reasons_are_source_backed_and_order_follows_the_strategy(string name)
    {
        var scenario = Scenarios[name];
        using var scenarioFactory = WithProvider(
            scenario.Stores is null ? new SampleStoreProvider() : new FixedStoreProvider(scenario.Stores));
        using var client = scenarioFactory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync(Discover(scenario.QueryString)))!;

        Assert.Empty(Violations(body, scenario.Category, scenario.Q, []));
        var items = body["items"]!.AsArray();
        Assert.Equal(scenario.Expected.Select(item => item.StoreId), items.Select(item => item!["storeId"]!.GetValue<string>()));
        Assert.Equal(
            scenario.Expected.Select(item => item.Signals),
            items.Select(item => string.Join(",", item!["reasons"]!.AsArray().Select(reason => reason!["signal"]!.GetValue<string>()))));
    }

    private static readonly IReadOnlyDictionary<string, Scenario> Scenarios = new Dictionary<string, Scenario>
    {
        ["no intent text"] = new(
            $"q=coffee&{Coordinates}",
            null,
            null,
            "coffee",
            [("sample-cafe-1", "keywordInName")]),
        ["category only"] = new(
            $"category=retail.supermarket&{Coordinates}",
            null,
            "retail.supermarket",
            null,
            [("sample-market-1", "categoryMatch")]),
        ["area search with unknown distances"] = new(
            "category=food.cafe&area=Taipei",
            [Store("far", "open", 900), Store("none", "open", null), Store("near", "open", 100)],
            "food.cafe",
            null,
            [("near", "categoryMatch"), ("far", "categoryMatch"), ("none", "categoryMatch")]),
        ["unknown open state"] = new(
            "category=food.cafe&area=Taipei",
            [Store("unknown", "unknown", 10), Store("closed", "closed", 10), Store("other", "temporarilyClosed", 10), Store("open", "open", 500)],
            "food.cafe",
            null,
            [("open", "categoryMatch"), ("unknown", "categoryMatch"), ("closed", "categoryMatch"), ("other", "categoryMatch")]),
        ["unknown category"] = new(
            "category=ramen_restaurant&area=Taipei",
            [Store("ramen", "open", 100, categories: ["ramen_restaurant"]), Store("text-hit", "open", 50, categories: ["food.restaurant"])],
            "ramen_restaurant",
            null,
            [("text-hit", ""), ("ramen", "categoryMatch")]),
        ["equal distance tie"] = new(
            "q=Beta&area=Taipei",
            [Store("b-2", "open", 100, "Beta"), Store("a-1", "open", 100, "Alpha"), Store("b-1", "open", 100, "beta")],
            null,
            "Beta",
            [("a-1", ""), ("b-1", "keywordInName"), ("b-2", "keywordInName")]),
        ["provider returns shuffled order"] = new(
            "category=food.cafe&q=Cafe&area=Taipei",
            [Store("closed", "closed", 5, "Closed Cafe"), Store("open-far", "open", 800, "Far Cafe"), Store("unknown", "unknown", 5, "Unknown"), Store("open-near", "open", 20, "Near Cafe")],
            "food.cafe",
            "Cafe",
            [("open-near", "categoryMatch,keywordInName"), ("open-far", "categoryMatch,keywordInName"), ("unknown", "categoryMatch"), ("closed", "categoryMatch,keywordInName")]),
    };

    private static IEnumerable<string> Violations(JsonNode body, string? category, string? q, IReadOnlyList<string> unsupported)
    {
        if (!JsonNode.DeepEquals(JsonNode.Parse("""{ "strategy": "openStateThenDistance" }"""), body["ranking"]))
        {
            yield return $"ranking is {body["ranking"]?.ToJsonString()}";
        }

        var items = body["items"]!.AsArray().Select(item => item!).ToArray();
        foreach (var item in items)
        {
            var categories = item["categories"]!.AsArray().Select(value => value!.GetValue<string>()).ToArray();
            var name = item["name"]!.GetValue<string>();
            foreach (var reason in item["reasons"]!.AsArray().Select(reason => reason!))
            {
                var signal = reason["signal"]!.GetValue<string>();
                var value = signal switch
                {
                    "categoryMatch" => reason["category"]!.GetValue<string>(),
                    "keywordInName" => reason["keyword"]!.GetValue<string>(),
                    _ => null,
                };
                var backed = signal switch
                {
                    "categoryMatch" => categories.Contains(value) &&
                        string.Equals(value, category, StringComparison.OrdinalIgnoreCase),
                    "keywordInName" => value == q && name.Contains(value!, StringComparison.OrdinalIgnoreCase),
                    _ => false,
                };
                if (!backed)
                {
                    yield return $"{item["storeId"]} has unbacked reason {reason.ToJsonString()}";
                }

                if (value is not null && unsupported.Any(phrase => value.Contains(phrase, StringComparison.OrdinalIgnoreCase)))
                {
                    yield return $"{item["storeId"]} reason {reason.ToJsonString()} names an unsupported phrase";
                }
            }
        }

        var sorted = items
            .OrderBy(item => item["openState"]!.GetValue<string>() switch { "open" => 0, "unknown" => 1, "closed" => 2, _ => 3 })
            .ThenBy(item => item["distanceMeters"] is null)
            .ThenBy(item => item["distanceMeters"]?.GetValue<int>())
            .ThenBy(item => item["name"]!.GetValue<string>(), StringComparer.OrdinalIgnoreCase)
            .ThenBy(item => item["storeId"]!.GetValue<string>(), StringComparer.Ordinal);
        if (!sorted.SequenceEqual(items))
        {
            yield return "items are not in openStateThenDistance order";
        }
    }

    private static IEnumerable<JsonNode> Reasons(JsonNode body) =>
        body["items"]!.AsArray().SelectMany(item => item!["reasons"]!.AsArray()).Select(reason => reason!);

    private static WebApplicationFactory<Program> WithProvider(IStoreProvider provider) =>
        new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
            builder.ConfigureServices(services =>
            {
                services.RemoveAll<IStoreProvider>();
                services.AddSingleton(provider);
                services.AddSingleton<IStartupFilter, DistinctClientAddresses>();
            }));

    private static string Discover(string queryString) => $"/api/v1/stores/discover?{queryString}";

    private static StoreSummary Store(
        string storeId,
        string openState,
        int? distanceMeters,
        string? name = null,
        string[]? categories = null) =>
        new(
            storeId,
            name ?? storeId,
            categories ?? ["food.cafe"],
            distanceMeters,
            openState,
            "Address",
            new(25.0, 121.5),
            "test");

    private sealed record Scenario(
        string QueryString,
        StoreSummary[]? Stores,
        string? Category,
        string? Q,
        (string StoreId, string Signals)[] Expected);

    private sealed record IntentCase(string Id, string Text, bool HasCoordinates, string? Error);

    // The eval set sends more requests than the per-address rate limit allows, so each comes from its own address.
    private sealed class DistinctClientAddresses : IStartupFilter
    {
        private int lastAddress;

        public Action<IApplicationBuilder> Configure(Action<IApplicationBuilder> next) => app =>
        {
            app.Use(async (context, nextMiddleware) =>
            {
                context.Connection.RemoteIpAddress = new IPAddress(Interlocked.Increment(ref lastAddress));
                await nextMiddleware();
            });
            next(app);
        };
    }

    // Like Google text search, returns stores that need not have the requested category or keyword.
    private sealed class UnfilteredSampleProvider : IStoreProvider
    {
        private readonly SampleStoreProvider inner = new();

        public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(DiscoveryQuery query, CancellationToken cancellationToken) =>
            inner.DiscoverAsync(
                new DiscoveryQuery { Lat = query.Lat, Lng = query.Lng, Area = query.Area },
                cancellationToken);

        public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
            inner.GetDetailAsync(storeId, cancellationToken);
    }

    private sealed class ReversedSampleProvider : IStoreProvider
    {
        private readonly SampleStoreProvider inner = new();

        public async Task<IReadOnlyList<StoreSummary>> DiscoverAsync(DiscoveryQuery query, CancellationToken cancellationToken) =>
            (await inner.DiscoverAsync(query, cancellationToken)).Reverse().ToArray();

        public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
            inner.GetDetailAsync(storeId, cancellationToken);
    }
}
