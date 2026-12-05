using System.Diagnostics.Metrics;
using System.Net;
using System.Text.Json;
using Microsoft.Extensions.Options;
using Xunit;

namespace StoreDiscovery.Api.Tests;

// Provider_requests_are_counted_with_bounded_tags counts every Google provider request in the process.
[Collection("GooglePlacesProvider metrics")]
public sealed class GooglePlacesProviderTests
{
    [Fact]
    public async Task Text_search_normalizes_google_place_fields()
    {
        var handler = new StubHandler((request, _) =>
        {
            Assert.Equal("https://places.googleapis.com/v1/places:searchText", request.RequestUri!.ToString());
            Assert.Equal("test-key", request.Headers.GetValues("X-Goog-Api-Key").Single());
            Assert.Contains("places.displayName", request.Headers.GetValues("X-Goog-FieldMask").Single());
            return JsonResponse("""
                {
                  "places": [
                    {
                      "id": "places/cafe-1",
                      "displayName": { "text": "Coffee Lab" },
                      "formattedAddress": "1 Taipei Road",
                      "location": { "latitude": 25.04, "longitude": 121.51 },
                      "types": ["cafe", "establishment"],
                      "currentOpeningHours": { "openNow": true },
                      "googleMapsUri": "https://maps.google.com/?cid=1"
                    }
                  ]
                }
                """);
        });
        var provider = CreateProvider(handler);

        var stores = await provider.DiscoverAsync(
            new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
            CancellationToken.None);

        var store = Assert.Single(stores);
        Assert.Equal("places/cafe-1", store.StoreId);
        Assert.Equal("Coffee Lab", store.Name);
        Assert.Contains("food.cafe", store.Categories);
        Assert.Equal("open", store.OpenState);
        Assert.Equal("google", store.Source);
    }

    [Fact]
    public async Task Place_without_display_name_gets_no_keyword_reason()
    {
        var handler = new StubHandler((_, _) => JsonResponse("""
            {
              "places": [
                {
                  "id": "places/nameless-1",
                  "location": { "latitude": 25.04, "longitude": 121.51 },
                  "types": ["cafe"]
                }
              ]
            }
            """));
        var query = new DiscoveryQuery { Q = "place", Area = "Taipei" };

        var stores = DiscoveryRanking.Rank(
            await CreateProvider(handler).DiscoverAsync(query, CancellationToken.None),
            query);

        var store = Assert.Single(stores);
        Assert.Equal(GooglePlacesProvider.UnnamedPlace, store.Name);
        Assert.Empty(store.Reasons!);
    }

    [Fact]
    public async Task Supported_category_with_coordinates_uses_nearby_search()
    {
        var handler = new StubHandler((request, _) =>
        {
            Assert.Equal("https://places.googleapis.com/v1/places:searchNearby", request.RequestUri!.ToString());
            using var document = JsonDocument.Parse(
                request.Content!.ReadAsStringAsync().GetAwaiter().GetResult());
            Assert.Equal(
                "cafe",
                document.RootElement.GetProperty("includedTypes")[0].GetString());
            Assert.Equal(
                800,
                document.RootElement
                    .GetProperty("locationRestriction")
                    .GetProperty("circle")
                    .GetProperty("radius")
                    .GetInt32());
            return JsonResponse("{ \"places\": [] }");
        });
        var provider = CreateProvider(handler);

        var stores = await provider.DiscoverAsync(
            new DiscoveryQuery
            {
                Category = "food.cafe",
                Lat = 25.04,
                Lng = 121.51,
                RadiusMeters = 800,
            },
            CancellationToken.None);

        Assert.Empty(stores);
    }

    public static TheoryData<string> IntentParserCategories => new(RuleDiscoveryIntentParser.Categories);

    [Theory]
    [MemberData(nameof(IntentParserCategories))]
    public async Task Every_intent_parser_category_uses_nearby_search(string category)
    {
        var paths = new List<string>();
        var provider = CreateProvider(new StubHandler((request, _) =>
        {
            paths.Add(request.RequestUri!.AbsolutePath);
            return JsonResponse("{ \"places\": [] }");
        }));

        await provider.DiscoverAsync(
            new DiscoveryQuery { Category = category, Lat = 25.04, Lng = 121.51 },
            CancellationToken.None);

        Assert.Equal(["/v1/places:searchNearby"], paths);
    }

    [Theory]
    [InlineData("food.cafe", "台北", false, "cafe in 台北")]
    [InlineData("FOOD.CAFE", "台北", false, "cafe in 台北")]
    [InlineData("cafe", "台北", false, "cafe in 台北")]
    [InlineData("retail.convenience", "台北", false, "convenience store in 台北")]
    [InlineData("retail.convenience", null, true, "convenience store")]
    [InlineData("x.custom", "台北", false, "x.custom in 台北")]
    public async Task Category_only_text_search_sends_a_place_word(
        string category,
        string? area,
        bool withCoordinates,
        string expectedText)
    {
        var request = await CaptureDiscoveryRequest(new DiscoveryQuery
        {
            Category = category,
            Area = area,
            Lat = withCoordinates ? 25.04 : null,
            Lng = withCoordinates ? 121.51 : null,
        });

        Assert.Equal("/v1/places:searchText", request.Path);
        Assert.Equal(expectedText, request.Body.GetProperty("textQuery").GetString());
    }

