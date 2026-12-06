#pragma once

// Portable MCP stdio session. No Win32 headers. The tray app never calls this.
// Responses are Content-Length frames. Requests may use that framing or one JSON
// object per line. Tool text is a schema v1 envelope from the CLI encoder.

#include "cli_contract.h"
#include "json_write.h"
#include "version.h"

#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

namespace memtree {

struct McpTool {
    std::string name;
    std::string description;
    json::Value input_schema;
};

struct McpServer {
    std::string version = MEMTREE_VERSION_STRING;
    std::vector<McpTool> tools;
    /// Called only after a published tool's arguments bind. Returns the CLI envelope.
    std::function<std::string(const ParsedCli&)> call;
    std::function<std::int64_t()> now_unix_s;
};

std::vector<McpTool> mcp_windows_tools();

class McpSession {
public:
    explicit McpSession(McpServer server);

    std::string consume(std::string_view bytes);
    std::string finish();

private:
    McpServer server_;
    std::string pending_;
    bool stopped_ = false;

    std::string drain(bool at_eof);
};

}  // namespace memtree
