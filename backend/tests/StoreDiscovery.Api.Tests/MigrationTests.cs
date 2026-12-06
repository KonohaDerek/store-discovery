using Microsoft.Extensions.Configuration;
using Npgsql;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class MigrationTests
{
    [Fact]
    public async Task Migrate_creates_the_account_tables_on_an_empty_database()
    {
        await using var database = await PostgresDatabase.CreateEmptyAsync();

        var result = AccountsSchema.Upgrade(database.ConnectionString);

        Assert.True(result.Successful, result.Error?.ToString());
        Assert.Equal(["StoreDiscovery.Api.Migrations.0001_accounts.sql"], result.Scripts.Select(script => script.Name));
        Assert.Equal(["favorite_merges", "favorite_stores", "schemaversions", "users"], await TablesAsync(database));
    }

    [Fact]
    public async Task A_second_migrate_applies_nothing()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();

        var result = AccountsSchema.Upgrade(database.ConnectionString);

        Assert.True(result.Successful, result.Error?.ToString());
        Assert.Empty(result.Scripts);
    }

    [Fact]
    public async Task Concurrent_migrate_runs_apply_each_script_once()
    {
        await using var database = await PostgresDatabase.CreateEmptyAsync();

        var results = await Task.WhenAll(
            Enumerable.Range(0, 4).Select(_ => Task.Run(() => AccountsSchema.Upgrade(database.ConnectionString))));

        Assert.All(results, result => Assert.True(result.Successful, result.Error?.ToString()));
        Assert.Equal(1, results.Sum(result => result.Scripts.Count()));
        Assert.Equal(1L, await database.ScalarAsync<long>("SELECT count(*) FROM schemaversions"));
    }

    [Fact]
    public async Task Migrate_verb_applies_the_schema_from_the_StoreDiscovery_connection_string()
    {
        await using var database = await PostgresDatabase.CreateEmptyAsync();
        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:StoreDiscovery"] = database.ConnectionString,
            })
            .Build();

        Assert.Equal(0, AccountsSchema.Migrate(configuration));
        Assert.Equal(0, AccountsSchema.Migrate(configuration));
        Assert.Equal(1L, await database.ScalarAsync<long>("SELECT count(*) FROM schemaversions"));
    }

    [Fact]
    public void Migrate_verb_fails_without_a_connection_string()
    {
        Assert.Equal(1, AccountsSchema.Migrate(new ConfigurationBuilder().Build()));
    }

    [Fact]
    public async Task Users_are_unique_per_issuer_and_subject()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        await database.InsertUserAsync("same-subject");

        var error = await Assert.ThrowsAsync<PostgresException>(() => database.InsertUserAsync("same-subject"));

        Assert.Equal(PostgresErrorCodes.UniqueViolation, error.SqlState);
        Assert.Equal("users_auth_identity_key", error.ConstraintName);
    }

    [Fact]
    public async Task Deleting_a_user_removes_its_favorites_and_merge_keys()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var deleted = await database.InsertUserAsync("deleted");
        var kept = await database.InsertUserAsync("kept");
        foreach (var userId in new[] { deleted, kept })
        {
            await database.ExecuteAsync(
                "INSERT INTO favorite_stores (user_id, store_id) VALUES (@user_id, 'place-1')",
                ("user_id", userId));
            await database.ExecuteAsync(
                "INSERT INTO favorite_merges (user_id, merge_key, request_hash, result) VALUES (@user_id, @merge_key, @hash, '{}')",
                ("user_id", userId),
                ("merge_key", Guid.NewGuid()),
                ("hash", new byte[32]));
        }

        await database.ExecuteAsync("DELETE FROM users WHERE id = @id", ("id", deleted));

        Assert.Equal(0L, await RowsForAsync(database, "favorite_stores", deleted));
        Assert.Equal(0L, await RowsForAsync(database, "favorite_merges", deleted));
        Assert.Equal(1L, await RowsForAsync(database, "favorite_stores", kept));
        Assert.Equal(1L, await RowsForAsync(database, "favorite_merges", kept));
    }

    [Theory]
    [InlineData(0)]
    [InlineData(129)]
    public async Task Auth_subject_outside_1_to_128_characters_violates_the_check(int length)
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();

        var error = await Assert.ThrowsAsync<PostgresException>(
            () => database.InsertUserAsync(new string('s', length)));

        Assert.Equal(PostgresErrorCodes.CheckViolation, error.SqlState);
        Assert.Equal("users_auth_subject_check", error.ConstraintName);
    }

    [Fact]
    public async Task Auth_subject_of_128_characters_is_accepted()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();

        await database.InsertUserAsync(new string('s', 128));
    }

    private static async Task<List<string>> TablesAsync(PostgresDatabase database)
    {
        await using var command = database.DataSource.CreateCommand(
            "SELECT table_name::text FROM information_schema.tables WHERE table_schema = 'public' ORDER BY table_name");
        await using var reader = await command.ExecuteReaderAsync();
        var tables = new List<string>();
        while (await reader.ReadAsync())
        {
            tables.Add(reader.GetString(0));
        }

        return tables;
    }

    private static Task<long> RowsForAsync(PostgresDatabase database, string table, Guid userId) =>
        database.ScalarAsync<long>($"SELECT count(*) FROM {table} WHERE user_id = @user_id", ("user_id", userId));
}
