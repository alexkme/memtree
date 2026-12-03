#include "json_write.h"

#include <algorithm>
#include <cmath>
#include <cstdio>

namespace memtree::json {
namespace {

void append_escaped(std::string& out, const std::string& text) {
    out.push_back('"');
    for (unsigned char character : text) {
        switch (character) {
        case '"':
            out += "\\\"";
            break;
        case '\\':
            out += "\\\\";
            break;
        case '\b':
            out += "\\b";
            break;
        case '\f':
            out += "\\f";
            break;
        case '\n':
            out += "\\n";
            break;
        case '\r':
            out += "\\r";
            break;
        case '\t':
            out += "\\t";
            break;
        default:
            if (character < 0x20) {
                char buffer[8];
                std::snprintf(buffer, sizeof(buffer), "\\u%04x", character);
                out += buffer;
            } else {
                out.push_back(static_cast<char>(character));
            }
            break;
        }
    }
    out.push_back('"');
}

std::string format_decimal(double value) {
    if (!std::isfinite(value)) {
        return "0.0";
    }
    const long long scaled = std::llround(value * 10.0);
    const bool negative = scaled < 0;
    unsigned long long magnitude = 0;
    if (negative) {
        magnitude = static_cast<unsigned long long>(-(scaled + 1)) + 1ULL;
    } else {
        magnitude = static_cast<unsigned long long>(scaled);
    }
    const unsigned long long whole = magnitude / 10ULL;
    const unsigned digit = static_cast<unsigned>(magnitude % 10ULL);
    std::string out = negative ? "-" : "";
    out += std::to_string(whole);
    out.push_back('.');
    out.push_back(static_cast<char>('0' + digit));
    return out;
}

}  // namespace

Value Value::nul() {
    return Value{};
}

Value Value::boolean(bool value) {
    Value out;
    out.kind_ = Kind::Bool;
    out.bool_ = value;
    return out;
}

Value Value::integer(long long value) {
    Value out;
    out.kind_ = Kind::Number;
    out.text_ = std::to_string(value);
    return out;
}

Value Value::uinteger(unsigned long long value) {
    Value out;
    out.kind_ = Kind::Number;
    out.text_ = std::to_string(value);
    return out;
}

Value Value::decimal(double value) {
    Value out;
    out.kind_ = Kind::Number;
    out.text_ = format_decimal(value);
    return out;
}

Value Value::fixed(double value, int places) {
    if (places < 0) {
        places = 0;
    }
    if (places > 8) {
        places = 8;
    }
    if (!std::isfinite(value)) {
        value = 0;
    }
    double scale = 1;
    for (int index = 0; index < places; ++index) {
        scale *= 10;
    }
    const long long scaled = std::llround(value * scale);
    const bool negative = scaled < 0;
    unsigned long long magnitude = 0;
    if (negative) {
        magnitude = static_cast<unsigned long long>(-(scaled + 1)) + 1ULL;
    } else {
        magnitude = static_cast<unsigned long long>(scaled);
    }
    unsigned long long divisor = 1;
    for (int index = 0; index < places; ++index) {
        divisor *= 10ULL;
    }
    const unsigned long long whole = places == 0 ? magnitude : magnitude / divisor;
    std::string text = negative ? "-" : "";
    text += std::to_string(whole);
    if (places > 0) {
        text.push_back('.');
        auto fraction = std::to_string(magnitude % divisor);
        text.append(static_cast<std::size_t>(places) - fraction.size(), '0');
        text += fraction;
    }
    Value out;
    out.kind_ = Kind::Number;
    out.text_ = std::move(text);
    return out;
}

Value Value::string(std::string value) {
    Value out;
    out.kind_ = Kind::String;
    out.text_ = std::move(value);
    return out;
}

Value Value::array(std::vector<Value> values) {
    Value out;
    out.kind_ = Kind::Array;
    out.array_ = std::move(values);
    return out;
}

Value Value::object(std::vector<std::pair<std::string, Value>> fields) {
    std::sort(fields.begin(), fields.end(), [](const auto& left, const auto& right) {
        return left.first < right.first;
    });
    Value out;
    out.kind_ = Kind::Object;
    out.object_ = std::move(fields);
    return out;
}

std::optional<std::string> Value::object_string(std::string_view key) const {
    if (kind_ != Kind::Object) {
        return std::nullopt;
    }
    for (const auto& field : object_) {
        if (field.first == key && field.second.kind_ == Kind::String) {
            return field.second.text_;
        }
    }
    return std::nullopt;
}

void Value::set_object_field(std::string key, Value value) {
    if (kind_ != Kind::Object) {
        return;
    }
    for (auto& field : object_) {
        if (field.first == key) {
            field.second = std::move(value);
            return;
        }
    }
    object_.emplace_back(std::move(key), std::move(value));
    std::sort(object_.begin(), object_.end(), [](const auto& left, const auto& right) {
        return left.first < right.first;
    });
}

std::string Value::dump() const {
    switch (kind_) {
    case Kind::Null:
        return "null";
    case Kind::Bool:
        return bool_ ? "true" : "false";
    case Kind::Number:
        return text_;
    case Kind::String: {
        std::string out;
        append_escaped(out, text_);
        return out;
    }
    case Kind::Array: {
        std::string out = "[";
        for (size_t index = 0; index < array_.size(); ++index) {
            if (index != 0) {
                out.push_back(',');
            }
            out += array_[index].dump();
        }
        out.push_back(']');
        return out;
    }
    case Kind::Object: {
        std::string out = "{";
        for (size_t index = 0; index < object_.size(); ++index) {
            if (index != 0) {
                out.push_back(',');
            }
            append_escaped(out, object_[index].first);
            out.push_back(':');
            out += object_[index].second.dump();
        }
        out.push_back('}');
        return out;
    }
    }
    return "null";
}

}  // namespace memtree::json
