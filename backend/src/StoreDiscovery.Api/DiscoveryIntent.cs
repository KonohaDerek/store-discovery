using System.Globalization;
using System.Text;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

public sealed record DiscoveryConstraints(string? Category, bool? OpenNow, int? RadiusMeters, string? Q)
{
    [JsonIgnore]
    public bool HasSubject => Category is not null || Q is not null;
}

[JsonConverter(typeof(JsonStringEnumConverter<UnsupportedReason>))]
public enum UnsupportedReason
{
    [JsonStringEnumMemberName("noFactualField")] NoFactualField,
    [JsonStringEnumMemberName("timeWindow")] TimeWindow,
    [JsonStringEnumMemberName("negated")] Negated,
    [JsonStringEnumMemberName("unusableRadius")] UnusableRadius,
    [JsonStringEnumMemberName("conflicting")] Conflicting,
}

public sealed record UnsupportedPhrase(string Phrase, UnsupportedReason Reason);

[JsonConverter(typeof(JsonStringEnumConverter<IntentFallback>))]
public enum IntentFallback
{
    [JsonStringEnumMemberName("none")] None,
    [JsonStringEnumMemberName("keyword")] Keyword,
}

// RadiusPhrase is the text a parsed radius came from, kept so Apply can name it when the radius is unusable.
public sealed record IntentInterpretation(
    string Parser,
    DiscoveryConstraints Applied,
    IReadOnlyList<UnsupportedPhrase> Unsupported,
    IntentFallback Fallback,
    [property: JsonIgnore] string? RadiusPhrase = null);

public interface IDiscoveryIntentParser
{
    // ValueTask so a model-backed parser can be async; the rules parser completes synchronously.
    ValueTask<IntentInterpretation> ParseAsync(string text, CancellationToken cancellationToken);
}

public static class DiscoveryIntent
{
    public const int MaxLength = 200;

    // Explicit query params win; the parse only fills gaps. A parsed radius needs coordinates and the valid range.
    public static (DiscoveryQuery Query, IntentInterpretation Interpretation) Apply(
        DiscoveryQuery query,
        IntentInterpretation parsed)
    {
        var unsupported = parsed.Unsupported.ToList();
        var radius = query.RadiusMeters;
        if (radius is null && parsed.Applied.RadiusMeters is { } parsedRadius)
        {
            if (query.Lat.HasValue && query.Lng.HasValue &&
                parsedRadius is >= 1 and <= DiscoveryQuery.MaxRadiusMeters)
            {
                radius = parsedRadius;
            }
            else
            {
                unsupported.Add(new(
                    parsed.RadiusPhrase ?? $"{parsedRadius} m",
                    UnsupportedReason.UnusableRadius));
            }
        }

        var applied = new DiscoveryConstraints(
            string.IsNullOrWhiteSpace(query.Category) ? parsed.Applied.Category : query.Category,
            query.OpenNow ?? parsed.Applied.OpenNow,
            radius,
            parsed.Applied.Q);
        var merged = new DiscoveryQuery
        {
            Q = applied.Q,
            Category = applied.Category,
            Lat = query.Lat,
            Lng = query.Lng,
            RadiusMeters = applied.RadiusMeters,
            OpenNow = applied.OpenNow,
            Area = query.Area,
            Cursor = query.Cursor,
            PreferredCategories = query.PreferredCategories,
        };

        return (merged, parsed with { Applied = applied, Unsupported = unsupported, RadiusPhrase = null });
    }
}

public sealed partial class RuleDiscoveryIntentParser : IDiscoveryIntentParser
{
    public const string Name = "rules-v1";

    private enum Kind { Category, OpenNow, Distance, Proximity, Attribute, TimeWindow, Negator, Filler, Separator, Residue }

