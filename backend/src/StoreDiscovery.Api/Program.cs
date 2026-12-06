using System.Diagnostics.Metrics;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.Extensions.Options;

// `dotnet StoreDiscovery.Api.dll migrate` applies the account schema and exits.
// It reads configuration through the same builder as the API, ASPNETCORE_
// variables included, but never builds or runs the web app.
if (args is ["migrate", .. var migrateArgs])
{
    return AccountsSchema.Migrate(WebApplication.CreateBuilder(migrateArgs).Configuration);
}

var builder = WebApplication.CreateBuilder(args);

builder.Logging.ClearProviders();
builder.Logging.AddJsonConsole();
// "Request starting" logs carry the query string, which holds the user's lat/lng.
builder.Logging.AddFilter("Microsoft.AspNetCore.Hosting.Diagnostics", LogLevel.Warning);
builder.Services
    .AddOptions<StoreDiscoveryOptions>()
    .Bind(builder.Configuration.GetSection("StoreDiscovery"))
    .ValidateDataAnnotations()
    .ValidateOnStart();
var selectedProvider = builder.Configuration["StoreDiscovery:Provider"] ?? "sample";
var googlePlacesOptions = builder.Services
    .AddOptions<GooglePlacesOptions>()
    .Bind(builder.Configuration.GetSection("GooglePlaces"));
if (string.Equals(selectedProvider, "google", StringComparison.OrdinalIgnoreCase))
{
    googlePlacesOptions.ValidateDataAnnotations().ValidateOnStart();
}
builder.Services.AddHealthChecks();
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.OnRejected = (context, _) =>
    {
        context.HttpContext.Response.Headers.RetryAfter = "60";
        return ValueTask.CompletedTask;
    };
    options.AddPolicy("public-api", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions
            {
                PermitLimit = context.RequestServices
                    .GetRequiredService<IOptions<StoreDiscoveryOptions>>()
                    .Value.PublicApiPermitLimit,
                Window = TimeSpan.FromMinutes(1),
                QueueLimit = 0,
            }));
});
builder.Services.AddHttpClient<GooglePlacesProvider>();
builder.Services.AddSingleton<SampleStoreProvider>();
builder.Services.AddSingleton<IDiscoveryIntentParser, RuleDiscoveryIntentParser>();
builder.Services.AddSingleton<IPreferenceRanker, NoPreferenceRanker>();
builder.Services.AddSingleton<IStoreProvider>(serviceProvider =>
{
    var options = serviceProvider
        .GetRequiredService<IOptions<StoreDiscoveryOptions>>()
        .Value;
    return string.Equals(options.Provider, "google", StringComparison.OrdinalIgnoreCase)
        ? serviceProvider.GetRequiredService<GooglePlacesProvider>()
        : serviceProvider.GetRequiredService<SampleStoreProvider>();
});

var app = builder.Build();
var discoveryRequests = app.Services
    .GetRequiredService<IMeterFactory>()
    .Create("StoreDiscovery.Api")
    .CreateCounter<long>("storediscovery.discovery.requests", "{request}");
void CountDiscovery(string outcome) =>
    discoveryRequests.Add(1, new KeyValuePair<string, object?>("outcome", outcome));

app.Use(async (context, next) =>
{
    var correlationId = context.Request.Headers["X-Correlation-ID"].FirstOrDefault();
    if (string.IsNullOrWhiteSpace(correlationId))
    {
        correlationId = context.TraceIdentifier;
    }

    context.Response.Headers["X-Correlation-ID"] = correlationId;
    using (app.Logger.BeginScope(new Dictionary<string, object> { ["correlationId"] = correlationId }))
    {
        await next();
    }
});
app.Use(async (context, next) =>
{
    // Before the rate limiter so 429s and routing 405s on store paths are covered too.
    if (context.Request.Path.StartsWithSegments("/api/v1/stores"))
    {
        context.Response.Headers.CacheControl = "no-store";
    }

    await next();
});
app.UseRateLimiter();

