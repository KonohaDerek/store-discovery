// The v1 list in docs/domain.md; a test keeps the two in step.
public static class NormalizedCategories
{
    public const string Other = "other";

    public static IReadOnlyList<string> V1 { get; } =
    [
        "food.restaurant",
        "food.cafe",
        "food.bar",
        "food.bakery",
        "retail.convenience",
        "retail.supermarket",
        "retail.shopping",
        "health.pharmacy",
        "health.clinic",
        "service.beauty",
        "service.laundry",
        "service.automotive",
        "leisure.entertainment",
        "leisure.fitness",
        "lodging.hotel",
        Other,
    ];
}