    private static readonly (Kind Kind, string? Category, string[] Texts)[] Table =
    [
        (Kind.Category, "food.cafe", ["咖啡店", "咖啡廳", "咖啡館", "咖啡", "cafe", "cafes", "café", "cafés", "coffee shop", "coffee shops", "coffee"]),
        (Kind.Category, "food.restaurant", ["餐廳", "餐館", "restaurant", "restaurants"]),
        (Kind.Category, "food.bar", ["酒吧", "bar", "bars", "pub", "pubs"]),
        (Kind.Category, "food.bakery", ["麵包店", "烘焙坊", "麵包", "bakery", "bakeries"]),
        (Kind.Category, "health.pharmacy", ["藥局", "藥房", "pharmacy", "pharmacies", "drugstore", "drugstores"]),
        (Kind.Category, "retail.supermarket", ["超市", "超級市場", "supermarket", "supermarkets", "grocery", "grocery store", "grocery stores"]),
        (Kind.OpenNow, null, [
            "現在還有開", "現在有開", "還有開", "營業中", "有營業", "現在開", "現在營業", "有開", "開著", "還開著",
            "open now", "still open", "currently open", "open right now", "open"]),
        (Kind.Proximity, null, [
            "附近", "周邊", "周圍", "旁邊", "這附近",
            "nearby", "near me", "close by", "around me", "around here", "near here", "close to me", "near"]),
        (Kind.Attribute, null, [
            "適合帶小孩", "帶小孩", "親子", "親子友善", "兒童友善", "小孩", "wifi", "插座", "不限時", "安靜",
            "寵物友善", "可帶寵物", "寵物", "平價", "便宜", "評價好", "評價高", "高評價", "好評", "停車",
            "停車場", "好停車", "素食", "蔬食", "無障礙", "適合讀書", "適合工作",
            "kid-friendly", "kid friendly", "kids", "family-friendly", "family friendly", "child-friendly",
            "good for kids", "wi-fi", "outlets", "power outlets", "sockets", "no time limit", "quiet",
            "pet-friendly", "pet friendly", "dog-friendly", "dog friendly", "cheap", "affordable",
            "inexpensive", "budget", "highly rated", "top rated", "top-rated", "good reviews",
            "well reviewed", "best", "parking", "vegetarian", "vegan", "wheelchair accessible", "accessible"]),
        (Kind.TimeWindow, null, [
            "明天", "明早", "今晚", "今天晚上", "晚上", "週末", "周末", "假日", "24小時", "半夜", "凌晨",
            "後天", "早上", "上午", "中午", "下午", "傍晚", "深夜",
            "星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日", "星期天",
            "週一", "週二", "週三", "週四", "週五", "週六", "週日", "週天",
            "周一", "周二", "周三", "周四", "周五", "周六", "周日", "周天",
            "禮拜一", "禮拜二", "禮拜三", "禮拜四", "禮拜五", "禮拜六", "禮拜日", "禮拜天",
            "tomorrow", "tonight", "this weekend", "weekend", "weekends", "24 hours", "24/7", "24h",
            "late night", "this evening", "later", "morning", "this morning", "afternoon", "this afternoon",
            "evening", "midnight", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
            "sunday", "mondays", "tuesdays", "wednesdays", "thursdays", "fridays", "saturdays", "sundays"]),
        (Kind.Negator, null, [
            "不", "不要", "不用", "不一定", "不是", "不想", "沒", "沒有", "非", "無", "別",
            "not", "no", "without", "don't", "don’t", "dont", "do not", "isn't", "aren't", "never"]),
        (Kind.Filler, null, [
            "的", "和", "與", "跟", "或", "或是", "還是", "想找", "找", "想要", "要", "只", "只要", "是", "有",
            "一家", "一間", "請", "幫我", "我想", "我要", "給我", "推薦", "有沒有", "嗎", "呢", "吧", "可以",
            "在", "非常", "很",
            "a", "an", "the", "find", "me", "show", "for", "and", "or", "with", "some", "any", "i", "i'm",
            "want", "need", "looking", "please", "that", "which", "is", "are", "place", "places", "spot",
            "somewhere", "where", "can", "to", "go", "get", "on"]),
    ];

    private static readonly (string Text, Kind Kind, string? Category)[] Phrases = Table
        .SelectMany(row => row.Texts.Select(text => (Normalize(text).ToLowerInvariant(), row.Kind, row.Category)))
        .DistinctBy(phrase => phrase.Item1)
        .OrderByDescending(phrase => phrase.Item1.Length)
        .ToArray();

    public static IReadOnlySet<string> Categories { get; } = Table
        .Where(row => row.Kind == Kind.Category)
        .Select(row => row.Category!)
        .ToHashSet();

    // Text is NFKC-normalized before tokenizing, so fullwidth ，；！？ arrive here as , ; ! ?.
    private const string Separators ="、,。;!?\n";

    [GeneratedRegex(
        @"(?<![a-z0-9.])(?:within\s*)?(?<n>[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?)\s*(?<u>公里|千米|kilometers?|kilometres?|kms?|公尺|米|meters?|metres?|m)(?![a-z])(?:以內|之內|內)?",
        RegexOptions.CultureInvariant)]
    private static partial Regex DistancePattern();

