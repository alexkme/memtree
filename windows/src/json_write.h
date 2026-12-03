#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace memtree::json {

// Compact JSON with object keys sorted lexicographically, matching the macOS encoder.
class Value {
public:
    static Value nul();
    static Value boolean(bool value);
    static Value integer(long long value);
    static Value uinteger(unsigned long long value);
    static Value decimal(double value);
    // Fixed decimal places, half away from zero. `1` with two places is `1.00`.
    static Value fixed(double value, int places);
    static Value string(std::string value);
    static Value array(std::vector<Value> values);
    static Value object(std::vector<std::pair<std::string, Value>> fields);

    std::optional<std::string> object_string(std::string_view key) const;
    void set_object_field(std::string key, Value value);

    std::string dump() const;

private:
    enum class Kind { Null, Bool, Number, String, Array, Object };

    Value() = default;

    Kind kind_ = Kind::Null;
    bool bool_ = false;
    std::string text_;
    std::vector<Value> array_;
    std::vector<std::pair<std::string, Value>> object_;
};

}  // namespace memtree::json
