#include "mcp.h"

#include <ctime>
#include <limits>
#include <utility>

namespace memtree {
namespace {

constexpr int kParseError = -32700;
constexpr int kInvalidRequest = -32600;
constexpr int kMethodNotFound = -32601;
constexpr int kInvalidParams = -32602;
constexpr size_t kMaxBody = 8'000'000;
constexpr size_t kMaxHeader = 65'536;

const char* kProtocols[] = {"2024-11-05", "2025-03-26", "2025-06-18"};
constexpr const char* kLatestProtocol = "2025-06-18";
constexpr const char* kInstructions =
    "Tool results are memtree schema v1 JSON envelopes in one text content item. "
    "Read ok first. On find, diff, leak, and spike, read coverage before concluding. "
    "leak is a candidate list, not a diagnosis. count 0 means all. "
    "This process exits when stdin closes. It does not start the menu bar or tray app.";

struct Json {
    enum class Type { Null, Bool, Number, String, Array, Object };
    Type type = Type::Null;
    bool bool_value = false;
    std::string text;
    std::vector<Json> array;
    std::vector<std::pair<std::string, Json>> object;

    const Json* field(std::string_view key) const {
        if (type != Type::Object) {
            return nullptr;
        }
        for (const auto& item : object) {
            if (item.first == key) {
                return &item.second;
            }
        }
        return nullptr;
    }

    bool has(std::string_view key) const {
        return field(key) != nullptr;
    }
};

struct Cursor {
    std::string_view in;
    size_t index = 0;
    bool failed = false;

    bool eof() const {
        return index >= in.size();
    }
    char peek() const {
        return eof() ? '\0' : in[index];
    }
    char get() {
        return eof() ? '\0' : in[index++];
    }
};

void skip_ws(Cursor& cursor) {
    while (!cursor.eof()) {
        const char character = cursor.peek();
        if (character != ' ' && character != '\t' && character != '\n' && character != '\r') {
            break;
        }
        cursor.get();
    }
}

void fail(Cursor& cursor) {
    cursor.failed = true;
}

bool parse_value(Cursor& cursor, Json& out);

void append_utf8(std::string& out, unsigned code) {
    if (code <= 0x7f) {
        out.push_back(static_cast<char>(code));
    } else if (code <= 0x7ff) {
        out.push_back(static_cast<char>(0xc0 | (code >> 6)));
        out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
    } else if (code <= 0xffff) {
        out.push_back(static_cast<char>(0xe0 | (code >> 12)));
        out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3f)));
        out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
    } else {
        out.push_back(static_cast<char>(0xf0 | (code >> 18)));
        out.push_back(static_cast<char>(0x80 | ((code >> 12) & 0x3f)));
        out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3f)));
        out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
    }
}

int hex_value(char character) {
    if (character >= '0' && character <= '9') {
        return character - '0';
    }
    if (character >= 'a' && character <= 'f') {
        return character - 'a' + 10;
    }
    if (character >= 'A' && character <= 'F') {
        return character - 'A' + 10;
    }
    return -1;
}

bool parse_hex4(Cursor& cursor, unsigned& code) {
    code = 0;
    for (int step = 0; step < 4; ++step) {
        if (cursor.eof()) {
            return false;
        }
        const int digit = hex_value(cursor.get());
        if (digit < 0) {
            return false;
        }
        code = (code << 4) | static_cast<unsigned>(digit);
    }
    return true;
}

bool parse_string(Cursor& cursor, std::string& text) {
    if (cursor.get() != '"') {
        return false;
    }
    text.clear();
    while (!cursor.eof()) {
        const char character = cursor.get();
        if (character == '"') {
            return true;
        }
        if (static_cast<unsigned char>(character) < 0x20) {
            return false;
        }
        if (character != '\\') {
            text.push_back(character);
            continue;
        }
        if (cursor.eof()) {
            return false;
        }
        const char escaped = cursor.get();
        switch (escaped) {
        case '"':
        case '\\':
        case '/':
            text.push_back(escaped);
            break;
        case 'b':
            text.push_back('\b');
            break;
        case 'f':
            text.push_back('\f');
            break;
        case 'n':
            text.push_back('\n');
            break;
        case 'r':
            text.push_back('\r');
            break;
        case 't':
            text.push_back('\t');
            break;
        case 'u': {
            unsigned code = 0;
            if (!parse_hex4(cursor, code)) {
                return false;
            }
            if (code >= 0xD800 && code <= 0xDBFF) {
                if (cursor.get() != '\\' || cursor.get() != 'u') {
                    return false;
                }
                unsigned low = 0;
                if (!parse_hex4(cursor, low) || low < 0xDC00 || low > 0xDFFF) {
                    return false;
                }
                code = 0x10000 + (((code - 0xD800) << 10) | (low - 0xDC00));
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
                return false;
            }
            append_utf8(text, code);
            break;
        }
        default:
            return false;
        }
    }
    return false;
}

