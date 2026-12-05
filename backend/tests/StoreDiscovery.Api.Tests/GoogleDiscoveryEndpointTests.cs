using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace StoreDiscovery.Api.Tests;

[Collection("GooglePlacesProvider metrics")]
public sealed class GoogleDiscoveryEndpointTests
{
    [Theory]
    [InlineData("category", "food.cafe")]
    [InlineData("intent", "咖啡")]
    public async Task Area_only_category_search_sends_google_a_place_word(string parameter, string value)
    {
        var textQueries = new List<string?>();
        using var factory = new WebApplicationFactory<Program>().WithWebHostBuilder(builder =>
        {
            builder.UseSetting("StoreDiscovery:Provider", "google");
            builder.UseSetting("GooglePlaces:ApiKey", "test-key");
            builder.ConfigureServices(services =>
                services.AddHttpClient<GooglePlacesProvider>()
                    .ConfigurePrimaryHttpMessageHandler(() => new CapturingHandler(textQueries)));
        });
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(
            $"/api/v1/stores/discover?{parameter}={Uri.EscapeDataString(value)}&area={Uri.EscapeDataString("台北")}");
        var body = JsonNode.Parse(await response.Content.ReadAsStringAsync())!;

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(["cafe in 台北"], textQueries);
        if (parameter == "intent")
        {
            Assert.Equal(
                "food.cafe",
                body["interpretation"]!["applied"]!["category"]!.GetValue<string>());
        }
    }

    private sealed class CapturingHandler(List<string?> textQueries) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            Assert.Equal("/v1/places:searchText", request.RequestUri!.AbsolutePath);
            using var document = JsonDocument.Parse(
                await request.Content!.ReadAsStringAsync(cancellationToken));
            textQueries.Add(document.RootElement.GetProperty("textQuery").GetString());
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(
                    "{ \"places\": [] }",
                    System.Text.Encoding.UTF8,
                    "application/json"),
            };
        }
    }
}
