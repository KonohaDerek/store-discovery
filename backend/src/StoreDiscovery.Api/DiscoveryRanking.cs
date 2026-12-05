public static class DiscoveryRanking
{
    // Open, then unknown, then closed; within each, nearest first with an unknown distance last.
    public static IReadOnlyList<StoreSummary> Rank(IReadOnlyList<StoreSummary> items) =>
        items
            .OrderBy(store => OpenStateRank(store.OpenState))
            .ThenBy(store => store.DistanceMeters is null)
            .ThenBy(store => store.DistanceMeters)
            .ThenBy(store => store.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(store => store.StoreId, StringComparer.Ordinal)
            .ToArray();

    private static int OpenStateRank(string openState) => openState switch
    {
        "open" => 0,
        "unknown" => 1,
        "closed" => 2,
        _ => 3
    };
}
