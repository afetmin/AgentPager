using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace AgentPager.Core;

public sealed record AntigravityToolCall(
    [property: JsonPropertyName("id")] string? Id = null,
    [property: JsonPropertyName("name")] string? Name = null,
    [property: JsonPropertyName("args")] JsonElement? Args = null);

/// <summary>
/// Antigravity 通过 stdin 传给 Hook 的载荷（protojson camelCase）。
/// 仅解码 AgentPager 需要的子集，其余字段忽略以保持向前兼容。
/// </summary>
public sealed record AntigravityHookPayload(
    [property: JsonPropertyName("conversationId")] string ConversationID,
    [property: JsonPropertyName("hookEventName")] string HookEventName,
    [property: JsonPropertyName("cwd")] string? Cwd = null,
    [property: JsonPropertyName("workspacePaths")] List<string>? WorkspacePaths = null,
    [property: JsonPropertyName("transcriptPath")] string? TranscriptPath = null,
    [property: JsonPropertyName("artifactDirectoryPath")] string? ArtifactDirectoryPath = null,
    [property: JsonPropertyName("modelName")] string? ModelName = null,
    [property: JsonPropertyName("lastUserInput")] string? LastUserInput = null,
    [property: JsonPropertyName("toolCall")] AntigravityToolCall? ToolCall = null,
    [property: JsonPropertyName("stepIdx")] int? StepIdx = null,
    [property: JsonPropertyName("invocationNum")] int? InvocationNum = null,
    [property: JsonPropertyName("initialNumSteps")] int? InitialNumSteps = null,
    [property: JsonPropertyName("executionNum")] int? ExecutionNum = null,
    [property: JsonPropertyName("terminationReason")] string? TerminationReason = null,
    [property: JsonPropertyName("error")] string? Error = null,
    [property: JsonPropertyName("fullyIdle")] bool? FullyIdle = null,
    [property: JsonPropertyName("continuationActive")] bool? ContinuationActive = null)
{
    [JsonIgnore]
    public string ProjectName
    {
        get
        {
            var candidate = !string.IsNullOrWhiteSpace(Cwd)
                ? Cwd
                : WorkspacePaths?.FirstOrDefault(path => !string.IsNullOrWhiteSpace(path));
            if (string.IsNullOrWhiteSpace(candidate)) return "Antigravity";
            var trimmed = candidate.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            return Path.GetFileName(trimmed) is { Length: > 0 } name ? name : "Antigravity";
        }
    }
}

/// <summary>
/// 生成 Antigravity 期望的 Hook stdout JSON 响应。
/// PreToolUse 必须返回 decision=allow 才放行（且不绕过 Antigravity 内置权限策略）；
/// 其余事件返回空 JSON 对象即可正常放行。
/// </summary>
public static class AntigravityHookOutput
{
    private static readonly byte[] AllowToolBytes = Encoding.UTF8.GetBytes("{\"decision\":\"allow\"}\n");
    private static readonly byte[] EmptyObjectBytes = Encoding.UTF8.GetBytes("{}\n");

    public static byte[] DefaultResponse(string? eventName) =>
        string.Equals(eventName, "PreToolUse", StringComparison.Ordinal)
            ? AllowToolBytes
            : EmptyObjectBytes;
}

/// <summary>
/// 写入 ~/.gemini/config/hooks.json 的 Antigravity Hook 安装器。
/// 顶层仅管理 "agentpager" 键，保留用户既有命名 Hook，并在改写前自动备份。
/// </summary>
public sealed class AntigravityHookConfiguration(string? configDir = null)
{
    public const string ManagedHookKey = "agentpager";
    public const int DefaultTimeout = 10;

    private static readonly (string Name, bool Grouped)[] Events =
    [
        ("SessionStart", false),
        ("PreInvocation", false),
        ("PreToolUse", true),
        ("PostToolUse", true),
        ("PostInvocation", false),
        ("Stop", false),
    ];

    private readonly string _hooksPath = Path.Combine(
        configDir ?? AntigravityConfigDirectory.Home,
        "hooks.json");