    private sealed record Token(Kind Kind, int Start, int End, string? Category = null, int? Meters = null);

    public ValueTask<IntentInterpretation> ParseAsync(string text, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        return ValueTask.FromResult(Parse(text));
    }

    private static IntentInterpretation Parse(string text)
    {
        var normalized = Normalize(text.Trim());
        var tokens = Tokenize(normalized.ToLowerInvariant());
        ResolveNegators(tokens);

        var negated = NegatedTokens(tokens);
        bool IsActive(Token token) => !negated.Contains(token);
        bool IsRecognized(Token token) => token.Kind is not (Kind.Filler or Kind.Separator or Kind.Residue or Kind.Negator);

        if (!tokens.Any(IsRecognized))
        {
            return new(Name, new(null, null, null, text.Trim()), [], IntentFallback.Keyword);
        }

        var reasons = new Dictionary<Token, UnsupportedReason>();
        foreach (var token in negated)
        {
            reasons[token] = UnsupportedReason.Negated;
        }

        var hasTimeWindow = tokens.Any(token => token.Kind == Kind.TimeWindow && IsActive(token));
        foreach (var token in tokens.Where(IsActive))
        {
            if (token.Kind == Kind.Attribute)
            {
                reasons[token] = UnsupportedReason.NoFactualField;
            }
            else if (token.Kind == Kind.TimeWindow || (token.Kind == Kind.OpenNow && hasTimeWindow))
            {
                reasons[token] = UnsupportedReason.TimeWindow;
            }
        }

        var categories = tokens.Where(token => token.Kind == Kind.Category && IsActive(token)).ToList();
        var keywords = tokens.Where(token => token.Kind == Kind.Residue && IsActive(token)).ToList();
        var hasKeyword = keywords.Count > 0;
        string? category = null;
        if (categories.Select(token => token.Category).Distinct().Count() > 1)
        {
            categories.ForEach(token => reasons[token] = UnsupportedReason.Conflicting);
            categories.Clear();
        }
        else if (!hasKeyword && categories.Count > 0)
        {
            category = categories[0].Category;
        }

        var distances = tokens.Where(token => token.Kind == Kind.Distance && IsActive(token)).ToList();
        Token? radius = null;
        if (distances.Select(token => token.Meters).Distinct().Count() > 1)
        {
            distances.ForEach(token => reasons[token] = UnsupportedReason.Conflicting);
        }
        else
        {
            radius = distances.FirstOrDefault();
        }

        var openNow = tokens.Any(token => token.Kind == Kind.OpenNow && !reasons.ContainsKey(token)) ? true : (bool?)null;
        var q = hasKeyword ? Subject(normalized, tokens, [.. keywords, .. categories]) : null;
        var unsupported = reasons
            .OrderBy(pair => pair.Key.Start)
            .Select(pair => new UnsupportedPhrase(Slice(normalized, pair.Key), pair.Value))
            .ToArray();

        return new(
            Name,
            new(category, openNow, radius?.Meters, q),
            unsupported,
            IntentFallback.None,
            radius is null ? null : Slice(normalized, radius));
    }

    private static List<Token> Tokenize(string lower)
    {
        var distances = DistancePattern().Matches(lower).ToDictionary(match => match.Index);
        var tokens = new List<Token>();
        var residueStart = -1;

        void FlushResidue(int end)
        {
            if (residueStart >= 0)
            {
                tokens.Add(new(Kind.Residue, residueStart, end));
                residueStart = -1;
            }
        }

        var index = 0;
        while (index < lower.Length)
        {
            if (Separators.Contains(lower[index]) || IsBlank(lower[index]))
            {
                FlushResidue(index);
                if (Separators.Contains(lower[index]))
                {
                    tokens.Add(new(Kind.Separator, index, index + 1));
                }

                index++;
                continue;
            }

            Token? token = null;
            if (distances.TryGetValue(index, out var distance))
            {
                token = new(Kind.Distance, index, index + distance.Length, Meters: Meters(distance));
            }
            else
            {
                foreach (var (text, kind, category) in Phrases)
                {
                    if (string.CompareOrdinal(lower, index, text, 0, text.Length) == 0 &&
                        IsWordBoundary(lower, index, index + text.Length))
                    {
                        token = new(kind, index, index + text.Length, category);
                        break;
                    }
                }
            }

            if (token is null)
            {
                residueStart = residueStart < 0 ? index : residueStart;
                index++;
                continue;
            }

            FlushResidue(index);
            tokens.Add(token);
            index = token.End;
        }

        FlushResidue(lower.Length);
        return tokens;
    }