    public static TheoryData<string> DocumentedCategories => new(
        "food.cafe", "food.restaurant", "food.bar", "food.bakery", "health.pharmacy",
        "retail.supermarket", "retail.convenience", "retail.shopping", "health.clinic",
        "service.beauty", "service.laundry", "service.automotive", "leisure.entertainment",
        "leisure.fitness", "lodging.hotel");

    [Theory]
    [MemberData(nameof(DocumentedCategories))]
    public async Task Documented_category_text_search_sends_no_taxonomy_token(string category)
    {
        var request = await CaptureDiscoveryRequest(
            new DiscoveryQuery { Category = category, Area = "台北" });

        Assert.DoesNotContain(".", request.Body.GetProperty("textQuery").GetString());
    }

    [Fact]
    public async Task Detail_lookup_maps_hours_contact_and_navigation()
    {
        var handler = new StubHandler((request, _) =>
        {
            Assert.Equal(
                "https://places.googleapis.com/v1/places/ChIJcafe1",
                request.RequestUri!.ToString());
            Assert.Contains(
                "id,displayName,formattedAddress,location",
                request.Headers.GetValues("X-Goog-FieldMask").Single());
            Assert.DoesNotContain(
                "places.id",
                request.Headers.GetValues("X-Goog-FieldMask").Single());
            return JsonResponse("""
                {
                      "id": "ChIJcafe1",
                  "displayName": { "text": "Coffee Lab" },
                  "formattedAddress": "1 Taipei Road",
                  "location": { "latitude": 25.04, "longitude": 121.51 },
                  "types": ["cafe"],
                  "regularOpeningHours": {
                    "weekdayDescriptions": ["Monday: 8:00 AM – 6:00 PM"]
                  },
                  "nationalPhoneNumber": "+886 2 1234 5678",
                  "websiteUri": "https://example.test/coffee",
                  "googleMapsUri": "https://maps.google.com/?cid=1"
                }
                """);
        });
        var provider = CreateProvider(handler);

        var detail = await provider.GetDetailAsync("ChIJcafe1", CancellationToken.None);

        Assert.NotNull(detail);
        Assert.Equal("+886 2 1234 5678", detail.Phone);
        Assert.Equal("Monday: 8:00 AM – 6:00 PM", Assert.Single(detail.BusinessHours));
        Assert.Equal("https://maps.google.com/?cid=1", detail.NavigationTarget);
        Assert.Equal("Google Maps", detail.Attribution);
    }

    [Fact]
    public async Task Provider_http_failure_is_wrapped_for_safe_api_mapping()
    {
        var provider = CreateProvider(new StubHandler((_, _) =>
            new HttpResponseMessage(HttpStatusCode.TooManyRequests)));

        var exception = await Assert.ThrowsAsync<StoreProviderException>(() =>
            provider.DiscoverAsync(
                new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
                CancellationToken.None));

        Assert.Equal("google-discover", exception.Operation);
    }

    [Fact]
    public async Task Repeated_discovery_calls_reach_google_each_time()
    {
        var calls = 0;
        var provider = CreateProvider(new StubHandler((_, _) => JsonResponse($$"""
            {
              "places": [
                {
                  "id": "places/cafe-1",
                  "displayName": { "text": "Coffee Lab {{++calls}}" },
                  "location": { "latitude": 25.04, "longitude": 121.51 }
                }
              ]
            }
            """)));
        var query = new DiscoveryQuery { Q = "coffee", Area = "Taipei" };

        await provider.DiscoverAsync(query, CancellationToken.None);
        var second = await provider.DiscoverAsync(query, CancellationToken.None);

        Assert.Equal(2, calls);
        Assert.Equal("Coffee Lab 2", Assert.Single(second).Name);
    }

