using System.Text.Json.Serialization;

[JsonPolymorphic(TypeDiscriminatorPropertyName = "signal")]
[JsonDerivedType(typeof(CategoryMatchReason), "categoryMatch")]
[JsonDerivedType(typeof(KeywordInNameReason), "keywordInName")]
public abstract record RankingReason;

public sealed record CategoryMatchReason(string Category) : RankingReason;

public sealed record KeywordInNameReason(string Keyword) : RankingReason;

[JsonConverter(typeof(JsonStringEnumConverter<RankingStrategy>))]
public enum RankingStrategy
{
    [JsonStringEnumMemberName("openStateThenDistance")] OpenStateThenDistance,
}

public sealed record Ranking(RankingStrategy Strategy);

public static class DiscoveryRanking
{
    public static Ranking Current { get; } = new(RankingStrategy.OpenStateThenDistance);

    // Open, then unknown, then closed; within each, nearest first with an unknown distance last.
    public static IReadOnlyList<StoreSummary> Rank(IReadOnlyList<StoreSummary> items, DiscoveryQuery query)
    {
        var category = query.Category?.Trim();
        var keyword = query.Q?.Trim();
        return items
            .OrderBy(store => OpenStateRank(store.OpenState))
            .ThenBy(store => store.DistanceMeters is null)
            .ThenBy(store => store.DistanceMeters)
            .ThenBy(store => store.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(store => store.StoreId, StringComparer.Ordinal)
            .Select(store => store with { Reasons = Explain(store, category, keyword) })
            .ToArray();
    }

    // Every reason value is copied from the store or the applied query, and only when the store itself shows it.
    private static IReadOnlyList<RankingReason> Explain(StoreSummary store, string? category, string? keyword)
    {
        var reasons = new List<RankingReason>();
        var matchedCategory = string.IsNullOrEmpty(category)
            ? null
            : store.Categories.FirstOrDefault(value => string.Equals(value, category, StringComparison.OrdinalIgnoreCase));
        if (matchedCategory is not null)
        {
            reasons.Add(new CategoryMatchReason(matchedCategory));
        }

        if (!string.IsNullOrEmpty(keyword)
            && store.Name != GooglePlacesProvider.UnnamedPlace
            && store.Name.Contains(keyword, StringComparison.OrdinalIgnoreCase))
        {
            reasons.Add(new KeywordInNameReason(keyword));
        }

        return reasons;
    }

    private static int OpenStateRank(string openState) => openState switch
    {
        "open" => 0,
        "unknown" => 1,
        "closed" => 2,
        _ => 3
    };
}
