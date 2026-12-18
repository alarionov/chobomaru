// Data files compiled into the core (cmake/embed.cmake). Their sha256 values make up the spec hash.
#pragma once

#include <cstddef>
#include <string_view>
#include <utility>
#include <vector>

extern const unsigned char chobo_embed_ucd_txt[];
extern const std::size_t chobo_embed_ucd_txt_len;
extern const unsigned char chobo_embed_dates_spec_json[];
extern const std::size_t chobo_embed_dates_spec_json_len;
extern const unsigned char chobo_embed_checks_spec_json[];
extern const std::size_t chobo_embed_checks_spec_json_len;
extern const unsigned char chobo_embed_llm_requests_json[];
extern const std::size_t chobo_embed_llm_requests_json_len;
extern const unsigned char chobo_embed_llm_household_chat_json[];
extern const std::size_t chobo_embed_llm_household_chat_json_len;
extern const unsigned char chobo_embed_store_import_aliases_json[];
extern const std::size_t chobo_embed_store_import_aliases_json_len;

namespace chobo::embedded {

// (name, JSON text) of every data/classifiers/<name>.json, sorted by name (generated registry)
const std::vector<std::pair<std::string_view, std::string_view>>& classifiers();

inline std::string_view ucd_txt() {
    return {reinterpret_cast<const char*>(chobo_embed_ucd_txt), chobo_embed_ucd_txt_len};
}
inline std::string_view dates_spec_json() {
    return {reinterpret_cast<const char*>(chobo_embed_dates_spec_json), chobo_embed_dates_spec_json_len};
}

inline std::string_view checks_spec_json() {
    return {reinterpret_cast<const char*>(chobo_embed_checks_spec_json), chobo_embed_checks_spec_json_len};
}

inline std::string_view llm_requests_json() {
    return {reinterpret_cast<const char*>(chobo_embed_llm_requests_json), chobo_embed_llm_requests_json_len};
}
inline std::string_view llm_household_chat_json() {
    return {reinterpret_cast<const char*>(chobo_embed_llm_household_chat_json), chobo_embed_llm_household_chat_json_len};
}
inline std::string_view store_import_aliases_json() {
    return {reinterpret_cast<const char*>(chobo_embed_store_import_aliases_json), chobo_embed_store_import_aliases_json_len};
}

}  // namespace chobo::embedded