bool parse_number(Cursor& cursor, std::string& text) {
    const size_t start = cursor.index;
    if (cursor.peek() == '-') {
        cursor.get();
    }
    if (cursor.eof() || cursor.peek() < '0' || cursor.peek() > '9') {
        return false;
    }
    if (cursor.peek() == '0') {
        cursor.get();
    } else {
        while (!cursor.eof() && cursor.peek() >= '0' && cursor.peek() <= '9') {
            cursor.get();
        }
    }
    if (cursor.peek() == '.') {
        cursor.get();
        if (cursor.eof() || cursor.peek() < '0' || cursor.peek() > '9') {
            return false;
        }
        while (!cursor.eof() && cursor.peek() >= '0' && cursor.peek() <= '9') {
            cursor.get();
        }
    }
    if (cursor.peek() == 'e' || cursor.peek() == 'E') {
        cursor.get();
        if (cursor.peek() == '+' || cursor.peek() == '-') {
            cursor.get();
        }
        if (cursor.eof() || cursor.peek() < '0' || cursor.peek() > '9') {
            return false;
        }
        while (!cursor.eof() && cursor.peek() >= '0' && cursor.peek() <= '9') {
            cursor.get();
        }
    }
    text.assign(cursor.in.substr(start, cursor.index - start));
    return true;
}

bool parse_value(Cursor& cursor, Json& out) {
    skip_ws(cursor);
    if (cursor.eof()) {
        fail(cursor);
        return false;
    }
    const char character = cursor.peek();
    if (character == '"') {
        out.type = Json::Type::String;
        if (!parse_string(cursor, out.text)) {
            fail(cursor);
            return false;
        }
        return true;
    }
    if (character == '{') {
        cursor.get();
        out.type = Json::Type::Object;
        skip_ws(cursor);
        if (cursor.peek() == '}') {
            cursor.get();
            return true;
        }
        while (!cursor.failed) {
            Json key;
            if (!parse_value(cursor, key) || key.type != Json::Type::String) {
                fail(cursor);
                return false;
            }
            skip_ws(cursor);
            if (cursor.get() != ':') {
                fail(cursor);
                return false;
            }
            Json value;
            if (!parse_value(cursor, value)) {
                return false;
            }
            out.object.emplace_back(std::move(key.text), std::move(value));
            skip_ws(cursor);
            const char separator = cursor.get();
            if (separator == '}') {
                return true;
            }
            if (separator != ',') {
                fail(cursor);
                return false;
            }
        }
        return false;
    }
    if (character == '[') {
        cursor.get();
        out.type = Json::Type::Array;
        skip_ws(cursor);
        if (cursor.peek() == ']') {
            cursor.get();
            return true;
        }
        while (!cursor.failed) {
            Json value;
            if (!parse_value(cursor, value)) {
                return false;
            }
            out.array.push_back(std::move(value));
            skip_ws(cursor);
            const char separator = cursor.get();
            if (separator == ']') {
                return true;
            }
            if (separator != ',') {
                fail(cursor);
                return false;
            }
        }
        return false;
    }
    if (character == 't' && cursor.in.substr(cursor.index, 4) == "true") {
        cursor.index += 4;
        out.type = Json::Type::Bool;
        out.bool_value = true;
        return true;
    }
    if (character == 'f' && cursor.in.substr(cursor.index, 5) == "false") {
        cursor.index += 5;
        out.type = Json::Type::Bool;
        out.bool_value = false;
        return true;
    }
    if (character == 'n' && cursor.in.substr(cursor.index, 4) == "null") {
        cursor.index += 4;
        out.type = Json::Type::Null;
        return true;
    }
    if (character == '-' || (character >= '0' && character <= '9')) {
        out.type = Json::Type::Number;
        if (!parse_number(cursor, out.text)) {
            fail(cursor);
            return false;
        }
        return true;
    }
    fail(cursor);
    return false;
}