    // A negator glued to an unknown word (無印良品, 不二家) is part of that word, and one with nothing
    // recognized after it in its clause negates nothing. Both stay keyword text.
    private static void ResolveNegators(List<Token> tokens)
    {
        for (var index = 0; index < tokens.Count; index++)
        {
            var token = tokens[index];
            if (token.Kind != Kind.Negator)
            {
                continue;
            }

            var gluedToWord = index + 1 < tokens.Count &&
                tokens[index + 1] is { Kind: Kind.Residue } next &&
                next.Start == token.End;
            var negatesSomething = tokens
                .Skip(index + 1)
                .TakeWhile(other => other.Kind != Kind.Separator)
                .Any(other => other.Kind is not (Kind.Filler or Kind.Residue or Kind.Negator));
            if (gluedToWord || !negatesSomething)
            {
                tokens[index] = token with { Kind = Kind.Residue };
            }
        }

        for (var index = tokens.Count - 1; index > 0; index--)
        {
            if (tokens[index] is { Kind: Kind.Residue } current &&
                tokens[index - 1] is { Kind: Kind.Residue } previous &&
                previous.End == current.Start)
            {
                tokens[index - 1] = previous with { End = current.End };
                tokens.RemoveAt(index);
            }
        }
    }

    // A negator marks every recognized phrase and keyword word after it in the same clause.
    private static HashSet<Token> NegatedTokens(List<Token> tokens)
    {
        var negated = new HashSet<Token>();
        var negating = false;
        foreach (var token in tokens)
        {
            switch (token.Kind)
            {
                case Kind.Separator:
                    negating = false;
                    break;
                case Kind.Negator:
                    negating = true;
                    break;
                case Kind.Filler:
                    break;
                default:
                    if (negating)
                    {
                        negated.Add(token);
                    }

                    break;
            }
        }

        return negated;
    }

    // The keyword runs from the first to the last kept keyword word or usable category phrase. Filter
    // and negated phrases are blanked out, along with filler glued to them (台北車站附近的拉麵 → 台北車站 拉麵).
    private static string Subject(string normalized, List<Token> tokens, HashSet<Token> kept)
    {
        var content = tokens.Where(kept.Contains).ToList();
        var removed = tokens
            .Where(token => token.Kind is not (Kind.Filler or Kind.Separator) && !kept.Contains(token))
            .ToHashSet();
        var gluedFiller = tokens.Where((token, index) =>
            token.Kind == Kind.Filler &&
            ((index > 0 && tokens[index - 1].End == token.Start && removed.Contains(tokens[index - 1])) ||
             (index + 1 < tokens.Count && tokens[index + 1].Start == token.End && removed.Contains(tokens[index + 1]))));
        var chars = normalized.ToCharArray();
        foreach (var token in removed.Concat(gluedFiller))
        {
            Array.Fill(chars, ' ', token.Start, token.End - token.Start);
        }

        var subject = new string(chars, content[0].Start, content[^1].End - content[0].Start);
        return string.Join(' ', subject.Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }

    private static int Meters(Match match)
    {
        var value = double.Parse(match.Groups["n"].Value.Replace(",", ""), CultureInfo.InvariantCulture);
        var unit = match.Groups["u"].Value;
        var factor = unit is "公里" or "千米" || unit.StartsWith('k') ? 1000 : 1;
        return (int)Math.Min(Math.Round(value * factor, MidpointRounding.AwayFromZero), int.MaxValue);
    }

    // Punctuation and symbols outside a phrase (a trailing ".", 「」 quotes, emoji) separate words like spaces.
    private static bool IsBlank(char value) =>
        char.IsWhiteSpace(value) || char.IsPunctuation(value) || char.IsSymbol(value);

    private static bool IsWordBoundary(string text, int start, int end) =>
        (!IsWordChar(text[start]) || start == 0 || !IsWordChar(text[start - 1])) &&
        (!IsWordChar(text[end - 1]) || end == text.Length || !IsWordChar(text[end]));

    // Latin letters and digits form words; CJK text has no word boundaries, so phrases match anywhere in it.
    private static bool IsWordChar(char value) => value < '⺀' && char.IsLetterOrDigit(value);

    private static string Slice(string text, Token token) => text[token.Start..token.End];

    private static string Normalize(string text) => text.Normalize(NormalizationForm.FormKC);
}
