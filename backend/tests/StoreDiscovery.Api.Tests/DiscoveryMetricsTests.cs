using System.Diagnostics.Metrics;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class DiscoveryMetricsTests
{
    [Theory]
    [InlineData("q=coffee&area=Taipei", "results")]
    [InlineData("q=bookstore&area=Taipei", "empty")]
    [InlineData("area=Taipei", "invalid")]
    [InlineData("q=coffee&area=Taipei&preferredCategories=food.cafe,food.bar", "results")]
    [InlineData("q=coffee&area=Taipei&preferredCategories=other", "invalid")]
    [InlineData("intent=%E9%81%A9%E5%90%88%E5%B8%B6%E5%B0%8F%E5%AD%A9&area=Taipei", "invalid")]
    public async Task Each_discover_request_is_counted_once_by_outcome(string query, string outcome)
    {
        using var factory = new WebApplicationFactory<Program>();

        var measurements = await Discover(factory, query);

        AssertSingleOutcome(outcome, measurements);
    }

    [Fact]
    public async Task Provider_failure_is_counted_as_unavailable()
    {
        using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
            builder.ConfigureTestServices(services =>
            {
                services.RemoveAll<IStoreProvider>();
                services.AddSingleton<IStoreProvider, ThrowingStoreProvider>();
            }));

        var measurements = await Discover(factory, "q=coffee&area=Taipei");

        AssertSingleOutcome("unavailable", measurements);
    }

    private static async Task<List<(long Value, Dictionary<string, object?> Tags)>> Discover(
        WebApplicationFactory<Program> factory,
        string query)
    {
        using var client = factory.CreateClient();
        // Each factory's IMeterFactory owns its meter, so parallel test hosts do not cross-talk.
        var meterFactory = factory.Services.GetRequiredService<IMeterFactory>();
        var measurements = new List<(long Value, Dictionary<string, object?> Tags)>();
        using var listener = new MeterListener
        {
            InstrumentPublished = (instrument, listener) =>
            {
                if (instrument.Meter.Scope == meterFactory &&
                    instrument.Name == "storediscovery.discovery.requests")
                {
                    listener.EnableMeasurementEvents(instrument);
                }
            },
        };
        listener.SetMeasurementEventCallback<long>((_, value, tags, _) =>
            measurements.Add((value, tags.ToArray().ToDictionary(tag => tag.Key, tag => tag.Value))));
        listener.Start();

        using var response = await client.GetAsync($"/api/v1/stores/discover?{query}");

        return measurements;
    }

    private static void AssertSingleOutcome(
        string outcome,
        List<(long Value, Dictionary<string, object?> Tags)> measurements)
    {
        var measurement = Assert.Single(measurements);
        Assert.Equal(1, measurement.Value);
        Assert.Equal(["outcome"], measurement.Tags.Keys);
        Assert.Equal(outcome, measurement.Tags["outcome"]);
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
            Task.FromResult<StoreDetail?>(null);
    }
}