bool parse_json(std::string_view text, Json& out) {
    Cursor cursor;
    cursor.in = text;
    if (!parse_value(cursor, out) || cursor.failed) {
        return false;
    }
    skip_ws(cursor);
    return cursor.eof();
}

std::string frame(std::string_view json) {
    return "Content-Length: " + std::to_string(json.size()) + "\r\n\r\n" + std::string(json);
}

json::Value id_value(const Json& id) {
    if (id.type == Json::Type::Null) {
        return json::Value::nul();
    }
    if (id.type == Json::Type::String) {
        return json::Value::string(id.text);
    }
    if (id.type == Json::Type::Number && !id.text.empty() && id.text.find_first_not_of("0123456789") == std::string::npos) {
        try {
            return json::Value::integer(std::stoll(id.text));
        } catch (...) {
            return json::Value::nul();
        }
    }
    if (id.type == Json::Type::Number && id.text.size() > 1 && id.text[0] == '-'
        && id.text.find_first_not_of("0123456789", 1) == std::string::npos) {
        try {
            return json::Value::integer(std::stoll(id.text));
        } catch (...) {
            return json::Value::nul();
        }
    }
    return json::Value::nul();
}

bool id_ok(const Json& id) {
    if (id.type == Json::Type::Null || id.type == Json::Type::String) {
        return true;
    }
    if (id.type != Json::Type::Number) {
        return false;
    }
    const std::string& text = id.text;
    if (text.empty()) {
        return false;
    }
    const size_t start = text[0] == '-' ? 1 : 0;
    return start < text.size() && text.find_first_not_of("0123456789", start) == std::string::npos;
}

std::string error_json(const Json* id, int code, const std::string& message) {
    return json::Value::object({
               {"error", json::Value::object({
                              {"code", json::Value::integer(code)},
                              {"message", json::Value::string(message)},
                          })},
               {"id", id == nullptr ? json::Value::nul() : id_value(*id)},
               {"jsonrpc", json::Value::string("2.0")},
           })
        .dump();
}

std::string result_json(const Json& id, json::Value result) {
    return json::Value::object({
               {"id", id_value(id)},
               {"jsonrpc", json::Value::string("2.0")},
               {"result", std::move(result)},
           })
        .dump();
}

std::string negotiate(const Json& params) {
    const Json* version = params.field("protocolVersion");
    if (version != nullptr && version->type == Json::Type::String) {
        for (const char* supported : kProtocols) {
            if (version->text == supported) {
                return supported;
            }
        }
    }
    return kLatestProtocol;
}

json::Value string_enum(std::vector<std::string> values, std::string description) {
    std::vector<json::Value> items;
    items.reserve(values.size());
    for (std::string& value : values) {
        items.push_back(json::Value::string(std::move(value)));
    }
    return json::Value::object({
        {"description", json::Value::string(std::move(description))},
        {"enum", json::Value::array(std::move(items))},
        {"type", json::Value::string("string")},
    });
}

json::Value count_property(const char* description) {
    return json::Value::object({
        {"description", json::Value::string(description)},
        {"minimum", json::Value::integer(0)},
        {"type", json::Value::string("integer")},
    });
}

json::Value since_property(const char* description) {
    return json::Value::object({
        {"description", json::Value::string(description)},
        {"type", json::Value::string("string")},
    });
}

json::Value schema(std::vector<std::pair<std::string, json::Value>> properties, std::vector<std::string> required) {
    std::vector<json::Value> required_items;
    for (std::string& name : required) {
        required_items.push_back(json::Value::string(std::move(name)));
    }
    std::vector<std::pair<std::string, json::Value>> fields = {
        {"additionalProperties", json::Value::boolean(false)},
        {"properties", json::Value::object(std::move(properties))},
        {"type", json::Value::string("object")},
    };
    if (!required_items.empty()) {
        fields.emplace_back("required", json::Value::array(std::move(required_items)));
    }
    return json::Value::object(std::move(fields));
}

