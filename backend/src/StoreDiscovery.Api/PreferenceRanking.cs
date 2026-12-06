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
