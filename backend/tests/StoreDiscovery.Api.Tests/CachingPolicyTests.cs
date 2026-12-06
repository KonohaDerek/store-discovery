using System.Net;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class CachingPolicyTests : IClassFixture<WebApplicationFactory<Program>>
{
    private readonly WebApplicationFactory<Program> factory;

    public CachingPolicyTests(WebApplicationFactory<Program> factory)
    {
        this.factory = factory;
    }

    [Theory]
    [InlineData("/api/v1/stores/discover?q=cafe&area=Taipei", HttpStatusCode.OK)]
    [InlineData("/api/v1/stores/discover?q=cafe", HttpStatusCode.BadRequest)]
    [InlineData("/api/v1/stores/discover?q=cafe&area=Taipei&preferredCategories=food.cafe", HttpStatusCode.OK)]
    [InlineData("/api/v1/stores/discover?q=cafe&area=Taipei&preferredCategories=other", HttpStatusCode.BadRequest)]
    [InlineData("/api/v1/stores/sample-cafe-1", HttpStatusCode.OK)]
    [InlineData("/api/v1/stores/missing-store", HttpStatusCode.NotFound)]
    public async Task Store_responses_are_not_cacheable(string path, HttpStatusCode expectedStatus)
    {
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(path);

        Assert.Equal(expectedStatus, response.StatusCode);
        Assert.True(response.Headers.CacheControl!.NoStore);
    }

    [Fact]
    public async Task Explained_discovery_responses_are_not_cacheable()
    {
        using var client = factory.CreateClient();

        using var response = await client.GetAsync("/api/v1/stores/discover?category=food.cafe&area=Taipei");
        var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.NotNull(body["ranking"]);
        Assert.NotEmpty(body["items"]![0]!["reasons"]!.AsArray());
        Assert.True(response.Headers.CacheControl!.NoStore);
    }
}
