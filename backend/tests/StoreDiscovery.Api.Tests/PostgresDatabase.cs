using Npgsql;

namespace StoreDiscovery.Api.Tests;

// A throwaway database on the server named by ConnectionStrings__StoreDiscoveryTests
// (set by docker-compose.yml and the backend CI job). Each instance creates its own
// database and drops it on dispose, so tests never share rows.
public sealed class PostgresDatabase : IAsyncDisposable
{
    private const string ServerVariable = "ConnectionStrings__StoreDiscoveryTests";

    private readonly string serverConnectionString;

    private PostgresDatabase(string serverConnectionString, string name)
    {
        this.serverConnectionString = serverConnectionString;
        Name = name;
        ConnectionString = new NpgsqlConnectionStringBuilder(serverConnectionString) { Database = name }.ConnectionString;
        DataSource = NpgsqlDataSource.Create(ConnectionString);
    }

    public string Name { get; }

    public string ConnectionString { get; }

    public NpgsqlDataSource DataSource { get; }

    // Fails rather than skips when the server is not configured, so a CI job
    // without Postgres cannot pass the database tests silently.
    public static async Task<PostgresDatabase> CreateEmptyAsync()
    {
        var server = Environment.GetEnvironmentVariable(ServerVariable);
        if (string.IsNullOrWhiteSpace(server))
        {
            throw new InvalidOperationException(
                $"{ServerVariable} is not set. The database tests need PostgreSQL: run them in the DevContainer (docker-compose.yml) or the backend CI job.");
        }

        var name = $"storediscovery_test_{Guid.NewGuid():N}";
        await using (var connection = new NpgsqlConnection(server))
        {
            await connection.OpenAsync();
            await using var create = new NpgsqlCommand($"CREATE DATABASE {name}", connection);
            await create.ExecuteNonQueryAsync();
        }

        return new PostgresDatabase(server, name);
    }

    // An empty database with the schema applied through the same code the migrate verb runs.
    public static async Task<PostgresDatabase> CreateMigratedAsync()
    {
        var database = await CreateEmptyAsync();
        try
        {
            var result = AccountsSchema.Upgrade(database.ConnectionString);
            if (!result.Successful)
            {
                throw new InvalidOperationException("Migration failed.", result.Error);
            }
        }
        catch
        {
            await database.DisposeAsync();
            throw;
        }

        return database;
    }

    public async Task<Guid> InsertUserAsync(string subject = "subject-1")
    {
        var id = Guid.NewGuid();
        await ExecuteAsync(
            "INSERT INTO users (id, auth_issuer, auth_subject) VALUES (@id, 'https://securetoken.google.com/test', @subject)",
            ("id", id),
            ("subject", subject));
        return id;
    }

    public async Task<int> ExecuteAsync(string sql, params (string Name, object Value)[] parameters)
    {
        await using var command = Command(sql, parameters);
        return await command.ExecuteNonQueryAsync();
    }

    public async Task<T?> ScalarAsync<T>(string sql, params (string Name, object Value)[] parameters)
    {
        await using var command = Command(sql, parameters);
        return (T?)await command.ExecuteScalarAsync();
    }

    private NpgsqlCommand Command(string sql, (string Name, object Value)[] parameters)
    {
        var command = DataSource.CreateCommand(sql);
        foreach (var (parameterName, value) in parameters)
        {
            command.Parameters.AddWithValue(parameterName, value);
        }

        return command;
    }

    public async Task<List<string>> FavoritesAsync(Guid userId)
    {
        await using var command = DataSource.CreateCommand(
            "SELECT store_id FROM favorite_stores WHERE user_id = @user_id ORDER BY store_id");
        command.Parameters.AddWithValue("user_id", userId);
        await using var reader = await command.ExecuteReaderAsync();
        var storeIds = new List<string>();
        while (await reader.ReadAsync())
        {
            storeIds.Add(reader.GetString(0));
        }

        return storeIds;
    }

    public async ValueTask DisposeAsync()
    {
        await DataSource.DisposeAsync();
        await using var connection = new NpgsqlConnection(serverConnectionString);
        await connection.OpenAsync();
        await using var drop = new NpgsqlCommand($"DROP DATABASE IF EXISTS {Name} WITH (FORCE)", connection);
        await drop.ExecuteNonQueryAsync();
    }
}
