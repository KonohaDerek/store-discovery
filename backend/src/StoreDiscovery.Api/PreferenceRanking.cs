public static class PreferredCategories
{
    public const int MaxCount = 5;

    private static readonly Dictionary<string, string> Accepted = NormalizedCategories.V1
        .Where(category => category != NormalizedCategories.Other)
        .ToDictionary(category => category, StringComparer.OrdinalIgnoreCase);

    // The parse rules in docs/api-spec.md#preferred-categories. Null means invalid; empty means absent.
    public static string[]? Parse(string[]? values)
    {
        var categories = new List<string>();
        foreach (var token in (values ?? []).SelectMany(value => value.Split(',')).Select(token => token.Trim()))
        {
            if (token.Length == 0)
            {
                continue;
            }

            if (!Accepted.TryGetValue(token, out var category))
            {
                return null;
            }

            if (categories.Contains(category))
            {
                continue;
            }

            if (categories.Count == MaxCount)
            {
                return null;
            }

            categories.Add(category);
        }

        return [.. categories];
    }
}

// Reorders the already ranked results by the session's preferred categories (docs/personalization.md).
// Only called when the request carried at least one preferred category.
public interface IPreferenceRanker
{
    IReadOnlyList<StoreSummary> Rank(IReadOnlyList<StoreSummary> ranked, IReadOnlyList<string> preferredCategories);
}

// Keeps today's ordering until #47 adds the boost.
public sealed class NoPreferenceRanker : IPreferenceRanker
{
    public IReadOnlyList<StoreSummary> Rank(IReadOnlyList<StoreSummary> ranked, IReadOnlyList<string> preferredCategories) =>
        ranked;
}
