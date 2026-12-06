using DbUp;
using DbUp.Engine;
using Npgsql;

// Applies Migrations/*.sql in name order. Runs only from the `migrate` verb and
// from tests, never on API startup: the anonymous API must start with no
// database, and several instances starting at once would race.
public static class AccountsSchema
{
    // Any constant works as long as nothing else in the database takes it.
    private const long MigrationLockKey = 0x5344_4d49_4752_0001;

    // The `migrate` verb. Returns the process exit code.
    public static int Migrate(IConfiguration configuration)
    {
        var connectionString = configuration.GetConnectionString("StoreDiscovery");
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            Console.Error.WriteLine("migrate: ConnectionStrings:StoreDiscovery is not set.");
            return 1;
        }

        try
        {
            var result = Upgrade(connectionString);
            if (!result.Successful)
            {
                Console.Error.WriteLine($"migrate: {result.ErrorScript?.Name ?? "upgrade"} failed: {result.Error.Message}");
                return 1;
            }

            Console.WriteLine($"migrate: applied {result.Scripts.Count()} script(s).");
            return 0;
        }
        catch (Exception exception)
        {
            Console.Error.WriteLine($"migrate: {exception.Message}");
            return 1;
        }
    }

    // Holds a session-level advisory lock on its own connection for the whole
    // upgrade, so concurrent runs apply each script once.
    public static DatabaseUpgradeResult Upgrade(string connectionString)
    {
        using var lockConnection = new NpgsqlConnection(connectionString);
        lockConnection.Open();
        using (var acquire = new NpgsqlCommand("SELECT pg_advisory_lock(@key)", lockConnection))
        {
            acquire.Parameters.AddWithValue("key", MigrationLockKey);
            acquire.ExecuteNonQuery();
        }

        try
        {
            return DeployChanges.To
                .PostgresqlDatabase(connectionString)
                .WithScriptsEmbeddedInAssembly(
                    typeof(AccountsSchema).Assembly,
                    name => name.Contains(".Migrations.", StringComparison.Ordinal)
                        && name.EndsWith(".sql", StringComparison.Ordinal))
                .WithTransactionPerScript()
                .LogToConsole()
                .Build()
                .PerformUpgrade();
        }
        finally
        {
            // The pool resets a returned connection only on its next use, so release the lock now.
            using var release = new NpgsqlCommand("SELECT pg_advisory_unlock(@key)", lockConnection);
            release.Parameters.AddWithValue("key", MigrationLockKey);
            release.ExecuteNonQuery();
        }
    }
}
