using System.Diagnostics.Metrics;
using System.Net;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Options;
using Xunit;

namespace StoreDiscovery.Api.Tests;

[Collection("GooglePlacesProvider")]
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
    [InlineData("/api/v1/stores/sample-cafe-1", HttpStatusCode.OK)]
    [InlineData("/api/v1/stores/missing-store", HttpStatusCode.NotFound)]
    public async Task Store_responses_are_not_cacheable(string path, HttpStatusCode expectedStatus)
    {
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(path);

        Assert.Equal(expectedStatus, response.StatusCode);
        Assert.True(response.Headers.CacheControl!.NoStore);
    }

    [Theory]
    [InlineData("/api/v1/stores/discover?q=cafe&area=Taipei")]
    [InlineData("/api/v1/stores/store-1")]
    public async Task Provider_failures_are_not_cacheable(string path)
    {
        using var failingFactory = new ThrowingProviderFactory();
        using var client = failingFactory.CreateClient();

        using var response = await client.GetAsync(path);

        Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
        Assert.True(response.Headers.CacheControl!.NoStore);
    }

    [Fact]
    public async Task Repeated_discovery_calls_reach_google_each_time()
    {
        var handler = new CountingHandler(count => JsonResponse($$"""
            {
              "places": [
                {
                  "id": "places/cafe-1",
                  "displayName": { "text": "Coffee Lab {{count}}" },
                  "location": { "latitude": 25.04, "longitude": 121.51 }
                }
              ]
            }
            """));
        var provider = CreateProvider(handler);
        var query = new DiscoveryQuery { Q = "coffee", Area = "Taipei" };

        await provider.DiscoverAsync(query, CancellationToken.None);
        var second = await provider.DiscoverAsync(query, CancellationToken.None);

        Assert.Equal(2, handler.Calls);
        Assert.Equal("Coffee Lab 2", Assert.Single(second).Name);
    }

    [Fact]
    public async Task Provider_requests_are_counted_with_bounded_tags()
    {
        var measurements = new List<(long Value, Dictionary<string, object?> Tags)>();
        using var listener = new MeterListener
        {
            InstrumentPublished = (instrument, listener) =>
            {
                if (instrument.Meter.Name == "StoreDiscovery.Api" &&
                    instrument.Name == "storediscovery.provider.requests")
                {
                    listener.EnableMeasurementEvents(instrument);
                }
            },
        };
        listener.SetMeasurementEventCallback<long>((_, value, tags, _) =>
            measurements.Add((value, tags.ToArray().ToDictionary(tag => tag.Key, tag => tag.Value))));
        listener.Start();
        var provider = CreateProvider(new CountingHandler(_ => JsonResponse("""
            {
              "places": [
                {
                  "id": "places/cafe-1",
                  "displayName": { "text": "Coffee Lab" },
                  "location": { "latitude": 25.04, "longitude": 121.51 }
                }
              ]
            }
            """)));
        var notFoundProvider = CreateProvider(
            new CountingHandler(_ => new HttpResponseMessage(HttpStatusCode.NotFound)));

        await provider.DiscoverAsync(
            new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
            CancellationToken.None);
        Assert.Null(await notFoundProvider.GetDetailAsync("ChIJmissing", CancellationToken.None));

        Assert.Collection(
            measurements,
            measurement =>
            {
                Assert.Equal(1, measurement.Value);
                Assert.Equal("google-discover", measurement.Tags["operation"]);
                Assert.Equal("success", measurement.Tags["outcome"]);
            },
            measurement =>
            {
                Assert.Equal(1, measurement.Value);
                Assert.Equal("google-detail", measurement.Tags["operation"]);
                Assert.Equal("not_found", measurement.Tags["outcome"]);
            });
        Assert.All(
            measurements,
            measurement => Assert.Equal(
                ["operation", "outcome"],
                measurement.Tags.Keys.Order()));
    }

    private static GooglePlacesProvider CreateProvider(HttpMessageHandler handler) =>
        new(
            new HttpClient(handler),
            Options.Create(new GooglePlacesOptions
            {
                ApiKey = "test-key",
                BaseUrl = "https://places.googleapis.com/",
            }));

    private static HttpResponseMessage JsonResponse(string json) =>
        new(HttpStatusCode.OK)
        {
            Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json"),
        };

    private sealed class CountingHandler(Func<int, HttpResponseMessage> responder)
        : HttpMessageHandler
    {
        public int Calls { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken) =>
            Task.FromResult(responder(++Calls));
    }

    private sealed class ThrowingProviderFactory : WebApplicationFactory<Program>
    {
        protected override void ConfigureWebHost(IWebHostBuilder builder)
        {
            builder.ConfigureServices(services =>
            {
                services.RemoveAll<IStoreProvider>();
                services.AddSingleton<IStoreProvider, ThrowingStoreProvider>();
            });
        }
    }

    private sealed class ThrowingStoreProvider : IStoreProvider
    {
        public Task<IReadOnlyList<StoreSummary>> DiscoverAsync(
            DiscoveryQuery query,
            CancellationToken cancellationToken) =>
            Task.FromException<IReadOnlyList<StoreSummary>>(
                new StoreProviderException("discover", new InvalidOperationException()));

        public Task<StoreDetail?> GetDetailAsync(
            string storeId,
            CancellationToken cancellationToken) =>
            Task.FromException<StoreDetail?>(
                new StoreProviderException("detail", new InvalidOperationException()));
    }
}