McpTool tool(std::string name, std::string description, json::Value input_schema) {
    return McpTool{std::move(name), std::move(description), std::move(input_schema)};
}

constexpr const char* kEnvelope = "The text content is the schema v1 CLI envelope.";

std::int64_t clock(const McpServer& server) {
    if (server.now_unix_s) {
        return server.now_unix_s();
    }
    return static_cast<std::int64_t>(std::time(nullptr));
}

bool envelope_ok(std::string_view text) {
    Json root;
    if (!parse_json(text, root)) {
        return false;
    }
    const Json* ok = root.field("ok");
    return ok != nullptr && ok->type == Json::Type::Bool && ok->bool_value;
}

json::Value tool_result(std::string text) {
    const bool is_error = !envelope_ok(text);
    return json::Value::object({
        {"content", json::Value::array({json::Value::object({
                         {"text", json::Value::string(std::move(text))},
                         {"type", json::Value::string("text")},
                     })})},
        {"isError", json::Value::boolean(is_error)},
    });
}

std::optional<int> whole_number(const Json& value) {
    if (value.type != Json::Type::Number || value.text.empty()) {
        return std::nullopt;
    }
    if (value.text.find_first_not_of("0123456789") != std::string::npos) {
        return std::nullopt;
    }
    try {
        const long long parsed = std::stoll(value.text);
        if (parsed < 0 || parsed > static_cast<long long>(std::numeric_limits<int>::max())) {
            return std::nullopt;
        }
        return static_cast<int>(parsed);
    } catch (...) {
        return std::nullopt;
    }
}

struct Bind {
    bool unavailable = false;
    std::string usage;
    ParsedCli cli;
};

std::string unknown_arguments(const Json& arguments, std::initializer_list<const char*> allowed) {
    std::vector<std::string> extra;
    for (const auto& field : arguments.object) {
        bool known = false;
        for (const char* name : allowed) {
            if (field.first == name) {
                known = true;
                break;
            }
        }
        if (!known) {
            extra.push_back(field.first);
        }
    }
    if (extra.empty()) {
        return {};
    }
    std::string message = "Unknown tool argument: ";
    for (size_t index = 0; index < extra.size(); ++index) {
        if (index != 0) {
            message += ", ";
        }
        message += extra[index];
    }
    message += ".";
    return message;
}

bool optional_count(const Json& arguments, ParsedCli& cli, std::string& usage) {
    const Json* value = arguments.field("count");
    if (value == nullptr) {
        return true;
    }
    const auto parsed = whole_number(*value);
    if (!parsed) {
        usage = "count must be a whole number of 0 or more.";
        return false;
    }
    cli.count = *parsed;
    return true;
}

bool optional_since(const Json& arguments, ParsedCli& cli, std::int64_t now, std::string& usage) {
    const Json* value = arguments.field("since");
    if (value == nullptr) {
        return true;
    }
    if (value->type != Json::Type::String) {
        usage = "since must be a string.";
        return false;
    }
    const auto parsed = parse_since(value->text, now);
    if (!parsed) {
        usage = "Invalid since: " + value->text + ". Use an ISO 8601 time, or a duration like 30m, 1h, or 7d.";
        return false;
    }
    cli.since_unix_s = *parsed;
    return true;
}

bool optional_sort(const Json& arguments, ParsedCli& cli, std::string& usage) {
    const Json* value = arguments.field("sort");
    if (value == nullptr) {
        return true;
    }
    if (value->type != Json::Type::String || (value->text != "memory" && value->text != "cpu")) {
        usage = "sort must be \"memory\" or \"cpu\".";
        return false;
    }
    cli.mode_set = true;
    cli.cpu = value->text == "cpu";
    return true;
}

bool optional_members(const Json& arguments, ParsedCli& cli, std::string& usage) {
    const Json* value = arguments.field("include_members");
    if (value == nullptr) {
        return true;
    }
    if (value->type != Json::Type::Bool) {
        usage = "include_members must be a boolean.";
        return false;
    }
    cli.include_members = value->bool_value;
    return true;
}

