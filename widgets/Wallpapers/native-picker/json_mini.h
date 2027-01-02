#pragma once

#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <map>
#include <string>
#include <vector>

namespace json {

struct Value {
    enum class Type { Null, Bool, Number, String, Array, Object };
    Type type = Type::Null;
    bool b = false;
    double n = 0.0;
    std::string s;
    std::vector<Value> a;
    std::map<std::string, Value> o;

    static Value makeNull() { return Value{}; }
    static Value makeBool(bool v) { Value r; r.type = Type::Bool; r.b = v; return r; }
    static Value makeNumber(double v) { Value r; r.type = Type::Number; r.n = v; return r; }
    static Value makeInt(int64_t v) { Value r; r.type = Type::Number; r.n = static_cast<double>(v); return r; }
    static Value makeString(std::string v) { Value r; r.type = Type::String; r.s = std::move(v); return r; }
    static Value makeArray() { Value r; r.type = Type::Array; return r; }
    static Value makeObject() { Value r; r.type = Type::Object; return r; }

    bool isNull() const { return type == Type::Null; }
    bool isBool() const { return type == Type::Bool; }
    bool isNumber() const { return type == Type::Number; }
    bool isString() const { return type == Type::String; }
    bool isArray() const { return type == Type::Array; }
    bool isObject() const { return type == Type::Object; }

    const Value* get(const std::string& k) const {
        if (type != Type::Object) return nullptr;
        auto it = o.find(k);
        return it == o.end() ? nullptr : &it->second;
    }

    std::string str(const std::string& k, const std::string& def = "") const {
        const Value* v = get(k);
        if (!v) return def;
        if (v->type == Type::String) return v->s;
        return def;
    }

    double num(const std::string& k, double def = 0.0) const {
        const Value* v = get(k);
        if (!v) return def;
        if (v->type == Type::Number) return v->n;
        return def;
    }

    int64_t i64(const std::string& k, int64_t def = 0) const {
        const Value* v = get(k);
        if (!v) return def;
        if (v->type == Type::Number) return static_cast<int64_t>(std::llround(v->n));
        return def;
    }

    int i32(const std::string& k, int def = 0) const {
        return static_cast<int>(i64(k, def));
    }

    bool boolean(const std::string& k, bool def = false) const {
        const Value* v = get(k);
        if (!v) return def;
        if (v->type == Type::Bool) return v->b;
        if (v->type == Type::Number) return v->n != 0.0;
        return def;
    }
};

class Parser {
public:
    explicit Parser(const std::string& src) : src_(src), pos_(0) {}

    bool parse(Value& out) {
        skipWs();
        if (!parseValue(out)) return false;
        skipWs();
        return true;
    }

private:
    const std::string& src_;
    size_t pos_;

    void skipWs() {
        while (pos_ < src_.size()) {
            unsigned char c = static_cast<unsigned char>(src_[pos_]);
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') ++pos_;
            else break;
        }
    }

    bool consume(char c) {
        skipWs();
        if (pos_ < src_.size() && src_[pos_] == c) { ++pos_; return true; }
        return false;
    }

    bool parseValue(Value& out) {
        skipWs();
        if (pos_ >= src_.size()) return false;
        char c = src_[pos_];
        if (c == '{') return parseObject(out);
        if (c == '[') return parseArray(out);
        if (c == '"') {
            std::string s;
            if (!parseString(s)) return false;
            out = Value::makeString(std::move(s));
            return true;
        }
        if (c == 't' && src_.compare(pos_, 4, "true") == 0) { pos_ += 4; out = Value::makeBool(true); return true; }
        if (c == 'f' && src_.compare(pos_, 5, "false") == 0) { pos_ += 5; out = Value::makeBool(false); return true; }
        if (c == 'n' && src_.compare(pos_, 4, "null") == 0) { pos_ += 4; out = Value::makeNull(); return true; }
        if (c == '-' || (c >= '0' && c <= '9')) return parseNumber(out);
        return false;
    }

