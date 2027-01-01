using System.Collections;
using System.Security.Cryptography;
using System.Text;

namespace RealtimeHud.App;

public sealed record ApiKey(string Value, string Source);

public static class EnvFile
{
    public static IReadOnlyList<string> Candidates { get; } =
    [
        Path.Combine(Environment.CurrentDirectory, ".env"),
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config", "realtime-hud", ".env"),
    ];

    public static string? Value(string name, string path)
    {
        if (!File.Exists(path)) return null;
        var line = File.ReadLines(path)
            .Select(line => line.Trim())
            .FirstOrDefault(line => line.StartsWith($"{name}=") || line.StartsWith($"export {name}="));
        if (line is null) return null;
        var value = line[(line.IndexOf('=') + 1)..].Trim().Trim('"', '\'');
        return value.Length > 0 ? value : null;
    }
}

public static class ApiKeyResolver
{
    public const string DefaultVariable = "GEMINI_API_KEY";
    private const string PaidVariable = "GEMINI_API_KEY_PAID";

    /// <summary>The paid key comes before numbered ones: Google may use free-tier content to improve its products.</summary>
    public static IReadOnlyList<string> VariableNames(IEnumerable<string> environmentNames) => environmentNames
        .Where(name => name.StartsWith(DefaultVariable, StringComparison.OrdinalIgnoreCase))
        .Distinct(StringComparer.OrdinalIgnoreCase)
        .OrderByDescending(name => name.Equals(DefaultVariable, StringComparison.OrdinalIgnoreCase))
        .ThenByDescending(name => name.Equals(PaidVariable, StringComparison.OrdinalIgnoreCase))
        .ThenBy(name => name, StringComparer.OrdinalIgnoreCase)
        .ToList();

    public static IReadOnlyList<string> AvailableVariables() => VariableNames(
        EnvironmentNames(EnvironmentVariableTarget.Process).Concat(EnvironmentNames(EnvironmentVariableTarget.User)));

    /// <summary>Order: key pasted in Settings, the variable chosen there, GEMINI_API_KEY, `.env`, then other GEMINI_API_KEY_* variables.</summary>
    public static ApiKey? Resolve(string chosenVariable)
    {
        var pasted = SecretStore.Load();
        if (pasted is not null) return new ApiKey(pasted, "Settings");
        return FromVariable(chosenVariable)
            ?? FromVariable(DefaultVariable)
            ?? FromEnvFiles()
            ?? AvailableVariables().Select(FromVariable).FirstOrDefault(key => key is not null);
    }

    private static IEnumerable<string> EnvironmentNames(EnvironmentVariableTarget target) =>
        Environment.GetEnvironmentVariables(target).Cast<DictionaryEntry>().Select(entry => (string)entry.Key);

    /// <summary>The user scope is read too, so a key added after sign-in works without signing out.</summary>
    private static ApiKey? FromVariable(string name)
    {
        if (name.Length == 0) return null;
        var value = Environment.GetEnvironmentVariable(name);
        var resolved = string.IsNullOrWhiteSpace(value)
            ? Environment.GetEnvironmentVariable(name, EnvironmentVariableTarget.User)
            : value;
        return string.IsNullOrWhiteSpace(resolved) ? null : new ApiKey(resolved.Trim(), $"environment variable {name}");
    }

    private static ApiKey? FromEnvFiles() => EnvFile.Candidates
        .Select(path => EnvFile.Value(DefaultVariable, path) is { } value ? new ApiKey(value, path) : null)
        .FirstOrDefault(key => key is not null);
}

/// <summary>The pasted key, encrypted for the current Windows user.</summary>
public static class SecretStore
{
    private static readonly string FilePath = Path.Combine(AppSettings.Folder, "gemini-api-key.bin");

    public static void Save(string value)
    {
        if (value.Length == 0)
        {
            File.Delete(FilePath);
            return;
        }
        Directory.CreateDirectory(AppSettings.Folder);
        File.WriteAllBytes(FilePath, ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser));
    }

    public static string? Load()
    {
        if (!File.Exists(FilePath)) return null;
        try
        {
            return Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(FilePath), null, DataProtectionScope.CurrentUser));
        }
        catch (CryptographicException)
        {
            return null;
        }
    }
}