bool required_text(const Json& arguments, const char* key, const char* missing, std::string& text, std::string& usage) {
    const Json* value = arguments.field(key);
    if (value == nullptr || value->type != Json::Type::String) {
        usage = value == nullptr ? missing : std::string(key) + " must be a string.";
        return false;
    }
    bool blank = true;
    for (char character : value->text) {
        if (character != ' ' && character != '\t' && character != '\n' && character != '\r') {
            blank = false;
            break;
        }
    }
    if (blank) {
        usage = missing;
        return false;
    }
    text = value->text;
    return true;
}

Bind bind_tool(const McpServer& server, const std::string& name, const Json& arguments) {
    Bind bound;
    bool known = false;
    for (const McpTool& item : server.tools) {
        if (item.name == name) {
            known = true;
            break;
        }
    }
    if (!known) {
        bound.unavailable = true;
        return bound;
    }
    const std::int64_t now = clock(server);
    ParsedCli cli;
    cli.json = true;
    std::string usage;
    auto fail = [&](std::string message) {
        bound.usage = std::move(message);
        return bound;
    };
    if (name == "status") {
        usage = unknown_arguments(arguments, {});
        cli.command = CliCommand::Status;
    } else if (name == "top") {
        usage = unknown_arguments(arguments, {"sort", "count", "include_members"});
        cli.command = CliCommand::Top;
        if (usage.empty() && !optional_sort(arguments, cli, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
        if (usage.empty() && !optional_members(arguments, cli, usage)) {
        }
    } else if (name == "history") {
        usage = unknown_arguments(arguments, {"bucket", "since", "count"});
        cli.command = CliCommand::History;
        const Json* bucket = arguments.field("bucket");
        if (usage.empty() && (bucket == nullptr || bucket->type != Json::Type::String || (bucket->text != "1m" && bucket->text != "5m"))) {
            usage = "history requires bucket \"1m\" or \"5m\".";
        }
        if (usage.empty()) {
            cli.history_bucket_set = true;
            cli.five_minute = bucket->text == "5m";
        }
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
    } else if (name == "find") {
        usage = unknown_arguments(arguments, {"query", "count", "sort", "since"});
        cli.command = CliCommand::Find;
        if (usage.empty() && !required_text(arguments, "query", "find requires query.", cli.query, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
        if (usage.empty() && !optional_sort(arguments, cli, usage)) {
        }
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
    } else if (name == "pressure") {
        usage = unknown_arguments(arguments, {"since"});
        cli.command = CliCommand::Pressure;
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
    } else if (name == "diff") {
        usage = unknown_arguments(arguments, {"since", "count", "sort"});
        cli.command = CliCommand::Diff;
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
        if (usage.empty() && !optional_sort(arguments, cli, usage)) {
        }
    } else if (name == "leak") {
        usage = unknown_arguments(arguments, {"since", "count"});
        cli.command = CliCommand::Leak;
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
    } else if (name == "spike") {
        usage = unknown_arguments(arguments, {"since", "count"});
        cli.command = CliCommand::Spike;
        if (usage.empty() && !optional_since(arguments, cli, now, usage)) {
        }
        if (usage.empty() && !optional_count(arguments, cli, usage)) {
        }
    } else {
        bound.unavailable = true;
        return bound;
    }
    if (!usage.empty()) {
        return fail(std::move(usage));
    }
    cli.json_command = command_name(cli.command);
    bound.cli = std::move(cli);
    return bound;
}

std::string call_tool(const McpServer& server, const Json& params) {
    const std::int64_t now = clock(server);
    const Json* name_value = params.field("name");
    if (name_value == nullptr || name_value->type != Json::Type::String || name_value->text.empty()) {
        return failure_json("unknown", kErrorUsage, "tools/call requires a tool name.", server.version, now);
    }
    const std::string& name = name_value->text;
    Json empty;
    empty.type = Json::Type::Object;
    const Json* arguments = &empty;
    if (const Json* provided = params.field("arguments"); provided != nullptr && provided->type != Json::Type::Null) {
        if (provided->type != Json::Type::Object) {
            return failure_json(name, kErrorUsage, "Tool arguments must be an object.", server.version, now);
        }
        arguments = provided;
    }
    const Bind bound = bind_tool(server, name, *arguments);
    if (bound.unavailable) {
        return failure_json(name, kErrorUnavailable, name + " is not available on this platform.", server.version, now);
    }
    if (!bound.usage.empty()) {
        return failure_json(name, kErrorUsage, bound.usage, server.version, now);
    }
    if (!server.call) {
        return failure_json(name, kErrorInternal, "The tool handler is missing.", server.version, now);
    }
    return server.call(bound.cli);
}

std::optional<std::string> dispatch(const McpServer& server, std::string_view body) {
    Json root;
    if (!parse_json(body, root)) {
        return error_json(nullptr, kParseError, "Parse error");
    }
    if (root.type != Json::Type::Object) {
        return error_json(nullptr, kInvalidRequest, "Invalid request");
    }
    const Json* id = root.field("id");
    const bool has_id = id != nullptr;
    if (has_id && !id_ok(*id)) {
        return error_json(nullptr, kInvalidRequest, "Invalid request");
    }
    const Json* version = root.field("jsonrpc");
    if (version == nullptr || version->type != Json::Type::String || version->text != "2.0") {
        return error_json(has_id ? id : nullptr, kInvalidRequest, "Invalid request");
    }
    const Json* method_value = root.field("method");
    if (method_value == nullptr || method_value->type != Json::Type::String) {
        if (!has_id) {
            return std::nullopt;
        }
        return error_json(id, kInvalidRequest, "Invalid request");
    }
    if (!has_id) {
        return std::nullopt;
    }
    if (const Json* params = root.field("params"); params != nullptr && params->type != Json::Type::Object && params->type != Json::Type::Null) {
        return error_json(id, kInvalidParams, "Invalid params");
    }
    const Json* params = root.field("params");
    Json empty;
    empty.type = Json::Type::Object;
    const Json& object = params != nullptr && params->type == Json::Type::Object ? *params : empty;
    const std::string& method = method_value->text;
    if (method == "initialize") {
        return result_json(
            *id,
            json::Value::object({
                {"capabilities", json::Value::object({{"tools", json::Value::object({{"listChanged", json::Value::boolean(false)}})}})},
                {"instructions", json::Value::string(kInstructions)},
                {"protocolVersion", json::Value::string(negotiate(object))},
                {"serverInfo", json::Value::object({
                                   {"name", json::Value::string("memtree")},
                                   {"version", json::Value::string(server.version)},
                               })},
            }));
    }
    if (method == "ping") {
        return result_json(*id, json::Value::object({}));
    }
    if (method == "tools/list") {
        std::vector<json::Value> tools;
        tools.reserve(server.tools.size());
        for (const McpTool& item : server.tools) {
            tools.push_back(json::Value::object({
                {"description", json::Value::string(item.description)},
                {"inputSchema", item.input_schema},
                {"name", json::Value::string(item.name)},
            }));
        }
        return result_json(*id, json::Value::object({{"tools", json::Value::array(std::move(tools))}}));
    }
    if (method == "tools/call") {
        return result_json(*id, tool_result(call_tool(server, object)));
    }
    return error_json(id, kMethodNotFound, "Method not found");
}

enum class TakeKind { NeedMore, Message, Malformed };

struct Taken {
    TakeKind kind = TakeKind::NeedMore;
    std::string body;
};

void skip_pending_space(std::string& pending) {
    size_t index = 0;
    if (pending.size() >= 3 && static_cast<unsigned char>(pending[0]) == 0xef
        && static_cast<unsigned char>(pending[1]) == 0xbb && static_cast<unsigned char>(pending[2]) == 0xbf) {
        index = 3;
    }
    while (index < pending.size()) {
        const char character = pending[index];
        if (character != ' ' && character != '\t' && character != '\n' && character != '\r') {
            break;
        }
        ++index;
    }
    if (index > 0) {
        pending.erase(0, index);
    }
}

size_t newline_outside_string(std::string_view text) {
    bool in_string = false;
    bool escaped = false;
    for (size_t index = 0; index < text.size(); ++index) {
        const char character = text[index];
        if (in_string) {
            if (escaped) {
                escaped = false;
                continue;
            }
            if (character == '\\') {
                escaped = true;
                continue;
            }
            if (character == '"') {
                in_string = false;
            }
            continue;
        }
        if (character == '"') {
            in_string = true;
            continue;
        }
        if (character == '\n') {
            return index;
        }
    }
    return std::string::npos;
}

std::optional<size_t> header_length(std::string_view headers) {
    std::optional<size_t> found;
    size_t start = 0;
    while (start <= headers.size()) {
        const size_t end = headers.find('\n', start);
        const size_t line_end = end == std::string::npos ? headers.size() : end;
        std::string_view line = headers.substr(start, line_end - start);
        if (!line.empty() && line.back() == '\r') {
            line.remove_suffix(1);
        }
        if (!line.empty()) {
            const size_t colon = line.find(':');
            if (colon == std::string_view::npos) {
                return std::nullopt;
            }
            std::string name(line.substr(0, colon));
            for (char& character : name) {
                if (character >= 'A' && character <= 'Z') {
                    character = static_cast<char>(character - 'A' + 'a');
                }
            }
            while (!name.empty() && (name.back() == ' ' || name.back() == '\t')) {
                name.pop_back();
            }
            size_t value_start = colon + 1;
            while (value_start < line.size() && (line[value_start] == ' ' || line[value_start] == '\t')) {
                ++value_start;
            }
            if (name == "content-length") {
                if (found) {
                    return std::nullopt;
                }
                size_t value = 0;
                if (value_start >= line.size()) {
                    return std::nullopt;
                }
                for (size_t index = value_start; index < line.size(); ++index) {
                    const char character = line[index];
                    if (character < '0' || character > '9') {
                        return std::nullopt;
                    }
                    const unsigned digit = static_cast<unsigned>(character - '0');
                    if (value > (std::numeric_limits<size_t>::max() - digit) / 10) {
                        return kMaxBody + 1;
                    }
                    value = value * 10 + digit;
                }
                found = value;
            }
        }
        if (end == std::string::npos) {
            break;
        }
        start = end + 1;
    }
    return found;
}

Taken take_message(std::string& pending, bool at_eof, bool& stopped) {
    skip_pending_space(pending);
    if (pending.empty()) {
        return {};
    }
    if (pending[0] == '{') {
        const size_t newline = newline_outside_string(pending);
        if (newline == std::string::npos) {
            if (at_eof || pending.size() > kMaxBody) {
                pending.clear();
                return {TakeKind::Malformed, {}};
            }
            return {};
        }
        std::string body = pending.substr(0, newline);
        pending.erase(0, newline + 1);
        if (!body.empty() && body.back() == '\r') {
            body.pop_back();
        }
        if (body.empty()) {
            return take_message(pending, at_eof, stopped);
        }
        return {TakeKind::Message, std::move(body)};
    }
    const size_t crlf = pending.find("\r\n\r\n");
    const size_t lf = pending.find("\n\n");
    size_t separator = std::string::npos;
    size_t width = 0;
    if (crlf != std::string::npos && (lf == std::string::npos || crlf <= lf)) {
        separator = crlf;
        width = 4;
    } else if (lf != std::string::npos) {
        separator = lf;
        width = 2;
    }
    if (separator == std::string::npos) {
        if (at_eof || pending.size() > kMaxHeader) {
            pending.clear();
            return {TakeKind::Malformed, {}};
        }
        return {};
    }
    const auto length = header_length(std::string_view(pending).substr(0, separator));
    if (!length) {
        pending.erase(0, separator + width);
        return {TakeKind::Malformed, {}};
    }
    if (*length > kMaxBody) {
        pending.clear();
        stopped = true;
        return {TakeKind::Malformed, {}};
    }
    const size_t body_start = separator + width;
    if (pending.size() < body_start + *length) {
        if (at_eof) {
            pending.clear();
            return {TakeKind::Malformed, {}};
        }
        return {};
    }
    std::string body = pending.substr(body_start, *length);
    pending.erase(0, body_start + *length);
    return {TakeKind::Message, std::move(body)};
}

std::string respond(const McpServer& server, std::string_view body) {
    const auto message = dispatch(server, body);
    if (!message) {
        return {};
    }
    return frame(*message);
}

}  // namespace

std::vector<McpTool> mcp_windows_tools() {
    return {
        tool(
            "status",
            std::string("Current host memory and CPU. Windows reports commit charge instead of pressure and swap. Read ok before the numbers. ") + kEnvelope,
            schema({}, {})),
        tool(
            "top",
            std::string("Groups using the most memory or CPU. sort is memory (default) or cpu. count defaults to 20 and adds an Other row. count 0 lists every group and omits Other. include_members defaults to false. ") + kEnvelope,
            schema(
                {
                    {"count", count_property("Default 20. 0 means every group and no Other row.")},
                    {"include_members", json::Value::object({{"description", json::Value::string("Default false.")}, {"type", json::Value::string("boolean")}})},
                    {"sort", string_enum({"memory", "cpu"}, "Default memory.")},
                },
                {})),
        tool(
            "history",
            std::string("Host memory samples. bucket is required: 1m or 5m. count defaults to 60 after since. count 0 is the whole window. since is an ISO 8601 time or a duration such as 1h. ") + kEnvelope,
            schema(
                {
                    {"bucket", string_enum({"1m", "5m"}, "Required.")},
                    {"count", count_property("Default 60. 0 means the whole window.")},
                    {"since", since_property("Applied before count. Omit for no time cutoff.")},
                },
                {"bucket"})),
        tool(
            "find",
            std::string("Current matches for a name or PID, plus a group trend when the series has that id. query is required. count defaults to 20. sort defaults to memory. since defaults to 1h. Read coverage and trendAvailable before treating a short series as a trend. ") + kEnvelope,
            schema(
                {
                    {"count", count_property("Default 20. 0 means every match.")},
                    {"query", json::Value::object({{"description", json::Value::string("Name or PID.")}, {"type", json::Value::string("string")}})},
                    {"since", since_property("Default 1h.")},
                    {"sort", string_enum({"memory", "cpu"}, "Default memory.")},
                },
                {"query"})),
        tool(
            "pressure",
            std::string("Unused memory and commit headroom. Windows has no pressure level. since is optional and adds peaks from host history. ") + kEnvelope,
            schema({{"since", since_property("Omit for the current reading only.")}}, {})),
        tool(
            "diff",
            std::string("Change from the first group sample in the window to the last. since defaults to 1h. count defaults to 20. sort defaults to memory. A missing start is appeared, not a rise from zero. Read coverage before judging a short series. ") + kEnvelope,
            schema(
                {
                    {"count", count_property("Default 20. 0 means every group in the window.")},
                    {"since", since_property("Default 1h.")},
                    {"sort", string_enum({"memory", "cpu"}, "Default memory.")},
                },
                {})),
        tool(
            "leak",
            std::string("Candidate groups whose memory rose steadily. This is a candidate list, not a diagnosis. since defaults to 24h. count defaults to 10. Read coverage before concluding a leak. A jump in one interval is left for spike. ") + kEnvelope,
            schema(
                {
                    {"count", count_property("Default 10. 0 means every candidate.")},
                    {"since", since_property("Default 24h.")},
                },
                {})),
        tool(
            "spike",
            std::string("Host memory or CPU jumps, and the groups that moved with them. since defaults to 24h. count defaults to 10. unexplainedBytes is the host jump the recorded groups do not explain. Read coverage before naming a cause. ") + kEnvelope,
            schema(
                {
                    {"count", count_property("Default 10. 0 means every event.")},
                    {"since", since_property("Default 24h.")},
                },
                {})),
    };
}

McpSession::McpSession(McpServer server)
    : server_(std::move(server)) {}

std::string McpSession::consume(std::string_view bytes) {
    if (stopped_) {
        return {};
    }
    pending_.append(bytes);
    return drain(false);
}

std::string McpSession::finish() {
    if (stopped_) {
        return {};
    }
    return drain(true);
}

std::string McpSession::drain(bool at_eof) {
    std::string output;
    while (!stopped_) {
        const Taken taken = take_message(pending_, at_eof, stopped_);
        if (taken.kind == TakeKind::NeedMore) {
            return output;
        }
        if (taken.kind == TakeKind::Malformed) {
            output += frame(error_json(nullptr, kParseError, "Parse error"));
            continue;
        }
        output += respond(server_, taken.body);
    }
    return output;
}

}  // namespace memtree