    static void appendUtf8(std::string& dst, uint32_t cp) {
        if (cp <= 0x7F) {
            dst.push_back(static_cast<char>(cp));
        } else if (cp <= 0x7FF) {
            dst.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp <= 0xFFFF) {
            dst.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp <= 0x10FFFF) {
            dst.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }

    bool parseHex4(uint32_t& out) {
        if (pos_ + 4 > src_.size()) return false;
        uint32_t v = 0;
        for (int i = 0; i < 4; ++i) {
            char c = src_[pos_++];
            v <<= 4;
            if (c >= '0' && c <= '9') v |= static_cast<uint32_t>(c - '0');
            else if (c >= 'a' && c <= 'f') v |= static_cast<uint32_t>(10 + c - 'a');
            else if (c >= 'A' && c <= 'F') v |= static_cast<uint32_t>(10 + c - 'A');
            else return false;
        }
        out = v;
        return true;
    }

    bool parseString(std::string& out) {
        if (pos_ >= src_.size() || src_[pos_] != '"') return false;
        ++pos_;
        out.clear();
        while (pos_ < src_.size()) {
            char c = src_[pos_++];
            if (c == '"') return true;
            if (c == '\\') {
                if (pos_ >= src_.size()) return false;
                char e = src_[pos_++];
                switch (e) {
                    case '"': out.push_back('"'); break;
                    case '\\': out.push_back('\\'); break;
                    case '/': out.push_back('/'); break;
                    case 'b': out.push_back('\b'); break;
                    case 'f': out.push_back('\f'); break;
                    case 'n': out.push_back('\n'); break;
                    case 'r': out.push_back('\r'); break;
                    case 't': out.push_back('\t'); break;
                    case 'u': {
                        uint32_t cp = 0;
                        if (!parseHex4(cp)) return false;
                        if (cp >= 0xD800 && cp <= 0xDBFF && pos_ + 6 <= src_.size() && src_[pos_] == '\\' && src_[pos_ + 1] == 'u') {
                            pos_ += 2;
                            uint32_t lo = 0;
                            if (!parseHex4(lo)) return false;
                            if (lo >= 0xDC00 && lo <= 0xDFFF) {
                                cp = 0x10000 + (((cp - 0xD800) << 10) | (lo - 0xDC00));
                            }
                        }
                        appendUtf8(out, cp);
                        break;
                    }
                    default: out.push_back(e); break;
                }
            } else {
                out.push_back(c);
            }
        }
        return false;
    }

    bool parseNumber(Value& out) {
        size_t start = pos_;
        if (src_[pos_] == '-') ++pos_;
        while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') ++pos_;
        if (pos_ < src_.size() && src_[pos_] == '.') {
            ++pos_;
            while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') ++pos_;
        }
        if (pos_ < src_.size() && (src_[pos_] == 'e' || src_[pos_] == 'E')) {
            ++pos_;
            if (pos_ < src_.size() && (src_[pos_] == '+' || src_[pos_] == '-')) ++pos_;
            while (pos_ < src_.size() && src_[pos_] >= '0' && src_[pos_] <= '9') ++pos_;
        }
        try {
            double v = std::stod(src_.substr(start, pos_ - start));
            out = Value::makeNumber(v);
            return true;
        } catch (...) {
            return false;
        }
    }

    bool parseArray(Value& out) {
        ++pos_; // '['
        out = Value::makeArray();
        skipWs();
        if (pos_ < src_.size() && src_[pos_] == ']') { ++pos_; return true; }
        while (pos_ < src_.size()) {
            Value elem;
            if (!parseValue(elem)) return false;
            out.a.push_back(std::move(elem));
            skipWs();
            if (pos_ < src_.size() && src_[pos_] == ',') { ++pos_; continue; }
            if (pos_ < src_.size() && src_[pos_] == ']') { ++pos_; return true; }
            return false;
        }
        return false;
    }

    bool parseObject(Value& out) {
        ++pos_; // '{'
        out = Value::makeObject();
        skipWs();
        if (pos_ < src_.size() && src_[pos_] == '}') { ++pos_; return true; }
        while (pos_ < src_.size()) {
            skipWs();
            std::string key;
            if (!parseString(key)) return false;
            if (!consume(':')) return false;
            Value val;
            if (!parseValue(val)) return false;
            out.o[std::move(key)] = std::move(val);
            skipWs();
            if (pos_ < src_.size() && src_[pos_] == ',') { ++pos_; continue; }
            if (pos_ < src_.size() && src_[pos_] == '}') { ++pos_; return true; }
            return false;
        }
        return false;
    }
};

inline bool parse(const std::string& src, Value& out) {
    Parser p(src);
    return p.parse(out);
}

inline void escapeString(std::string& dst, const std::string& s) {
    dst.push_back('"');
    for (unsigned char c : s) {
        switch (c) {
            case '"': dst += "\\\""; break;
            case '\\': dst += "\\\\"; break;
            case '\b': dst += "\\b"; break;
            case '\f': dst += "\\f"; break;
            case '\n': dst += "\\n"; break;
            case '\r': dst += "\\r"; break;
            case '\t': dst += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
                    dst += buf;
                } else {
                    dst.push_back(static_cast<char>(c));
                }
                break;
        }
    }
    dst.push_back('"');
}

inline void stringifyInto(std::string& dst, const Value& v) {
    switch (v.type) {
        case Value::Type::Null:
            dst += "null";
            break;
        case Value::Type::Bool:
            dst += (v.b ? "true" : "false");
            break;
        case Value::Type::Number: {
            if (!std::isfinite(v.n)) {
                dst += "0";
            } else {
                double r = std::round(v.n);
                if (std::fabs(v.n - r) < 1e-9 && std::fabs(r) < 9e15) {
                    dst += std::to_string(static_cast<int64_t>(r));
                } else {
                    char buf[64];
                    std::snprintf(buf, sizeof(buf), "%.6g", v.n);
                    dst += buf;
                }
            }
            break;
        }
        case Value::Type::String:
            escapeString(dst, v.s);
            break;
        case Value::Type::Array:
            dst.push_back('[');
            for (size_t i = 0; i < v.a.size(); ++i) {
                if (i > 0) dst.push_back(',');
                stringifyInto(dst, v.a[i]);
            }
            dst.push_back(']');
            break;
        case Value::Type::Object: {
            dst.push_back('{');
            bool first = true;
            for (const auto& kv : v.o) {
                if (!first) dst.push_back(',');
                first = false;
                escapeString(dst, kv.first);
                dst.push_back(':');
                stringifyInto(dst, kv.second);
            }
            dst.push_back('}');
            break;
        }
    }
}

inline std::string stringify(const Value& v) {
    std::string out;
    out.reserve(256);
    stringifyInto(out, v);
    return out;
}

} // namespace json
