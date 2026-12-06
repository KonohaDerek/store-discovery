using Npgsql;
using Xunit;

namespace StoreDiscovery.Api.Tests;

public sealed class FavoritesMergeTests
{
    [Fact]
    public async Task Merge_adds_new_favorites_and_counts_the_ones_already_held()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var userId = await UserHoldingAsync(database, "B", "C");

        var outcome = await new AccountStore(database.DataSource).MergeFavoritesAsync(
            userId, Guid.NewGuid(), ["A", "B"], CancellationToken.None);

        var applied = Assert.IsType<MergeOutcome.Applied>(outcome);
        Assert.Equal((1, 1), (applied.Result.Added, applied.Result.AlreadyPresent));
        Assert.Equal(["A", "B", "C"], await database.FavoritesAsync(userId));
    }

    [Fact]
    public async Task Retry_after_a_lost_response_replays_the_first_result_and_keeps_a_later_removal()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var userId = await UserHoldingAsync(database, "B", "C");
        var store = new AccountStore(database.DataSource);
        var mergeKey = Guid.NewGuid();
        var first = Assert.IsType<MergeOutcome.Applied>(
            await store.MergeFavoritesAsync(userId, mergeKey, ["A", "B"], CancellationToken.None));
        await database.ExecuteAsync(
            "DELETE FROM favorite_stores WHERE user_id = @user_id AND store_id = 'A'", ("user_id", userId));

        // The same batch, in another order and with a duplicate.
        var retry = await store.MergeFavoritesAsync(userId, mergeKey, ["B", "A", "A"], CancellationToken.None);

        Assert.Equal(new MergeOutcome.Replayed(first.Result), retry);
        Assert.Equal(["B", "C"], await database.FavoritesAsync(userId));
    }

    [Fact]
    public async Task Concurrent_requests_with_one_key_apply_once()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var userId = await UserHoldingAsync(database, "B");
        var store = new AccountStore(database.DataSource);
        var mergeKey = Guid.NewGuid();

        // Holding a lock that conflicts with INSERT queues all ten requests, each
        // on its own connection, so they start the merge together on release.
        Task<MergeOutcome>[] requests;
        await using (var gate = await database.DataSource.OpenConnectionAsync())
        await using (var gateTransaction = await gate.BeginTransactionAsync())
        {
            await using (var lockTable = new NpgsqlCommand(
                "LOCK TABLE favorite_merges IN SHARE ROW EXCLUSIVE MODE", gate, gateTransaction))
            {
                await lockTable.ExecuteNonQueryAsync();
            }

            requests = [.. Enumerable.Range(0, 10).Select(_ => Task.Run(() =>
                store.MergeFavoritesAsync(userId, mergeKey, ["A", "B", "C"], CancellationToken.None)))];
            await WaitForLockWaitersAsync(database, 10);
            await gateTransaction.CommitAsync();
        }

        var outcomes = await Task.WhenAll(requests);

        var applied = Assert.Single(outcomes.OfType<MergeOutcome.Applied>());
        Assert.Equal((2, 1), (applied.Result.Added, applied.Result.AlreadyPresent));
        var replayed = outcomes.OfType<MergeOutcome.Replayed>().ToList();
        Assert.Equal(9, replayed.Count);
        Assert.All(replayed, outcome => Assert.Equal(applied.Result, outcome.Result));
        Assert.Equal(["A", "B", "C"], await database.FavoritesAsync(userId));
        Assert.Equal(1L, await database.ScalarAsync<long>("SELECT count(*) FROM favorite_merges"));
    }

    [Fact]
    public async Task Reusing_a_key_for_another_batch_changes_nothing()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var userId = await UserHoldingAsync(database);
        var store = new AccountStore(database.DataSource);
        var mergeKey = Guid.NewGuid();
        await store.MergeFavoritesAsync(userId, mergeKey, ["A"], CancellationToken.None);

        var outcome = await store.MergeFavoritesAsync(userId, mergeKey, ["A", "D"], CancellationToken.None);

        Assert.IsType<MergeOutcome.KeyReused>(outcome);
        Assert.Equal(["A"], await database.FavoritesAsync(userId));
    }

    [Fact]
    public async Task One_key_applies_independently_for_each_user()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var first = await UserHoldingAsync(database);
        var second = await UserHoldingAsync(database);
        var store = new AccountStore(database.DataSource);
        var mergeKey = Guid.NewGuid();

        var firstOutcome = await store.MergeFavoritesAsync(first, mergeKey, ["A"], CancellationToken.None);
        var secondOutcome = await store.MergeFavoritesAsync(second, mergeKey, ["A", "B"], CancellationToken.None);

        Assert.IsType<MergeOutcome.Applied>(firstOutcome);
        Assert.IsType<MergeOutcome.Applied>(secondOutcome);
        Assert.Equal(["A"], await database.FavoritesAsync(first));
        Assert.Equal(["A", "B"], await database.FavoritesAsync(second));
    }

    [Fact]
    public async Task A_store_id_the_schema_rejects_rolls_back_the_whole_merge()
    {
        await using var database = await PostgresDatabase.CreateMigratedAsync();
        var userId = await UserHoldingAsync(database);
        var store = new AccountStore(database.DataSource);
        var mergeKey = Guid.NewGuid();

        var error = await Assert.ThrowsAsync<PostgresException>(() =>
            store.MergeFavoritesAsync(userId, mergeKey, ["A", new string('x', 513)], CancellationToken.None));

        Assert.Equal(PostgresErrorCodes.CheckViolation, error.SqlState);
        Assert.Empty(await database.FavoritesAsync(userId));
        Assert.Equal(0L, await database.ScalarAsync<long>("SELECT count(*) FROM favorite_merges"));
        Assert.IsType<MergeOutcome.Applied>(
            await store.MergeFavoritesAsync(userId, mergeKey, ["A"], CancellationToken.None));
    }

    private static async Task<Guid> UserHoldingAsync(PostgresDatabase database, params string[] storeIds)
    {
        var userId = await database.InsertUserAsync(Guid.NewGuid().ToString("N"));
        foreach (var storeId in storeIds)
        {
            await database.ExecuteAsync(
                "INSERT INTO favorite_stores (user_id, store_id) VALUES (@user_id, @store_id)",
                ("user_id", userId),
                ("store_id", storeId));
        }

        return userId;
    }

    private static async Task WaitForLockWaitersAsync(PostgresDatabase database, int count)
    {
        var deadline = DateTime.UtcNow.AddSeconds(30);
        while (await database.ScalarAsync<long>(
            "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'") < count)
        {
            Assert.True(DateTime.UtcNow < deadline, $"Fewer than {count} merges reached the lock within 30 s.");
            await Task.Delay(20);
        }
    }
}
