using System.Net;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class DiscoveryIntentEndpointTests
{
    private const string WorkedExample = "附近適合帶小孩、現在還有開的咖啡店";
    private const string Coordinates = "lat=25.0478&lng=121.5170";

    [Fact]
    public async Task Worked_example_returns_the_open_cafe_and_names_the_unchecked_phrase()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(Discover($"intent={Encode(WorkedExample)}&{Coordinates}"));
        var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(
            ["sample-cafe-1"],
            body["items"]!.AsArray().Select(item => item!["storeId"]!.GetValue<string>()));
        AssertJson(
            """
            {
              "parser": "rules-v1",
              "applied": { "category": "food.cafe", "openNow": true, "radiusMeters": null, "q": null },
              "unsupported": [ { "phrase": "適合帶小孩", "reason": "noFactualField" } ],
              "fallback": "none"
            }
            """,
            body["interpretation"]);
        AssertJson("""[ { "signal": "categoryMatch", "category": "food.cafe" } ]""", body["items"]![0]!["reasons"]);
        AssertJson("""{ "strategy": "openStateThenDistance" }""", body["ranking"]);
    }

    [Fact]
    public async Task Intent_results_carry_only_the_store_summary_fields()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync(
            Discover($"intent={Encode("附近適合帶小孩、寵物友善的超市")}&{Coordinates}")))!;

        var items = body["items"]!.AsArray();
        Assert.NotEmpty(items);
        Assert.All(items, item => Assert.Equal(
            ["addressSummary", "categories", "distanceMeters", "location", "name", "openState", "reasons", "source", "storeId"],
            item!.AsObject().Select(property => property.Key).Order(StringComparer.Ordinal)));
    }

    [Fact]
    public async Task Intent_request_makes_exactly_one_provider_call_with_the_merged_query()
    {
        var provider = new CountingStoreProvider();
        using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
            builder.ConfigureServices(services =>
            {
                services.RemoveAll<IStoreProvider>();
                services.AddSingleton<IStoreProvider>(provider);
            }));
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(Discover($"intent={Encode(WorkedExample)}&{Coordinates}"));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        var query = Assert.Single(provider.Queries);
        Assert.Equal(
            ("food.cafe", true, (string?)null, (int?)null, (string?)null),
            (query.Category, query.OpenNow, query.Q, query.RadiusMeters, query.Intent));
    }

    [Fact]
    public async Task Unrecognized_text_falls_back_to_a_keyword_search()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync(Discover($"intent={Encode("拉麵")}&{Coordinates}")))!;

        AssertJson(
            """
            {
              "parser": "rules-v1",
              "applied": { "category": null, "openNow": null, "radiusMeters": null, "q": "拉麵" },
              "unsupported": [],
              "fallback": "keyword"
            }
            """,
            body["interpretation"]);
    }

    [Fact]
    public async Task Intent_with_only_unsupported_phrases_is_rejected()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(Discover($"intent={Encode("適合帶小孩的")}&{Coordinates}"));
        var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Equal("UNSUPPORTED_DISCOVERY_INTENT", body["error"]!["code"]!.GetValue<string>());
    }

    [Theory]
    [InlineData("intent=cafe&q=cafe&area=Taipei")]
    [InlineData("intent=cafe&q=cafe&lat=25.0478&lng=121.5170")]
    public async Task Intent_and_q_together_are_rejected(string queryString)
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(Discover(queryString));

        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        Assert.Contains("INVALID_DISCOVERY_QUERY", await response.Content.ReadAsStringAsync());
    }

    [Theory]
    [InlineData(200, HttpStatusCode.OK)]
    [InlineData(201, HttpStatusCode.BadRequest)]
    public async Task Intent_is_limited_to_200_characters(int length, HttpStatusCode expected)
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();
        var intent = "cafe" + new string('x', length - 4);

        using var response = await client.GetAsync(Discover($"intent={intent}&area=Taipei"));

        Assert.Equal(expected, response.StatusCode);
    }

    [Fact]
    public async Task Explicit_params_override_parsed_values()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync(Discover(
            $"intent={Encode("現在有開的咖啡店")}&openNow=false&category=health.pharmacy&{Coordinates}")))!;

        Assert.Equal(
            ["sample-pharmacy-1"],
            body["items"]!.AsArray().Select(item => item!["storeId"]!.GetValue<string>()));
        AssertJson(
            """{ "category": "health.pharmacy", "openNow": false, "radiusMeters": null, "q": null }""",
            body["interpretation"]!["applied"]);
    }

    [Fact]
    public async Task Structured_request_has_no_interpretation()
    {
        using var factory = new WebApplicationFactory<Program>();
        using var client = factory.CreateClient();

        var body = JsonNode.Parse(await client.GetStringAsync(Discover($"category=food.cafe&{Coordinates}")))!;

        Assert.True(body.AsObject().ContainsKey("interpretation"));
        Assert.Null(body["interpretation"]);
    }

    private static string Discover(string queryString) => $"/api/v1/stores/discover?{queryString}";

    private static string Encode(string value) => Uri.EscapeDataString(value);

    private static void AssertJson(string expected, JsonNode? actual) =>
        Assert.True(
            JsonNode.DeepEquals(JsonNode.Parse(expected), actual),
            $"Expected {expected} but got {actual?.ToJsonString()}");

    private sealed class CountingStoreProvider : IStoreProvider
    {
        private readonly SampleStoreProvider _inner = new();

        public List<DiscoveryQuery> Queries { get; } = [];

        public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(
            DiscoveryQuery query,
            CancellationToken cancellationToken)
        {
            Queries.Add(query);
            return _inner.DiscoverAsync(query, cancellationToken);
        }

        public Task<StoreDetail?> GetDetailAsync(string storeId, CancellationToken cancellationToken) =>
            _inner.GetDetailAsync(storeId, cancellationToken);
    }
}
