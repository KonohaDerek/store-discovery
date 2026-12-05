using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Xunit;
using static StoreDiscovery.Api.Tests.DiscoveryTestHelpers;

namespace StoreDiscovery.Api.Tests;

public sealed class DiscoveryRankingTests
{
    [Fact]
    public async Task Results_rank_open_unknown_then_closed()
    {
        var items = await Discover("q=a&area=Taipei");

        Assert.Equal(
            ["sample-cafe-1", "sample-market-1", "sample-pharmacy-1"],
            items.Select(item => item["storeId"]!.GetValue<string>()));
    }

    [Fact]
    public async Task Provider_order_is_replaced_by_open_state_ranking()
    {
        var items = await Discover(
            "q=a&area=Taipei",
            new FixedStoreProvider(
                Store("closed-1", "closed", 10),
                Store("unknown-1", "unknown", 10),
                Store("open-1", "open", 10)));

        Assert.Equal(
            ["open-1", "unknown-1", "closed-1"],
            items.Select(item => item["storeId"]!.GetValue<string>()));
    }

    [Fact]
    public async Task Nearest_comes_first_and_unknown_distance_last()
    {
        var items = await Discover(
            "q=a&area=Taipei",
            new FixedStoreProvider(
                Store("no-distance", "open", null),
                Store("far", "open", 900),
                Store("near", "open", 100)));

        Assert.Equal(
            ["near", "far", "no-distance"],
            items.Select(item => item["storeId"]!.GetValue<string>()));
    }

    [Fact]
    public async Task Equal_distance_ties_break_by_name_then_store_id()
    {
        var items = await Discover(
            "q=a&area=Taipei",
            new FixedStoreProvider(
                Store("b-2", "open", 100, "Beta"),
                Store("b-1", "open", 100, "beta"),
                Store("a-1", "open", 100, "Alpha")));

        Assert.Equal(
            ["a-1", "b-1", "b-2"],
            items.Select(item => item["storeId"]!.GetValue<string>()));
    }

    [Fact]
    public async Task Coordinates_replace_fixture_distance_and_apply_radius()
    {
        var items = await Discover("q=a&lat=25.0478&lng=121.5170&radiusMeters=1000");

        Assert.Equal("sample-cafe-1", items[0]["storeId"]!.GetValue<string>());
        Assert.Equal(0, items[0]["distanceMeters"]!.GetValue<int>());
        Assert.Equal(2, items.Count);
        Assert.All(items, item => Assert.True(item["distanceMeters"]!.GetValue<int>() <= 1000));
    }

    [Fact]
    public async Task Category_filter_is_case_insensitive()
    {
        var items = await Discover("category=FOOD.CAFE&area=Taipei");

        var item = Assert.Single(items);
        Assert.Equal("sample-cafe-1", item["storeId"]!.GetValue<string>());
    }

    [Fact]
    public async Task Open_now_filter_excludes_unknown_and_closed_stores()
    {
        var items = await Discover("q=a&area=Taipei&openNow=true");

        var item = Assert.Single(items);
        Assert.Equal("sample-cafe-1", item["storeId"]!.GetValue<string>());
        Assert.Equal("open", item["openState"]!.GetValue<string>());
    }

    [Fact]
    public async Task Category_match_names_the_store_category_in_the_store_casing()
    {
        var body = await DiscoverBody("category=FOOD.CAFE&area=Taipei");

        AssertJson("""{ "strategy": "openStateThenDistance" }""", body["ranking"]);
        AssertJson(
            """[ { "signal": "categoryMatch", "category": "food.cafe" } ]""",
            Assert.Single(body["items"]!.AsArray())!["reasons"]);
    }

    [Fact]
    public async Task Keyword_reason_is_given_only_when_the_name_contains_the_keyword()
    {
        var items = await Discover(
            "q=coffee&area=Taipei",
            new FixedStoreProvider(
                Store("tea-1", "open", 100, "Tea House"),
                Store("coffee-1", "open", 200, "Corner COFFEE Bar")));

        AssertJson("[]", items[0]["reasons"]);
        AssertJson("""[ { "signal": "keywordInName", "keyword": "coffee" } ]""", items[1]["reasons"]);
    }

    [Fact]
    public async Task Requested_category_missing_from_the_store_gives_no_reason()
    {
        var items = await Discover(
            "category=food.cafe&area=Taipei",
            new FixedStoreProvider(Store("restaurant-1", "open", 100, categories: ["food.restaurant"])));

        AssertJson("[]", Assert.Single(items)["reasons"]);
    }

    [Fact]
    public async Task Store_detail_has_no_reasons()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync("/api/v1/stores/sample-cafe-1"))!;

        Assert.False(body.AsObject().ContainsKey("reasons"));
    }

    private static async Task<IReadOnlyList<JsonNode>> Discover(string queryString, IStoreProvider? provider = null)
    {
        var body = await DiscoverBody(queryString, provider);
        return body["items"]!.AsArray().Select(item => item!).ToArray();
    }

    private static async Task<JsonNode> DiscoverBody(string queryString, IStoreProvider? provider = null)
    {
        using var factory = provider is null
            ? new WebApplicationFactory<Program>()
            : new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
                builder.ConfigureServices(services =>
                {
                    services.RemoveAll<IStoreProvider>();
                    services.AddSingleton<IStoreProvider>(provider!);
                }));
        using var client = factory.CreateClient();

        return JsonNode.Parse(await client.GetStringAsync($"/api/v1/stores/discover?{queryString}"))!;
    }
}

internal static class DiscoveryTestHelpers
{
    public static void AssertJson(string expected, JsonNode? actual) =>
        Assert.True(
            JsonNode.DeepEquals(JsonNode.Parse(expected), actual),
            $"Expected {expected} but got {actual?.ToJsonString()}");

    public static StoreSummary Store(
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
}

internal sealed class FixedStoreProvider(params StoreSummary[] stores) : IStoreProvider
{
    public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(DiscoveryQuery query, CancellationToken cancellationToken) =>
        Task.FromResult<IReadOnlyList<StoreSummary>>(stores);

    public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
        Task.FromResult<StoreDetail?>(null);
}