    public string HooksPath => _hooksPath;

    public bool IsInstalled()
    {
        if (!File.Exists(_hooksPath)) return false;
        try
        {
            var root = JsonNode.Parse(File.ReadAllText(_hooksPath)) as JsonObject;
            var spec = root?[ManagedHookKey] as JsonObject;
            if (spec is null) return false;
            if (spec["enabled"] is JsonValue enabledVal && enabledVal.TryGetValue<bool>(out var enabled) && !enabled)
                return false;

            return Events.All(ev =>
            {
                if (spec[ev.Name] is not JsonArray array) return false;
                if (ev.Grouped)
                {
                    return array.Any(group =>
                        group is JsonObject groupObj &&
                        groupObj["hooks"] is JsonArray handlers &&
                        handlers.Any(handler => IsManagedHandler(handler as JsonObject)));
                }
                return array.Any(handler => IsManagedHandler(handler as JsonObject));
            });
        }
        catch { return false; }
    }

    /// <summary>Hook 调用命令："<bridgePath>" --hook --source antigravity。</summary>
    public static string HookCommand(string executablePath) =>
        $"\"{executablePath}\" --hook --source antigravity";

    public HookConfigurationChange Install(string executablePath) =>
        Mutate(root =>
        {
            var command = HookCommand(executablePath);
            var spec = new JsonObject();
            foreach (var ev in Events)
            {
                var handler = new JsonObject
                {
                    ["type"] = "command",
                    ["command"] = command,
                    ["timeout"] = DefaultTimeout,
                };
                if (ev.Grouped)
                {
                    var group = new JsonObject
                    {
                        ["matcher"] = "*",
                        ["hooks"] = new JsonArray(handler),
                    };
                    spec[ev.Name] = new JsonArray(group);
                }
                else
                {
                    spec[ev.Name] = new JsonArray(handler);
                }
            }
            root[ManagedHookKey] = spec;
            return root;
        });

    public HookConfigurationChange Uninstall() =>
        Mutate(root =>
        {
            root.Remove(ManagedHookKey);
            return root;
        }, deleteWhenEmpty: true);

    private HookConfigurationChange Mutate(Func<JsonObject, JsonObject> mutation, bool deleteWhenEmpty = false)
    {
        var original = File.Exists(_hooksPath) ? File.ReadAllText(_hooksPath) : null;
        JsonObject root;
        try { root = original is null ? [] : JsonNode.Parse(original)?.AsObject() ?? []; }
        catch (Exception error) { throw new InvalidDataException("Antigravity hooks.json 不是有效的 JSON。", error); }

        var result = mutation(root);
        var output = result.Count == 0 && deleteWhenEmpty
            ? null
            : result.ToJsonString(new JsonSerializerOptions { WriteIndented = true });
        if (Normalize(original) == Normalize(output)) return new(false);

        Directory.CreateDirectory(Path.GetDirectoryName(_hooksPath)!);
        var backup = original is null ? null : Backup(original);
        if (output is null) File.Delete(_hooksPath);
        else File.WriteAllText(_hooksPath, output + Environment.NewLine);
        return new(true, backup);
    }

    private string Backup(string contents)
    {
        var stem = $"{_hooksPath}.agentpager-antigravity-backup-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}";
        var path = stem;
        for (var index = 1; File.Exists(path); index++) path = $"{stem}-{index}";
        File.WriteAllText(path, contents);
        return path;
    }

    private static string? Normalize(string? value) => value?.Replace("\r\n", "\n").Trim();

    private static bool IsManagedHandler(JsonObject? handler)
    {
        var command = handler?["command"]?.GetValue<string>();
        return command is not null
            && command.Contains("AgentPagerBridge", StringComparison.OrdinalIgnoreCase)
            && command.Contains("--source antigravity", StringComparison.OrdinalIgnoreCase);
    }
}

public static class AntigravityConfigDirectory
{
    public static string Home =>
        Environment.GetEnvironmentVariable("ANTIGRAVITY_CONFIG_DIR") is { Length: > 0 } configured
            ? configured
            : Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                ".gemini",
                "config");
}
