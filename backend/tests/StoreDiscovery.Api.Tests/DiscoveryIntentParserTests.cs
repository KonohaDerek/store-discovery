using System.Diagnostics;
using System.Text.Json;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class DiscoveryIntentParserTests
{
    private const string UnsupportedIntent = "UNSUPPORTED_DISCOVERY_INTENT";

    private static readonly IReadOnlyDictionary<string, IntentCase> Cases = File
        .ReadLines(Path.Combine(AppContext.BaseDirectory, "IntentEvaluation", "discovery-intents.jsonl"))
        .Where(line => !string.IsNullOrWhiteSpace(line))
        .Select(line => JsonSerializer.Deserialize<IntentCase>(line, new JsonSerializerOptions(JsonSerializerDefaults.Web))!)
        .ToDictionary(testCase => testCase.Id);

    private static readonly RuleDiscoveryIntentParser Parser = new();

    public static TheoryData<string> CaseIds => new(Cases.Keys);

    [Theory]
    [MemberData(nameof(CaseIds))]
    public async Task Eval_case_matches_its_expected_interpretation(string id)
    {
        var testCase = Cases[id];

        var outcome = await Evaluate(testCase);

        Assert.Equal(testCase.Expected, outcome.Applied);
        Assert.Equal(testCase.Unsupported, outcome.Unsupported);
        Assert.Equal(testCase.Fallback, outcome.Fallback);
        Assert.Equal(testCase.Error, outcome.Error);
    }

    [Fact]
    public async Task Eval_set_matches_exactly_and_reports_precision_and_recall_on_failure()
    {
        Assert.True(Cases.Count >= 50, $"The eval set has {Cases.Count} cases; it needs at least 50.");
        var producedConstraints = 0;
        var correctConstraints = 0;
        var expectedPhrases = 0;
        var recalledPhrases = 0;
        var failures = new List<string>();

        foreach (var testCase in Cases.Values)
        {
            var outcome = await Evaluate(testCase);
            var fields = new (object? Actual, object? Expected)[]
            {
                (outcome.Applied.Category, testCase.Expected.Category),
                (outcome.Applied.OpenNow, testCase.Expected.OpenNow),
                (outcome.Applied.RadiusMeters, testCase.Expected.RadiusMeters),
                (outcome.Applied.Q, testCase.Expected.Q),
            };
            producedConstraints += fields.Count(field => field.Actual is not null);
            correctConstraints += fields.Count(field => field.Actual is not null && Equals(field.Actual, field.Expected));
            expectedPhrases += testCase.Unsupported.Count;
            recalledPhrases += testCase.Unsupported.Count(outcome.Unsupported.Contains);

            if (outcome.Applied != testCase.Expected ||
                !outcome.Unsupported.SequenceEqual(testCase.Unsupported) ||
                outcome.Fallback != testCase.Fallback ||
                outcome.Error != testCase.Error)
            {
                failures.Add(testCase.Id);
            }
        }

        Assert.True(
            failures.Count == 0,
            $"{failures.Count}/{Cases.Count} cases differ: {string.Join(", ", failures)}. " +
            $"Constraint precision {Ratio(correctConstraints, producedConstraints)}, " +
            $"unsupported-phrase recall {Ratio(recalledPhrases, expectedPhrases)}.");
    }

    [Fact]
    public async Task Eval_set_parses_within_budget_and_only_applies_provider_categories()
    {
        foreach (var testCase in Cases.Values)
        {
            await Parser.ParseAsync(testCase.Text, CancellationToken.None);
        }

        var stopwatch = Stopwatch.StartNew();
        var outcomes = new List<Outcome>();
        foreach (var testCase in Cases.Values)
        {
            outcomes.Add(await Evaluate(testCase));
        }

        stopwatch.Stop();

        Assert.True(
            stopwatch.ElapsedMilliseconds <= 100,
            $"Parsing {Cases.Count} cases took {stopwatch.ElapsedMilliseconds} ms; the budget is 100 ms.");
        Assert.All(
            outcomes.Where(outcome => outcome.Applied.Category is not null),
            outcome => Assert.Contains(outcome.Applied.Category!, RuleDiscoveryIntentParser.Categories));
        Assert.Equal(
            ["food.bakery", "food.bar", "food.cafe", "food.restaurant", "health.pharmacy", "retail.supermarket"],
            RuleDiscoveryIntentParser.Categories.Order());
    }

    [Fact]
    public async Task Explicit_query_values_override_parsed_ones()
    {
        var parsed = await Parser.ParseAsync("500公尺內還有開的咖啡店", CancellationToken.None);

        var (query, interpretation) = DiscoveryIntent.Apply(
            new DiscoveryQuery
            {
                Category = "health.pharmacy",
                OpenNow = false,
                RadiusMeters = 1200,
                Lat = 25.0478,
                Lng = 121.5170,
            },
            parsed);

        Assert.Equal(new DiscoveryConstraints("health.pharmacy", false, 1200, null), interpretation.Applied);
        Assert.Equal(("health.pharmacy", false, 1200), (query.Category, query.OpenNow, query.RadiusMeters));
        Assert.Empty(interpretation.Unsupported);
    }

    private static async Task<Outcome> Evaluate(IntentCase testCase)
    {
        var query = testCase.HasCoordinates
            ? new DiscoveryQuery { Lat = 25.0478, Lng = 121.5170 }
            : new DiscoveryQuery { Area = "Taipei" };
        var parsed = await Parser.ParseAsync(testCase.Text, CancellationToken.None);
        var (_, interpretation) = DiscoveryIntent.Apply(query, parsed);

        return new(
            interpretation.Applied,
            interpretation.Unsupported,
            interpretation.Fallback,
            interpretation.Applied.HasSubject ? null : UnsupportedIntent);
    }

    private static string Ratio(int numerator, int denominator) =>
        denominator == 0 ? "n/a" : $"{numerator}/{denominator} ({100.0 * numerator / denominator:F1}%)";

    private sealed record Outcome(
        DiscoveryConstraints Applied,
        IReadOnlyList<UnsupportedPhrase> Unsupported,
        IntentFallback Fallback,
        string? Error);

    private sealed record IntentCase(
        string Id,
        string Locale,
        string Text,
        bool HasCoordinates,
        DiscoveryConstraints Expected,
        IReadOnlyList<UnsupportedPhrase> Unsupported,
        IntentFallback Fallback,
        string? Error);
}