app.MapHealthChecks("/health/live", new HealthCheckOptions
{
    Predicate = check => check.Tags.Contains("live"),
});
app.MapHealthChecks("/health/ready");
app.MapGet("/api/v1/health", () => Results.Ok(new { status = "ok" }));
var stores = app.MapGroup("/api/v1/stores")
    .RequireRateLimiting("public-api");
stores.MapGet(
    "/discover",
    async (
        [AsParameters] DiscoveryQuery query,
        IStoreProvider provider,
        IDiscoveryIntentParser intentParser,
        IPreferenceRanker preferenceRanker,
        HttpContext context,
        ILogger<Program> logger,
        CancellationToken cancellationToken) =>
    {
        var validationError = query.ValidationError();
        if (validationError is not null)
        {
            CountDiscovery("invalid");
            return Results.BadRequest(new ApiErrorResponse(new ApiError(
                "INVALID_DISCOVERY_QUERY",
                validationError,
                CorrelationId(context))));
        }

        // Only the parsed IDs travel on; the values are never logged.
        var preferredCategories = PreferredCategories.Parse(query.PreferredCategories);
        if (preferredCategories is null)
        {
            CountDiscovery("invalid");
            return Results.BadRequest(new ApiErrorResponse(new ApiError(
                "INVALID_PREFERRED_CATEGORIES",
                $"preferredCategories must hold at most {PreferredCategories.MaxCount} v1 category IDs.",
                CorrelationId(context))));
        }

        query.PreferredCategories = preferredCategories;

        IntentInterpretation? interpretation = null;
        if (!string.IsNullOrWhiteSpace(query.Intent))
        {
            var parsed = await intentParser.ParseAsync(query.Intent.Trim(), cancellationToken);
            (query, interpretation) = DiscoveryIntent.Apply(query, parsed);
            if (!interpretation.Applied.HasSubject)
            {
                CountDiscovery("invalid");
                return Results.BadRequest(new ApiErrorResponse(new ApiError(
                    "UNSUPPORTED_DISCOVERY_INTENT",
                    "Add a store type or keyword.",
                    CorrelationId(context))));
            }
        }

        try
        {
            var items = await provider.DiscoverAsync(query, cancellationToken);
            CountDiscovery(items.Count == 0 ? "empty" : "results");
            var ranked = DiscoveryRanking.Rank(items, query);
            if (query.PreferredCategories is { Length: > 0 } preferred)
            {
                ranked = preferenceRanker.Rank(ranked, preferred);
            }

            return Results.Ok(new DiscoveryResponse(
                ranked,
                null,
                interpretation,
                DiscoveryRanking.Current));
        }
        catch (StoreProviderException exception)
        {
            CountDiscovery("unavailable");
            return ProviderUnavailable(context, logger, exception);
        }
    });
stores.MapGet(
    "/{storeId}",
    async (
        string storeId,
        IStoreProvider provider,
        HttpContext context,
        ILogger<Program> logger,
        CancellationToken cancellationToken) =>
    {
        try
        {
            var detail = await provider.GetDetailAsync(storeId, cancellationToken);
            return detail is null
                ? Results.NotFound(new ApiErrorResponse(new ApiError(
                    "STORE_NOT_FOUND",
                    "The requested store was not found.",
                    CorrelationId(context))))
                : Results.Ok(detail);
        }
        catch (StoreProviderException exception)
        {
            return ProviderUnavailable(context, logger, exception);
        }
    });

app.Run();
return 0;

static string CorrelationId(HttpContext context) =>
    context.Response.Headers["X-Correlation-ID"].FirstOrDefault() ?? context.TraceIdentifier;

static IResult ProviderUnavailable(
    HttpContext context,
    ILogger<Program> logger,
    StoreProviderException exception)
{
    logger.LogWarning(
        exception,
        "Store provider request failed for operation {Operation}",
        exception.Operation);

    return Results.Json(
        new ApiErrorResponse(new ApiError(
            "DISCOVERY_PROVIDER_UNAVAILABLE",
            "The store discovery provider is temporarily unavailable.",
            CorrelationId(context))),
        statusCode: StatusCodes.Status503ServiceUnavailable);
}

public partial class Program;