    [Fact]
    public async Task Provider_requests_are_counted_with_bounded_tags()
    {
        var measurements = new List<(long Value, Dictionary<string, object?> Tags)>();
        var durations = new List<(double Seconds, Dictionary<string, object?> Tags)>();
        using var listener = new MeterListener
        {
            InstrumentPublished = (instrument, listener) =>
            {
                if (instrument.Meter.Name == "StoreDiscovery.Api" &&
                    instrument.Name is "storediscovery.provider.requests"
                        or "storediscovery.provider.duration")
                {
                    listener.EnableMeasurementEvents(instrument);
                }
            },
        };
        listener.SetMeasurementEventCallback<long>((_, value, tags, _) =>
            measurements.Add((value, tags.ToArray().ToDictionary(tag => tag.Key, tag => tag.Value))));
        listener.SetMeasurementEventCallback<double>((_, value, tags, _) =>
            durations.Add((value, tags.ToArray().ToDictionary(tag => tag.Key, tag => tag.Value))));
        listener.Start();
        var provider = CreateProvider(new StubHandler((_, _) => JsonResponse("""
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
            new StubHandler((_, _) => new HttpResponseMessage(HttpStatusCode.NotFound)));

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
        Assert.Equal(
            measurements.Select(measurement => measurement.Tags),
            durations.Select(duration => duration.Tags));
        Assert.All(durations, duration => Assert.True(duration.Seconds >= 0));
    }

    [Fact]
    public async Task Slow_upstream_fails_within_the_configured_timeout()
    {
        var outcomes = new List<string?>();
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
        listener.SetMeasurementEventCallback<long>((_, _, tags, _) =>
        {
            var tagMap = tags.ToArray().ToDictionary(tag => tag.Key, tag => tag.Value);
            if (Equals(tagMap["operation"], "google-discover"))
            {
                lock (outcomes)
                {
                    outcomes.Add(tagMap["outcome"] as string);
                }
            }
        });
        listener.Start();
        var provider = CreateProvider(new HangingHandler(), timeoutSeconds: 1);
        var stopwatch = System.Diagnostics.Stopwatch.StartNew();

        var exception = await Assert.ThrowsAsync<StoreProviderException>(() =>
            provider.DiscoverAsync(
                new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
                CancellationToken.None));

        Assert.True(stopwatch.Elapsed < TimeSpan.FromSeconds(3), $"took {stopwatch.Elapsed}");
        Assert.Equal("google-discover", exception.Operation);
        lock (outcomes)
        {
            Assert.Contains("error", outcomes);
        }
    }

    [Fact]
    public async Task Slow_response_body_fails_within_the_configured_timeout()
    {
        var provider = CreateProvider(
            new StubHandler((_, _) => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StreamContent(new HangingStream()),
            }),
            timeoutSeconds: 1);
        var stopwatch = System.Diagnostics.Stopwatch.StartNew();

        var exception = await Assert.ThrowsAsync<StoreProviderException>(() =>
            provider.DiscoverAsync(
                new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
                CancellationToken.None));

        Assert.True(stopwatch.Elapsed < TimeSpan.FromSeconds(3), $"took {stopwatch.Elapsed}");
        Assert.Equal("google-discover", exception.Operation);
    }

    [Fact]
    public async Task Caller_cancellation_is_not_reported_as_provider_failure()
    {
        var provider = CreateProvider(new HangingHandler());
        using var caller = new CancellationTokenSource(TimeSpan.FromMilliseconds(100));

        var exception = await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            provider.DiscoverAsync(
                new DiscoveryQuery { Q = "coffee", Area = "Taipei" },
                caller.Token));

        Assert.IsNotType<StoreProviderException>(exception);
    }

    private static GooglePlacesProvider CreateProvider(
        HttpMessageHandler handler,
        int timeoutSeconds = 5) =>
        new(
            new HttpClient(handler),
            Options.Create(new GooglePlacesOptions
            {
                ApiKey = "test-key",
                BaseUrl = "https://places.googleapis.com/",
                TimeoutSeconds = timeoutSeconds,
            }));

    private static async Task<(string Path, JsonElement Body)> CaptureDiscoveryRequest(DiscoveryQuery query)
    {
        (string Path, JsonElement Body)? captured = null;
        var provider = CreateProvider(new StubHandler((request, _) =>
        {
            using var document = JsonDocument.Parse(
                request.Content!.ReadAsStringAsync().GetAwaiter().GetResult());
            captured = (request.RequestUri!.AbsolutePath, document.RootElement.Clone());
            return JsonResponse("{ \"places\": [] }");
        }));

        await provider.DiscoverAsync(query, CancellationToken.None);

        return captured!.Value;
    }

    private static HttpResponseMessage JsonResponse(string json) =>
        new(HttpStatusCode.OK)
        {
            Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json"),
        };

    private sealed class StubHandler(
        Func<HttpRequestMessage, CancellationToken, HttpResponseMessage> responder)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken) =>
            Task.FromResult(responder(request, cancellationToken));
    }

    private sealed class HangingHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            await Task.Delay(Timeout.Infinite, cancellationToken);
            throw new InvalidOperationException("unreachable");
        }
    }

    private sealed class HangingStream : Stream
    {
        public override bool CanRead => true;

        public override bool CanSeek => false;

        public override bool CanWrite => false;

        public override long Length => throw new NotSupportedException();

        public override long Position
        {
            get => throw new NotSupportedException();
            set => throw new NotSupportedException();
        }

        public override async ValueTask<int> ReadAsync(
            Memory<byte> buffer,
            CancellationToken cancellationToken = default)
        {
            await Task.Delay(Timeout.Infinite, cancellationToken);
            return 0;
        }

        public override Task<int> ReadAsync(
            byte[] buffer,
            int offset,
            int count,
            CancellationToken cancellationToken) =>
            ReadAsync(buffer.AsMemory(offset, count), cancellationToken).AsTask();

        public override int Read(byte[] buffer, int offset, int count) =>
            throw new NotSupportedException();

        public override void Flush()
        {
        }

        public override long Seek(long offset, SeekOrigin origin) =>
            throw new NotSupportedException();

        public override void SetLength(long value) => throw new NotSupportedException();

        public override void Write(byte[] buffer, int offset, int count) =>
            throw new NotSupportedException();
    }
}
