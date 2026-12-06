using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class NormalizedCategoriesTests
{
    [Fact]
    public void Known_categories_match_the_v1_list_in_domain_md()
    {
        var documented = DocumentedV1Categories();

        Assert.NotEmpty(documented);
        Assert.Equal(documented.Order(StringComparer.Ordinal), NormalizedCategories.V1.Order(StringComparer.Ordinal));
    }

    private static string[] DocumentedV1Categories()
    {
        var lines = File.ReadAllLines(DomainDocPath());
        return lines
            .SkipWhile(line => line.Trim() != "## Normalized categories — v1")
            .Skip(1)
            .TakeWhile(line => line.StartsWith("- ", StringComparison.Ordinal))
            .Select(line => line[2..].Trim())
            .ToArray();
    }

    private static string DomainDocPath()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var path = Path.Combine(directory.FullName, "docs", "domain.md");
            if (File.Exists(path))
            {
                return path;
            }
        }

        throw new FileNotFoundException("docs/domain.md was not found above the test output directory.");
    }
}
