using System.Net;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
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
