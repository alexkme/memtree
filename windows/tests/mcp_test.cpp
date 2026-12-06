#include "cli_contract.h"
#include "mcp.h"
#include "version.h"

#include <iostream>
#include <string>
#include <vector>

namespace {

int g_failed = 0;
constexpr std::int64_t kNow = 1'764'470'661;

void expect(bool condition, const std::string& name) {
    if (!condition) {
        std::cerr << "FAIL " << name << "\n";
        ++g_failed;
    }
}

std::string frame(const std::string& json) {
    return "Content-Length: " + std::to_string(json.size()) + "\r\n\r\n" + json;
}

std::vector<std::string> frames(std::string data) {
    std::vector<std::string> bodies;
    size_t index = 0;
    while (index < data.size()) {
        while (index < data.size() && (data[index] == ' ' || data[index] == '\t' || data[index] == '\n' || data[index] == '\r')) {
            ++index;
        }
        if (index >= data.size()) {
            break;
        }
        const std::string header = "Content-Length:";
        if (data.compare(index, header.size(), header) != 0) {
            std::cerr << "FAIL response is not framed\n";
            ++g_failed;
            break;
        }
        index += header.size();
        while (index < data.size() && data[index] == ' ') {
            ++index;
        }
        size_t length = 0;
        int digits = 0;
        while (index < data.size() && data[index] >= '0' && data[index] <= '9') {
            length = length * 10 + static_cast<size_t>(data[index] - '0');
            ++index;
            ++digits;
        }
        if (digits == 0 || data.compare(index, 4, "\r\n\r\n") != 0) {
            std::cerr << "FAIL bad response header\n";
            ++g_failed;
            break;
        }
        index += 4;
        if (index + length > data.size()) {
            std::cerr << "FAIL short response body\n";
            ++g_failed;
            break;
        }
        bodies.push_back(data.substr(index, length));
        index += length;
    }
    return bodies;
}

memtree::McpServer server(memtree::ParsedCli* last, int* calls) {
    memtree::McpServer host;
    host.version = MEMTREE_VERSION_STRING;
    host.tools = memtree::mcp_windows_tools();
    host.now_unix_s = [] { return kNow; };
    host.call = [last, calls](const memtree::ParsedCli& cli) {
        if (calls != nullptr) {
            ++*calls;
        }
        if (last != nullptr) {
            *last = cli;
        }
        return memtree::success_json(
            memtree::command_name(cli.command),
            memtree::json::Value::object({{"echo", memtree::json::Value::string(cli.query.empty() ? "ok" : cli.query)}}),
            MEMTREE_VERSION_STRING,
            kNow);
    };
    return host;
}

void test_round_trip() {
    int calls = 0;
    memtree::ParsedCli last;
    memtree::McpSession session(server(&last, &calls));
    const std::string payload = frame(
                                   R"({"id":1,"jsonrpc":"2.0","method":"initialize","params":{"protocolVersion":"2024-11-05"}})")
        + frame(R"({"jsonrpc":"2.0","method":"notifications/initialized"})")
        + frame(R"({"id":2,"jsonrpc":"2.0","method":"tools/list"})")
        + frame(R"({"id":3,"jsonrpc":"2.0","method":"tools/call","params":{"name":"status","arguments":{}}})");
    const auto responses = frames(session.consume(payload));
    expect(responses.size() == 3, "initialize, list, call");
    if (responses.size() == 3) {
        expect(responses[0].find("\"protocolVersion\":\"2024-11-05\"") != std::string::npos, "echo protocol");
        expect(responses[0].find("\"name\":\"memtree\"") != std::string::npos, "server name");
        const std::string version_field = std::string("\"version\":\"") + MEMTREE_VERSION_STRING + "\"";
        expect(responses[0].find(version_field) != std::string::npos, "server version");
        expect(responses[0].find("\"tools\"") != std::string::npos, "capabilities.tools");
        expect(responses[0].find("\"resources\"") == std::string::npos, "no resources");
        expect(responses[1].find("\"name\":\"status\"") != std::string::npos, "lists status");
        expect(responses[1].find("\"name\":\"group\"") == std::string::npos, "omits group");
        expect(responses[1].find("\"name\":\"tree\"") == std::string::npos, "omits tree");
        expect(responses[1].find("\"name\":\"start\"") == std::string::npos, "omits start");
        expect(responses[1].find("candidate") != std::string::npos && responses[1].find("coverage") != std::string::npos, "leak description");
        expect(responses[2].find("\"isError\":false") != std::string::npos, "status isError false");
        expect(responses[2].find("\\\"ok\\\":true") != std::string::npos, "status envelope");
        expect(calls == 1 && last.command == memtree::CliCommand::Status && last.json, "status dispatched");
    }
    const auto negotiated = frames(session.consume(frame(
        R"({"id":"x","jsonrpc":"2.0","method":"initialize","params":{"protocolVersion":"1999-01-01"}})")));
    expect(!negotiated.empty() && negotiated[0].find("\"protocolVersion\":\"2025-06-18\"") != std::string::npos, "negotiate protocol");
    expect(!negotiated.empty() && negotiated[0].find("\"id\":\"x\"") != std::string::npos, "string id");
}

void test_dispatch_and_framing() {
    int calls = 0;
    memtree::ParsedCli last;
    memtree::McpSession session(server(&last, &calls));

    const auto missing = frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"group","arguments":{"name":"Cursor"}}})")));
    expect(calls == 0, "group does not dispatch");
    expect(!missing.empty() && missing[0].find("\"isError\":true") != std::string::npos, "group isError");
    expect(!missing.empty() && missing[0].find("\\\"code\\\":\\\"unavailable\\\"") != std::string::npos, "group unavailable");

    const auto tree = frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"tree"}})")));
    expect(!tree.empty() && tree[0].find("\\\"code\\\":\\\"unavailable\\\"") != std::string::npos, "tree unavailable");

    const auto usage = frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"history","arguments":{}}})")));
    expect(calls == 0, "bad history does not dispatch");
    expect(!usage.empty() && usage[0].find("\\\"code\\\":\\\"usage\\\"") != std::string::npos, "history usage");

    const auto history = frames(session.consume(frame(
        R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"history","arguments":{"bucket":"5m","count":0,"since":"1h"}}})")));
    expect(calls == 1, "history dispatched");
    expect(last.command == memtree::CliCommand::History && last.five_minute && last.history_bucket_set, "history bucket");
    expect(last.count && *last.count == 0, "history count 0");
    expect(last.since_unix_s && *last.since_unix_s == kNow - 3600, "history since 1h");
    expect(!history.empty() && history[0].find("\"isError\":false") != std::string::npos, "history result");

    calls = 0;
    frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"top","arguments":{}}})")));
    expect(calls == 1 && last.command == memtree::CliCommand::Top && !last.count && !last.cpu, "top defaults stay unset");
    expect(memtree::resolved_count(last) == 20, "top count default");

    frames(session.consume(frame(
        R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"top","arguments":{"sort":"cpu","count":0,"include_members":true}}})")));
    expect(last.cpu && last.count && *last.count == 0 && last.include_members, "top flags");

    frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"diff","arguments":{}}})")));
    expect(last.command == memtree::CliCommand::Diff && !last.count && !last.since_unix_s, "diff defaults stay unset");
    expect(memtree::resolved_count(last) == 20, "diff count default");
    expect(memtree::resolved_since(last.command, last.since_unix_s, kNow) == kNow - 3600, "diff since default");

    frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"leak","arguments":{}}})")));
    expect(memtree::resolved_count(last) == 10, "leak count default");
    expect(memtree::resolved_since(last.command, last.since_unix_s, kNow) == kNow - 86400, "leak since default");

    frames(session.consume(frame(R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"spike","arguments":{"count":4,"since":"6h"}}})")));
    expect(last.command == memtree::CliCommand::Spike && last.count && *last.count == 4, "spike count");
    expect(last.since_unix_s && *last.since_unix_s == kNow - 6 * 3600, "spike since");

    frames(session.consume(frame(
        R"({"id":1,"jsonrpc":"2.0","method":"tools/call","params":{"name":"find","arguments":{"query":"Cursor"}}})")));
    expect(last.command == memtree::CliCommand::Find && last.query == "Cursor" && !last.count && !last.since_unix_s, "find defaults");
    expect(memtree::resolved_count(last) == 20, "find count default");

    const auto unknown = frames(session.consume(frame(R"({"id":7,"jsonrpc":"2.0","method":"resources/list"})")));
    expect(!unknown.empty() && unknown[0].find("\"code\":-32601") != std::string::npos, "unknown method");

    const auto bad = frames(session.consume("Content-Length: 4\r\n\r\nnope"));
    expect(!bad.empty() && bad[0].find("\"code\":-32700") != std::string::npos, "malformed json");

    const auto ping = frames(session.consume("{\"id\":4,\"jsonrpc\":\"2.0\",\"method\":\"ping\"}\n"));
    expect(!ping.empty() && ping[0].find("\"result\":{}") != std::string::npos, "ndjson ping");

    const auto quiet = frames(session.consume(
        "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n"
        "{\"id\":5,\"jsonrpc\":\"2.0\",\"method\":\"ping\"}\n"));
    expect(quiet.size() == 1 && quiet[0].find("\"id\":5") != std::string::npos, "notification has no response");

    const std::string split = frame(R"({"id":6,"jsonrpc":"2.0","method":"ping"})");
    expect(frames(session.consume(split.substr(0, 8))).empty(), "partial frame waits");
    const auto rest = frames(session.consume(split.substr(8)));
    expect(rest.size() == 1 && rest[0].find("\"id\":6") != std::string::npos, "rest of frame");

    const auto parsed = memtree::parse_cli({"mcp"}, kNow);
    expect(parsed.command == memtree::CliCommand::Mcp, "mcp parses");
    expect(!memtree::command_launches_app(parsed.command), "mcp does not launch the app");
    expect(std::string(memtree::cli_help_text()).find("memtree mcp") != std::string::npos, "help mentions mcp");
    const auto extra = memtree::parse_cli({"mcp", "extra"}, kNow);
    expect(extra.command == memtree::CliCommand::Error, "mcp rejects extra arguments");
}

}  // namespace

int main() {
    test_round_trip();
    test_dispatch_and_framing();
    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "mcp_test ok\n";
    return 0;
}
