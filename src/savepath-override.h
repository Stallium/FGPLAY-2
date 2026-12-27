/*
 * Explicit save-root override validation shared by Config and its standalone
 * regression probe. Keep this header dependency-free so the contract can be
 * tested without starting the runtime or touching a user's save directory.
 */

#ifndef SAVEPATH_OVERRIDE_H
#define SAVEPATH_OVERRIDE_H

#include <cctype>
#include <string>

namespace mkxp_config {

struct SaveRootOverride {
    bool present;
    bool valid;
    std::string normalized;
    std::string error;
};

inline SaveRootOverride resolveSaveRootOverride(const char *value)
{
    if (!value)
        return {false, false, std::string(), std::string()};

    std::string normalized(value);
    if (normalized.empty()) {
        return {
            true,
            false,
            std::string(),
            "MKXPZ_SAVE_ROOT is defined but empty"
        };
    }

    for (size_t i = 0; i < normalized.size(); ++i) {
        if (normalized[i] == '\\')
            normalized[i] = '/';
    }

#if defined(_WIN32) || defined(__WIN32__)
    const bool driveAbsolute = normalized.size() >= 3 &&
        std::isalpha(static_cast<unsigned char>(normalized[0])) &&
        normalized[1] == ':' && normalized[2] == '/';
    const bool uncAbsolute = normalized.size() >= 3 &&
        normalized[0] == '/' && normalized[1] == '/' && normalized[2] != '/';
    const bool absolute = driveAbsolute || uncAbsolute;
#else
    const bool absolute = normalized[0] == '/';
#endif

    if (!absolute) {
        return {
            true,
            false,
            std::string(),
            "MKXPZ_SAVE_ROOT must be an absolute path"
        };
    }

    while (normalized.size() > 1 && normalized[normalized.size() - 1] == '/')
        normalized.erase(normalized.size() - 1);

    return {true, true, normalized, std::string()};
}

} // namespace mkxp_config

#endif // SAVEPATH_OVERRIDE_H
