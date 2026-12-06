using System.Buffers.Binary;
using System.Data;
using System.Security.Cryptography;
using System.Text;
using Npgsql;

public sealed record MergeResult(int Added, int AlreadyPresent, DateTimeOffset AppliedAt);

public abstract record MergeOutcome
{
    private MergeOutcome()
    {
    }

    // First application of this key: the batch was written.
    public sealed record Applied(MergeResult Result) : MergeOutcome;

    // The key was already applied to the same batch: nothing written, first result returned.
    public sealed record Replayed(MergeResult Result) : MergeOutcome;

    // The key was already applied to a different batch: nothing written.
    public sealed record KeyReused : MergeOutcome;
}

// Account storage. Input validation belongs to the HTTP boundary; the
// schema's checks reject what slips past it, and roll back the whole merge.
public sealed class AccountStore(NpgsqlDataSource dataSource)
{
    private static readonly UTF8Encoding StrictUtf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);

    // Applies a batch of anonymous favorites once per (user, merge key). The
    // key's row is claimed first, so a concurrent request with the same key
    // waits on it, then replays the stored result.
    public async Task<MergeOutcome> MergeFavoritesAsync(
        Guid userId,
        Guid mergeKey,
        IReadOnlyCollection<string> storeIds,
        CancellationToken cancellationToken)
    {
        string[] batch = [.. storeIds.Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal)];
        var requestHash = RequestHash(batch);

        await using var connection = await dataSource.OpenConnectionAsync(cancellationToken);
        await using var transaction = await connection.BeginTransactionAsync(IsolationLevel.ReadCommitted, cancellationToken);

        await using var claim = new NpgsqlCommand(
            """
            INSERT INTO favorite_merges (user_id, merge_key, request_hash, result)
            VALUES (@user_id, @merge_key, @request_hash, '{}')
            ON CONFLICT (user_id, merge_key) DO NOTHING
            """,
            connection,
            transaction);
        claim.Parameters.AddWithValue("user_id", userId);
        claim.Parameters.AddWithValue("merge_key", mergeKey);
        claim.Parameters.AddWithValue("request_hash", requestHash);
        MergeOutcome outcome = await claim.ExecuteNonQueryAsync(cancellationToken) == 1
            ? new MergeOutcome.Applied(await ApplyAsync(connection, transaction, userId, mergeKey, batch, cancellationToken))
            : await StoredOutcomeAsync(connection, transaction, userId, mergeKey, requestHash, cancellationToken);

        await transaction.CommitAsync(cancellationToken);
        return outcome;
    }

    private static async Task<MergeResult> ApplyAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        Guid userId,
        Guid mergeKey,
        string[] batch,
        CancellationToken cancellationToken)
    {
        await using var apply = new NpgsqlCommand(
            """
            WITH added AS (
                INSERT INTO favorite_stores (user_id, store_id)
                SELECT @user_id, unnest(@store_ids)
                ON CONFLICT DO NOTHING
                RETURNING 1
            )
            UPDATE favorite_merges
            SET result = jsonb_build_object(
                'added', (SELECT count(*) FROM added),
                'alreadyPresent', cardinality(@store_ids) - (SELECT count(*) FROM added))
            WHERE user_id = @user_id AND merge_key = @merge_key
            RETURNING (result ->> 'added')::int, (result ->> 'alreadyPresent')::int, applied_at
            """,
            connection,
            transaction);
        apply.Parameters.AddWithValue("user_id", userId);
        apply.Parameters.AddWithValue("merge_key", mergeKey);
        apply.Parameters.AddWithValue("store_ids", batch);
        await using var reader = await apply.ExecuteReaderAsync(cancellationToken);
        await reader.ReadAsync(cancellationToken);
        return ReadResult(reader, 0);
    }

    // Runs after the claim lost to a committed row. Under READ COMMITTED this
    // statement takes a fresh snapshot, so it sees that row.
    private static async Task<MergeOutcome> StoredOutcomeAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        Guid userId,
        Guid mergeKey,
        byte[] requestHash,
        CancellationToken cancellationToken)
    {
        await using var read = new NpgsqlCommand(
            """
            SELECT request_hash, (result ->> 'added')::int, (result ->> 'alreadyPresent')::int, applied_at
            FROM favorite_merges
            WHERE user_id = @user_id AND merge_key = @merge_key
            """,
            connection,
            transaction);
        read.Parameters.AddWithValue("user_id", userId);
        read.Parameters.AddWithValue("merge_key", mergeKey);
        await using var reader = await read.ExecuteReaderAsync(cancellationToken);
        if (!await reader.ReadAsync(cancellationToken))
        {
            throw new InvalidOperationException("The merge key's row was deleted while the merge ran.");
        }

        return reader.GetFieldValue<byte[]>(0).AsSpan().SequenceEqual(requestHash)
            ? new MergeOutcome.Replayed(ReadResult(reader, 1))
            : new MergeOutcome.KeyReused();
    }

    private static MergeResult ReadResult(NpgsqlDataReader reader, int first) =>
        new(reader.GetInt32(first), reader.GetInt32(first + 1), reader.GetFieldValue<DateTimeOffset>(first + 2));

    // SHA-256 over each ID as a 4-byte big-endian length and its UTF-8 bytes,
    // so no two different batches share an encoding. Throws on unpaired
    // surrogates rather than hashing them as U+FFFD.
    private static byte[] RequestHash(string[] batch)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        Span<byte> length = stackalloc byte[4];
        foreach (var storeId in batch)
        {
            var bytes = StrictUtf8.GetBytes(storeId);
            BinaryPrimitives.WriteInt32BigEndian(length, bytes.Length);
            hash.AppendData(length);
            hash.AppendData(bytes);
        }

        return hash.GetHashAndReset();
    }
}
