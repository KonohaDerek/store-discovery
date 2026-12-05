using System.Net;
using Microsoft.AspNetCore.Mvc.Testing;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class RateLimitTests : IClassFixture<WebApplicationFactory<Program>>
{
    private readonly WebApplicationFactory<Program> factory;
    private readonly HttpClient client;

    public RateLimitTests(WebApplicationFactory<Program> factory)
    {
        this.factory = factory;
        client = factory.CreateClient();
    }

    [Fact]
    public async Task Public_store_endpoints_reject_requests_after_the_limit()
    {
        HttpResponseMessage? lastResponse = null;
        for (var attempt = 0; attempt < 61; attempt++)
        {
            lastResponse = await client.GetAsync(
                "/api/v1/stores/discover?q=cafe&area=Taipei");
        }

        Assert.NotNull(lastResponse);
        Assert.Equal(HttpStatusCode.TooManyRequests, lastResponse.StatusCode);
        Assert.True(lastResponse.Headers.CacheControl!.NoStore);
        Assert.Equal(
            "60",
            lastResponse.Headers.RetryAfter?.Delta?.TotalSeconds.ToString("0"));
    }

    [Fact]
    public async Task Permit_limit_comes_from_configuration()
    {
        using var configured = factory.WithWebHostBuilder(builder =>
            builder.UseSetting("StoreDiscovery:PublicApiPermitLimit", "2"));
        var configuredClient = configured.CreateClient();
        var statuses = new List<HttpStatusCode>();
        for (var attempt = 0; attempt < 3; attempt++)
        {
            var response = await configuredClient.GetAsync(
                "/api/v1/stores/discover?q=cafe&area=Taipei");
            statuses.Add(response.StatusCode);
        }

        Assert.Equal(
            [HttpStatusCode.OK, HttpStatusCode.OK, HttpStatusCode.TooManyRequests],
            statuses);
    }
}
