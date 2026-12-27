#ifndef MKXP_RUNTIME_CONFIGURATION_ATTESTATION_H
#define MKXP_RUNTIME_CONFIGURATION_ATTESTATION_H

#include "config.h"
#include "util/json5pp.hpp"

#include <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <dirent.h>
#include <fstream>
#include <iomanip>
#include <limits>
#include <locale>
#include <set>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <utility>
#include <vector>

#include <limits.h>

struct RuntimeConfigurationAttestationContext {
    std::string gameRoot;
    std::string saveRoot;
    std::string runtimeRoot;
    std::string bundleRoot;
    int displayRefreshRate;
    double displayScalingFactor;
    int selectedRubyVariant;
    int verticalAlignment;
    bool postloadEnabled;
    bool useInGameKeyboard;
    int networkPolicy;
    std::string certifiedProfileIdentifier;
    std::string audioOutputLimiter;
    std::string audioEffectResampler;
    std::string audioDiagnostics;
    std::string actualEngineVersion;
    std::string presentedEngineVersion;
    std::string bindingSourceRevision;
    std::string bindingSourceFingerprint;
    std::string bindingCapabilities;
    std::string hostCapabilities;
    std::string angleVersion;
    std::string metalDeviceName;
    std::string gameContentFingerprint;
    int initialRuntimeTimeScaleMillis;
};

struct RuntimeConfigurationAttestationDocument {
    std::string canonicalRepresentation;
    bool certificationEligible;
};

namespace RuntimeConfigurationAttestation {

static const std::uint32_t schemaVersion = 1;
static const char *const gameContentFingerprintAlgorithm =
    "rpgmr-game-content-v2";
static const std::size_t maximumDirectoryEntries = 100000;

inline std::string canonicalNumber(double value)
{
    if (!std::isfinite(value))
        return value < 0 ? "-infinity" : "infinity";

    std::ostringstream stream;
    stream.imbue(std::locale::classic());
    stream << std::setprecision(std::numeric_limits<double>::max_digits10)
           << value;
    return stream.str();
}

inline bool isLowercaseSHA256(const std::string &value)
{
    if (value.size() != 64)
        return false;
    for (std::size_t index = 0; index < value.size(); ++index) {
        if (!((value[index] >= '0' && value[index] <= '9') ||
              (value[index] >= 'a' && value[index] <= 'f')))
            return false;
    }
    return true;
}

inline std::string hexDigest(
    const unsigned char *bytes,
    std::size_t length
) {
    static const char digits[] = "0123456789abcdef";
    std::string result(length * 2, '0');
    for (std::size_t index = 0; index < length; ++index) {
        result[index * 2] = digits[(bytes[index] >> 4) & 0x0f];
        result[index * 2 + 1] = digits[bytes[index] & 0x0f];
    }
    return result;
}

inline std::string sha256String(const std::string &value)
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(
        value.data(),
        static_cast<CC_LONG>(value.size()),
        digest);
    return hexDigest(digest, sizeof(digest));
}

inline bool sha256File(
    const std::string &path,
    std::string &digest
) {
    std::ifstream input(path.c_str(), std::ios::in | std::ios::binary);
    if (!input)
        return false;

    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    char buffer[64 * 1024];
    while (input) {
        input.read(buffer, sizeof(buffer));
        const std::streamsize count = input.gcount();
        if (count > 0) {
            CC_SHA256_Update(
                &context,
                buffer,
                static_cast<CC_LONG>(count));
        }
    }
    if (!input.eof())
        return false;

    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(bytes, &context);
    digest = hexDigest(bytes, sizeof(bytes));
    return true;
}

inline std::string normalizeSlashes(std::string path)
{
    std::replace(path.begin(), path.end(), '\\', '/');
    while (path.size() > 1 && path[path.size() - 1] == '/')
        path.erase(path.size() - 1);
    return path;
}

inline bool isAbsolutePath(const std::string &path)
{
    return !path.empty() &&
        (path[0] == '/' ||
         (path.size() >= 3 &&
          std::isalpha(static_cast<unsigned char>(path[0])) &&
          path[1] == ':' && (path[2] == '/' || path[2] == '\\')) ||
         (path.size() >= 2 &&
          ((path[0] == '\\' && path[1] == '\\') ||
           (path[0] == '/' && path[1] == '/'))));
}

inline std::string resolvedPathIfPossible(const std::string &path)
{
    if (path.empty())
        return path;

    char resolved[PATH_MAX];
    if (::realpath(path.c_str(), resolved))
        return normalizeSlashes(std::string(resolved));
    return normalizeSlashes(path);
}

inline bool pathHasRoot(
    const std::string &path,
    const std::string &root
) {
    return !root.empty() &&
        (path == root ||
         (path.size() > root.size() &&
          path.compare(0, root.size(), root) == 0 &&
          path[root.size()] == '/'));
}

inline std::string relativeSuffix(
    const std::string &path,
    const std::string &root
) {
    if (path == root)
        return std::string();
    return path.substr(root.size() + 1);
}

inline bool relativePathEscapesRoot(const std::string &path)
{
    std::string normalized = normalizeSlashes(path);
    std::size_t start = 0;
    int depth = 0;
    while (start <= normalized.size()) {
        const std::size_t end = normalized.find('/', start);
        const std::string component = normalized.substr(
            start,
            end == std::string::npos
                ? std::string::npos
                : end - start);
        if (component.empty() || component == ".") {
            // No-op.
        } else if (component == "..") {
            if (depth == 0)
                return true;
            --depth;
        } else {
            ++depth;
        }
        if (end == std::string::npos)
            break;
        start = end + 1;
    }
    return false;
}

inline std::string basenameForUnsealedPath(const std::string &path)
{
    const std::string normalized = normalizeSlashes(path);
    const std::size_t separator = normalized.find_last_of('/');
    const std::string basename = separator == std::string::npos
        ? normalized
        : normalized.substr(separator + 1);
    return basename.empty() ? "unknown" : basename;
}

enum StableDependencyPathScope {
    dependencyPathEmpty,
    dependencyPathGame,
    dependencyPathSave,
    dependencyPathRuntime,
    dependencyPathBundle,
    dependencyPathExternal
};

struct StableDependencyPath {
    StableDependencyPathScope scope;
    std::string absolutePath;
    std::string stablePath;

    StableDependencyPath()
        : scope(dependencyPathEmpty)
    {}
};

class StablePathCanonicalizer {
private:
    struct Root {
        std::string scope;
        std::string rawPath;
        std::string path;
    };

public:
    explicit StablePathCanonicalizer(
        const RuntimeConfigurationAttestationContext &context
    ) {
        addRoot("game", context.gameRoot);
        addRoot("save", context.saveRoot);
        addRoot("runtime", context.runtimeRoot);
        addRoot("bundle", context.bundleRoot);
    }

    std::string path(
        const std::string &rawPath,
        const std::string &field
    ) {
        if (rawPath.empty())
            return std::string();

        if (!isAbsolutePath(rawPath)) {
            if (relativePathEscapesRoot(rawPath)) {
                reject(field);
                return std::string("external:/") +
                    basenameForUnsealedPath(rawPath);
            }
            std::string relative = normalizeSlashes(rawPath);
            while (relative.compare(0, 2, "./") == 0)
                relative.erase(0, 2);
            return relative.empty()
                ? "game:/"
                : std::string("game:/") + relative;
        }

        const std::string resolved = canonicalPath(rawPath);
        for (std::vector<Root>::const_iterator it = roots_.begin();
             it != roots_.end(); ++it) {
            if (!pathHasRoot(resolved, it->path))
                continue;
            const std::string suffix =
                relativeSuffix(resolved, it->path);
            return it->scope + ":/" + suffix;
        }

        reject(field);
        return std::string("external:/") +
            basenameForUnsealedPath(resolved);
    }

    StableDependencyPath dependencyPath(
        const std::string &rawPath,
        const std::string &field
    ) {
        StableDependencyPath result;
        if (rawPath.empty())
            return result;

        std::string candidate;
        if (isAbsolutePath(rawPath)) {
            candidate = rawPath;
        } else {
            if (relativePathEscapesRoot(rawPath)) {
                result.scope = dependencyPathExternal;
                result.absolutePath = normalizeSlashes(rawPath);
                result.stablePath = std::string("external:/") +
                    basenameForUnsealedPath(rawPath);
                reject(field);
                return result;
            }
            const std::string gameRoot = rootPath("game");
            if (gameRoot.empty()) {
                result.scope = dependencyPathExternal;
                result.absolutePath = normalizeSlashes(rawPath);
                result.stablePath = std::string("external:/") +
                    basenameForUnsealedPath(rawPath);
                reject(field);
                return result;
            }
            candidate = gameRoot + "/" + normalizeSlashes(rawPath);
        }

        result.absolutePath = canonicalPath(candidate);
        for (std::vector<Root>::const_iterator it = roots_.begin();
             it != roots_.end(); ++it) {
            if (!pathHasRoot(result.absolutePath, it->path))
                continue;
            const std::string suffix =
                relativeSuffix(result.absolutePath, it->path);
            result.stablePath = it->scope + ":/" + suffix;
            if (it->scope == "game")
                result.scope = dependencyPathGame;
            else if (it->scope == "save")
                result.scope = dependencyPathSave;
            else if (it->scope == "runtime")
                result.scope = dependencyPathRuntime;
            else
                result.scope = dependencyPathBundle;
            return result;
        }

        result.scope = dependencyPathExternal;
        result.stablePath = std::string("external:/") +
            basenameForUnsealedPath(result.absolutePath);
        reject(field);
        return result;
    }

    std::string rootPath(const std::string &scope) const
    {
        for (std::vector<Root>::const_iterator it = roots_.begin();
             it != roots_.end(); ++it) {
            if (it->scope == scope)
                return it->path;
        }
        return std::string();
    }

    void rejectUnsealedDependency(const std::string &label)
    {
        rejectionReasons_.insert(
            std::string("unsealed_dependency:") + label);
    }

    void canonicalizeAbsoluteStrings(
        json5pp::value &value,
        const std::string &field
    ) {
        if (value.is_string()) {
            const std::string raw = value.as_string();
            if (isAbsolutePath(raw))
                value = path(raw, field);
            return;
        }
        if (value.is_array()) {
            json5pp::value::array_type &array = value.as_array();
            for (std::size_t index = 0; index < array.size(); ++index) {
                canonicalizeAbsoluteStrings(
                    array[index],
                    field + "[" + std::to_string(index) + "]"
                );
            }
            return;
        }
        if (!value.is_object())
            return;

        json5pp::value::object_type &object = value.as_object();
        for (json5pp::value::object_type::iterator it = object.begin();
             it != object.end(); ++it) {
            canonicalizeAbsoluteStrings(
                it->second,
                field + "." + it->first
            );
        }
    }

    bool certificationEligible() const
    {
        return rejectionReasons_.empty();
    }

    const std::set<std::string> &rejectionReasons() const
    {
        return rejectionReasons_;
    }

private:
    std::vector<Root> roots_;
    std::set<std::string> rejectionReasons_;

    void addRoot(const char *scope, const std::string &path)
    {
        if (path.empty())
            return;
        Root root;
        root.scope = scope;
        root.rawPath = normalizeSlashes(path);
        root.path = resolvedPathIfPossible(path);
        roots_.push_back(root);
    }

    std::string canonicalPath(const std::string &path) const
    {
        const std::string normalized = normalizeSlashes(path);
        const std::string resolved = resolvedPathIfPossible(normalized);
        for (std::vector<Root>::const_iterator it = roots_.begin();
             it != roots_.end(); ++it) {
            if (pathHasRoot(resolved, it->path))
                return resolved;
        }
        for (std::vector<Root>::const_iterator it = roots_.begin();
             it != roots_.end(); ++it) {
            if (!pathHasRoot(normalized, it->rawPath))
                continue;
            const std::string suffix =
                relativeSuffix(normalized, it->rawPath);
            return suffix.empty()
                ? it->path
                : it->path + "/" + suffix;
        }
        return resolved;
    }

    void reject(const std::string &field)
    {
        rejectionReasons_.insert(
            std::string("unsealed_external_path:") + field
        );
    }
};

inline std::string parentPath(const std::string &path)
{
    const std::string normalized = normalizeSlashes(path);
    const std::size_t separator = normalized.find_last_of('/');
    if (separator == std::string::npos)
        return ".";
    if (separator == 0)
        return "/";
    return normalized.substr(0, separator);
}

inline bool appendDirectoryInventory(
    const std::string &root,
    const std::string &relative,
    std::ostringstream &material,
    std::size_t &entryCount
) {
    if (++entryCount > maximumDirectoryEntries)
        return false;

    const std::string path =
        relative.empty() ? root : root + "/" + relative;
    struct stat status;
    if (::lstat(path.c_str(), &status) != 0 ||
        S_ISLNK(status.st_mode))
        return false;

    if (S_ISREG(status.st_mode)) {
        std::string fileDigest;
        if (!sha256File(path, fileDigest))
            return false;
        material << "f\\0" << relative << "\\0"
                 << static_cast<unsigned long long>(status.st_size)
                 << "\\0" << fileDigest << "\\n";
        return true;
    }
    if (!S_ISDIR(status.st_mode))
        return false;

    material << "d\\0" << relative << "\\n";
    DIR *directory = ::opendir(path.c_str());
    if (!directory)
        return false;
    std::vector<std::string> names;
    for (dirent *entry = ::readdir(directory);
         entry;
         entry = ::readdir(directory)) {
        if (!std::strcmp(entry->d_name, ".") ||
            !std::strcmp(entry->d_name, ".."))
            continue;
        names.push_back(entry->d_name);
    }
    ::closedir(directory);
    std::sort(names.begin(), names.end());
    for (std::size_t index = 0; index < names.size(); ++index) {
        const std::string child = relative.empty()
            ? names[index]
            : relative + "/" + names[index];
        if (!appendDirectoryInventory(
                root,
                child,
                material,
                entryCount))
            return false;
    }
    return true;
}

inline bool sha256Path(const std::string &path, std::string &digest)
{
    struct stat status;
    if (::lstat(path.c_str(), &status) != 0 ||
        S_ISLNK(status.st_mode))
        return false;
    if (S_ISREG(status.st_mode))
        return sha256File(path, digest);
    if (!S_ISDIR(status.st_mode))
        return false;

    std::ostringstream material;
    std::size_t entryCount = 0;
    if (!appendDirectoryInventory(
            resolvedPathIfPossible(path),
            std::string(),
            material,
            entryCount))
        return false;
    digest = sha256String(material.str());
    return true;
}

inline bool pathExists(const std::string &path)
{
    struct stat status;
    return !path.empty() && ::lstat(path.c_str(), &status) == 0;
}

inline json5pp::value dependencyRecord(
    const std::string &role,
    const std::string &rawPath,
    StablePathCanonicalizer &paths,
    const std::string &gameContentFingerprint,
    bool consumedAbsenceIsStable,
    bool &sealed,
    std::string &unsealedLabel
) {
    const StableDependencyPath dependency =
        paths.dependencyPath(rawPath, "dependency." + role);
    const bool exists = pathExists(dependency.absolutePath);
    std::string sealKind;
    std::string sealIdentity;
    sealed = false;
    unsealedLabel.clear();

    switch (dependency.scope) {
    case dependencyPathGame:
        sealKind = gameContentFingerprintAlgorithm;
        sealIdentity = gameContentFingerprint;
        sealed = isLowercaseSHA256(gameContentFingerprint) &&
            (role != "game_root" || exists);
        break;
    case dependencyPathBundle:
        sealKind = "installed_bundle_sha256";
        sealed = exists &&
            sha256Path(dependency.absolutePath, sealIdentity);
        break;
    case dependencyPathRuntime:
        if (exists) {
            sealKind = "managed_runtime_sha256";
            sealed = sha256Path(
                dependency.absolutePath,
                sealIdentity);
        } else if (consumedAbsenceIsStable) {
            sealKind = "consumed_absence_v1";
            sealIdentity = sha256String(
                dependency.stablePath + "\\0absent");
            sealed = true;
        } else {
            sealKind = "managed_runtime_missing";
        }
        break;
    case dependencyPathSave:
        if (exists) {
            sealKind = "managed_save_input_sha256";
            sealed = sha256Path(
                dependency.absolutePath,
                sealIdentity);
        } else if (consumedAbsenceIsStable) {
            sealKind = "consumed_absence_v1";
            sealIdentity = sha256String(
                dependency.stablePath + "\\0absent");
            sealed = true;
        } else {
            sealKind = "managed_save_input_missing";
        }
        break;
    case dependencyPathEmpty:
        sealKind = "missing_path";
        break;
    case dependencyPathExternal:
    default:
        sealKind = "external_unsealed";
        if (exists)
            sha256Path(dependency.absolutePath, sealIdentity);
        if (sealIdentity.empty())
            sealIdentity = exists ? "present_unreadable" : "missing";
        break;
    }

    if (!sealed) {
        unsealedLabel = role + ":" + dependency.stablePath;
        paths.rejectUnsealedDependency(unsealedLabel);
    }

    return json5pp::object({
        {"role", role},
        {"path", dependency.stablePath},
        {"exists", exists},
        {"sealKind", sealKind},
        {"sealIdentity", sealIdentity},
        {"sealed", sealed}
    });
}

inline void appendDependency(
    json5pp::value &dependencies,
    std::vector<std::string> &unsealed,
    const std::string &role,
    const std::string &path,
    StablePathCanonicalizer &paths,
    const std::string &gameContentFingerprint,
    bool consumedAbsenceIsStable = false
) {
    if (path.empty())
        return;
    bool sealed = false;
    std::string unsealedLabel;
    dependencies.as_array().push_back(
        dependencyRecord(
            role,
            path,
            paths,
            gameContentFingerprint,
            consumedAbsenceIsStable,
            sealed,
            unsealedLabel));
    if (!sealed)
        unsealed.push_back(unsealedLabel);
}

inline void appendRawAbsoluteDependencies(
    const json5pp::value &value,
    json5pp::value &dependencies,
    std::vector<std::string> &unsealed,
    StablePathCanonicalizer &paths,
    const std::string &gameContentFingerprint,
    std::size_t &index
) {
    if (value.is_object()) {
        const json5pp::value::object_type &object = value.as_object();
        for (json5pp::value::object_type::const_iterator it =
                 object.begin();
             it != object.end(); ++it) {
            appendRawAbsoluteDependencies(
                it->second,
                dependencies,
                unsealed,
                paths,
                gameContentFingerprint,
                index);
        }
        return;
    }
    if (value.is_array()) {
        const json5pp::value::array_type &array = value.as_array();
        for (std::size_t item = 0; item < array.size(); ++item) {
            appendRawAbsoluteDependencies(
                array[item],
                dependencies,
                unsealed,
                paths,
                gameContentFingerprint,
                index);
        }
        return;
    }
    if (!value.is_string())
        return;

    const std::string path = value.as_string();
    if (!isAbsolutePath(path))
        return;
    appendDependency(
        dependencies,
        unsealed,
        "raw_absolute_" + std::to_string(index++),
        path,
        paths,
        gameContentFingerprint,
        false);
}

inline std::string bundleAssetPath(
    const RuntimeConfigurationAttestationContext &context,
    const std::string &relativePath
) {
    return normalizeSlashes(context.bundleRoot) +
        "/Assets.bundle/" + relativePath;
}

inline bool readFileWithLimit(
    const std::string &path,
    std::size_t maximumBytes,
    std::string &contents
) {
    std::ifstream input(path.c_str(), std::ios::in | std::ios::binary);
    if (!input)
        return false;
    std::ostringstream stream;
    char buffer[4096];
    std::size_t total = 0;
    while (input) {
        input.read(buffer, sizeof(buffer));
        const std::streamsize count = input.gcount();
        if (count <= 0)
            continue;
        total += static_cast<std::size_t>(count);
        if (total > maximumBytes)
            return false;
        stream.write(buffer, count);
    }
    if (!input.eof())
        return false;
    contents = stream.str();
    return true;
}

inline bool gameLeaseMarkerMatchesFingerprint(
    const RuntimeConfigurationAttestationContext &context,
    std::string &markerPath
) {
    markerPath = parentPath(context.gameRoot) +
        "/.rpgmr-content-lease-v1.json";
    std::string contents;
    if (!readFileWithLimit(markerPath, 64 * 1024, contents))
        return false;
    try {
        const json5pp::value marker = json5pp::parse(contents);
        if (!marker.is_object())
            return false;
        const json5pp::value::object_type &object = marker.as_object();
        const json5pp::value::object_type::const_iterator schema =
            object.find("schemaVersion");
        const json5pp::value::object_type::const_iterator relative =
            object.find("gameRootRelativePath");
        const json5pp::value::object_type::const_iterator algorithm =
            object.find("identityAlgorithm");
        const json5pp::value::object_type::const_iterator identity =
            object.find("identityDigest");
        return schema != object.end() &&
            schema->second.is_integer() &&
            schema->second.as_integer() == 1 &&
            relative != object.end() &&
            relative->second.is_string() &&
            relative->second.as_string() == "Game" &&
            algorithm != object.end() &&
            algorithm->second.is_string() &&
            algorithm->second.as_string() ==
                gameContentFingerprintAlgorithm &&
            identity != object.end() &&
            identity->second.is_string() &&
            isLowercaseSHA256(context.gameContentFingerprint) &&
            identity->second.as_string() ==
                context.gameContentFingerprint;
    } catch (...) {
        return false;
    }
}

inline json5pp::value stringArray(
    const std::vector<std::string> &values
) {
    json5pp::value result = json5pp::array({});
    json5pp::value::array_type &array = result.as_array();
    for (std::vector<std::string>::const_iterator it = values.begin();
         it != values.end(); ++it)
        array.push_back(*it);
    return result;
}

inline json5pp::value pathArray(
    const std::vector<std::string> &values,
    StablePathCanonicalizer &canonicalizer,
    const std::string &field
) {
    json5pp::value result = json5pp::array({});
    json5pp::value::array_type &array = result.as_array();
    for (std::size_t index = 0; index < values.size(); ++index) {
        array.push_back(canonicalizer.path(
            values[index],
            field + "[" + std::to_string(index) + "]"
        ));
    }
    return result;
}

inline std::string canonicalizeDocument(const json5pp::value &document)
{
    return document.stringify();
}

inline json5pp::value consumedDependencies(
    const Config &conf,
    const RuntimeConfigurationAttestationContext &context,
    StablePathCanonicalizer &paths,
    std::vector<std::string> &unsealed,
    bool &leaseMarkerMatches
) {
    json5pp::value dependencies = json5pp::array({});
    const std::string runtimeRoot = paths.rootPath("runtime");
    const std::string gameRoot = paths.rootPath("game");

    appendDependency(
        dependencies,
        unsealed,
        "game_root",
        gameRoot,
        paths,
        context.gameContentFingerprint,
        false);

    std::string leaseMarkerPath;
    leaseMarkerMatches =
        gameLeaseMarkerMatchesFingerprint(context, leaseMarkerPath);
    appendDependency(
        dependencies,
        unsealed,
        "game_content_lease_marker",
        leaseMarkerPath,
        paths,
        context.gameContentFingerprint,
        false);
    if (!leaseMarkerMatches) {
        const std::string label =
            "game_content_lease_marker:fingerprint_mismatch";
        paths.rejectUnsealedDependency(label);
        unsealed.push_back(label);
    }

    const std::string managedConfig =
        runtimeRoot + "/mkxp.json";
    appendDependency(
        dependencies,
        unsealed,
        "managed_primary_config_probe",
        managedConfig,
        paths,
        context.gameContentFingerprint,
        true);
    if (!pathExists(managedConfig)) {
        appendDependency(
            dependencies,
            unsealed,
            "game_primary_config",
            gameRoot + "/mkxp.json",
            paths,
            context.gameContentFingerprint,
            true);
    }

    appendDependency(
        dependencies,
        unsealed,
        "user_config",
        conf.userConfPath,
        paths,
        context.gameContentFingerprint,
        true);

    if (conf.customScript.empty()) {
        appendDependency(
            dependencies,
            unsealed,
            "game_ini",
            gameRoot + "/" + conf.execName + ".ini",
            paths,
            context.gameContentFingerprint,
            false);
        appendDependency(
            dependencies,
            unsealed,
            "game_scripts",
            conf.game.scripts,
            paths,
            context.gameContentFingerprint,
            false);
    } else {
        appendDependency(
            dependencies,
            unsealed,
            "custom_script",
            conf.customScript,
            paths,
            context.gameContentFingerprint,
            true);
    }

    appendDependency(
        dependencies,
        unsealed,
        "icon",
        conf.iconPath,
        paths,
        context.gameContentFingerprint,
        true);
    appendDependency(
        dependencies,
        unsealed,
        "midi_soundfont",
        conf.midi.soundFont,
        paths,
        context.gameContentFingerprint,
        false);

    for (std::size_t index = 0;
         index < conf.preloadScripts.size();
         ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "config_preload_" + std::to_string(index),
            conf.preloadScripts[index],
            paths,
            context.gameContentFingerprint,
            true);
    }
    for (std::size_t index = 0;
         index < conf.postloadScripts.size();
         ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "config_postload_" + std::to_string(index),
            conf.postloadScripts[index],
            paths,
            context.gameContentFingerprint,
            true);
    }
    for (std::size_t index = 0; index < conf.rtps.size(); ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "rtp_" + std::to_string(index),
            conf.rtps[index],
            paths,
            context.gameContentFingerprint,
            true);
    }
    for (std::size_t index = 0;
         index < conf.patchPaths.size();
         ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "filesystem_patch_path_" + std::to_string(index),
            conf.patchPaths[index],
            paths,
            context.gameContentFingerprint,
            true);
    }
    for (std::size_t index = 0; index < conf.patches.size(); ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "script_patch_" + std::to_string(index),
            conf.patches[index],
            paths,
            context.gameContentFingerprint,
            true);
    }
    for (std::size_t index = 0;
         index < conf.rubyLoadpaths.size();
         ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "ruby_loadpath_" + std::to_string(index),
            conf.rubyLoadpaths[index],
            paths,
            context.gameContentFingerprint,
            true);
    }

    if (conf.patches.empty()) {
        const std::string managedPatches =
            runtimeRoot + "/patches.json";
        appendDependency(
            dependencies,
            unsealed,
            "managed_auto_patches_probe",
            managedPatches,
            paths,
            context.gameContentFingerprint,
            true);
        if (!pathExists(managedPatches)) {
            appendDependency(
                dependencies,
                unsealed,
                "game_auto_patches_probe",
                gameRoot + "/patches.json",
                paths,
                context.gameContentFingerprint,
                true);
        }
    }

    std::vector<std::string> enginePreloads;
    enginePreloads.push_back("platform_compat");
    enginePreloads.push_back("realidea_warning_policy");
    enginePreloads.push_back("pokemon_compat");
    enginePreloads.push_back("win32_wrap");
    if (context.selectedRubyVariant != 18)
        enginePreloads.push_back("win32_wrap_encoding");
    enginePreloads.push_back("mkxp_wrap");
    enginePreloads.push_back("http_compat");
    for (std::size_t index = 0;
         index < enginePreloads.size();
         ++index) {
        appendDependency(
            dependencies,
            unsealed,
            "engine_preload_" + std::to_string(index),
            bundleAssetPath(
                context,
                std::string("Preload/") +
                    enginePreloads[index] + ".rb"),
            paths,
            context.gameContentFingerprint,
            false);
    }

    if (context.postloadEnabled) {
        static const char *const enginePostloads[] = {
            "rgss_plugin_stubs",
            "pokemon_input",
            "realidea_legacy_proc_return",
            "pokemon_online_stubs",
            "pokemon_tilemap_fix",
            "pokemon_native_tilemap",
            "pokemon_graphics_compat",
            "nilclass_safe_stubs",
            "pokemon_windowskin_fix",
            "perspective_map_bridge",
            0
        };
        for (std::size_t index = 0; enginePostloads[index]; ++index) {
            appendDependency(
                dependencies,
                unsealed,
                "engine_postload_" + std::to_string(index),
                bundleAssetPath(
                    context,
                    std::string("Postload/") +
                        enginePostloads[index] + ".rb"),
                paths,
                context.gameContentFingerprint,
                false);
        }
    }

    appendDependency(
        dependencies,
        unsealed,
        "engine_shader_set",
        bundleAssetPath(context, "Shaders"),
        paths,
        context.gameContentFingerprint,
        false);
    appendDependency(
        dependencies,
        unsealed,
        "engine_fallback_font",
        bundleAssetPath(context, "Fonts/liberation.ttf"),
        paths,
        context.gameContentFingerprint,
        false);
    appendDependency(
        dependencies,
        unsealed,
        "engine_controller_database",
        bundleAssetPath(context, "gamecontrollerdb.txt"),
        paths,
        context.gameContentFingerprint,
        false);

    std::size_t rawAbsoluteIndex = 0;
    appendRawAbsoluteDependencies(
        conf.raw,
        dependencies,
        unsealed,
        paths,
        context.gameContentFingerprint,
        rawAbsoluteIndex);

    std::sort(unsealed.begin(), unsealed.end());
    unsealed.erase(
        std::unique(unsealed.begin(), unsealed.end()),
        unsealed.end());
    return dependencies;
}

inline RuntimeConfigurationAttestationDocument build(
    const Config &conf,
    const RuntimeConfigurationAttestationContext &context
) {
    StablePathCanonicalizer paths(context);

    // Config::raw is the exact merged mkxp.json/user configuration handed to
    // Ruby as System::CONFIG. Parse its stable stringify output back into a
    // value solely to replace installation-specific absolute paths with
    // attested scopes; every non-path byte remains represented.
    const std::string rawConfigurationJSON = conf.raw.stringify();
    json5pp::value scopedRawConfiguration =
        json5pp::parse(rawConfigurationJSON);
    paths.canonicalizeAbsoluteStrings(
        scopedRawConfiguration,
        "rawConfiguration"
    );
    std::vector<std::string> unsealedDependencies;
    bool leaseMarkerMatchesFingerprint = false;
    const json5pp::value dependencies = consumedDependencies(
        conf,
        context,
        paths,
        unsealedDependencies,
        leaseMarkerMatchesFingerprint);

    json5pp::value effective = json5pp::object({});
    json5pp::value::object_type &values = effective.as_object();
    values["rawConfigurationJSON"] =
        scopedRawConfiguration.stringify();
    values["syntaxTransform"] =
        static_cast<json5pp::value::integer_type>(conf.syntaxTransform);
    values["syntaxTransformCustomVersionMajor"] =
        static_cast<json5pp::value::integer_type>(
            conf.syntaxTransformCustomVersionMajor);
    values["syntaxTransformCustomVersionMinor"] =
        static_cast<json5pp::value::integer_type>(
            conf.syntaxTransformCustomVersionMinor);
    values["syntaxTransformCustomVersionTeeny"] =
        static_cast<json5pp::value::integer_type>(
            conf.syntaxTransformCustomVersionTeeny);
    values["rgssVersion"] =
        static_cast<json5pp::value::integer_type>(conf.rgssVersion);
    values["debugMode"] = conf.debugMode;
    values["winConsole"] = conf.winConsole;
    values["preferMetalRenderer"] = conf.preferMetalRenderer;
    values["displayFPS"] = conf.displayFPS;
    values["printFPS"] = conf.printFPS;
    values["winResizable"] = conf.winResizable;
    values["fullscreen"] = conf.fullscreen;
    values["fixedAspectRatio"] = conf.fixedAspectRatio;
    values["smoothScaling"] =
        static_cast<json5pp::value::integer_type>(conf.smoothScaling);
    values["smoothScalingDown"] =
        static_cast<json5pp::value::integer_type>(
            conf.smoothScalingDown);
    values["bitmapSmoothScaling"] =
        static_cast<json5pp::value::integer_type>(
            conf.bitmapSmoothScaling);
    values["bitmapSmoothScalingDown"] =
        static_cast<json5pp::value::integer_type>(
            conf.bitmapSmoothScalingDown);
    values["smoothScalingMipmaps"] = conf.smoothScalingMipmaps;
    values["bicubicSharpness"] =
        static_cast<json5pp::value::integer_type>(
            conf.bicubicSharpness);
#ifdef MKXPZ_SSL
    values["xbrzScalingFactor"] =
        canonicalNumber(conf.xbrzScalingFactor);
#else
    values["xbrzScalingFactor"] = "not_compiled";
#endif
    values["enableHires"] = conf.enableHires;
    values["textureScalingFactor"] =
        canonicalNumber(conf.textureScalingFactor);
    values["framebufferScalingFactor"] =
        canonicalNumber(conf.framebufferScalingFactor);
    values["atlasScalingFactor"] =
        canonicalNumber(conf.atlasScalingFactor);
    values["vsync"] = conf.vsync;
    values["defScreenW"] =
        static_cast<json5pp::value::integer_type>(conf.defScreenW);
    values["defScreenH"] =
        static_cast<json5pp::value::integer_type>(conf.defScreenH);
    values["windowTitle"] = conf.windowTitle;
    values["fixedFramerate"] =
        static_cast<json5pp::value::integer_type>(
            conf.fixedFramerate);
    values["frameSkip"] = conf.frameSkip;
    values["syncToRefreshrate"] = conf.syncToRefreshrate;
    values["solidFonts"] = stringArray(conf.solidFonts);
    values["subImageFix"] = conf.subImageFix;
    values["enableBlitting"] = conf.enableBlitting;
    values["maxTextureSize"] =
        static_cast<json5pp::value::integer_type>(conf.maxTextureSize);

    json5pp::value integerScaling = json5pp::object({});
    integerScaling.as_object()["active"] = conf.integerScaling.active;
    integerScaling.as_object()["lastMileScaling"] =
        conf.integerScaling.lastMileScaling;
    values["integerScaling"] = integerScaling;

    values["gameFolder"] =
        paths.path(conf.gameFolder, "effective.gameFolder");
    values["sessionGameRoot"] =
        paths.path(conf.sessionGameRoot, "effective.sessionGameRoot");
    values["manualFolderSelect"] = conf.manualFolderSelect;
    values["anyAltToggleFS"] = conf.anyAltToggleFS;
    values["enableReset"] = conf.enableReset;
    values["enableSettings"] = conf.enableSettings;
    values["allowSymlinks"] = conf.allowSymlinks;
    values["pathCache"] = conf.pathCache;
    values["dataPathOrg"] = conf.dataPathOrg;
    values["dataPathApp"] = conf.dataPathApp;
    values["iconPath"] =
        paths.path(conf.iconPath, "effective.iconPath");
    values["execName"] = conf.execName;
    values["titleLanguage"] = conf.titleLanguage;

    json5pp::value midi = json5pp::object({});
    midi.as_object()["soundFont"] =
        paths.path(conf.midi.soundFont, "effective.midi.soundFont");
    midi.as_object()["chorus"] = conf.midi.chorus;
    midi.as_object()["reverb"] = conf.midi.reverb;
    values["midi"] = midi;
    values["seSourceCount"] =
        static_cast<json5pp::value::integer_type>(conf.SE.sourceCount);
    values["bgmTrackCount"] =
        static_cast<json5pp::value::integer_type>(conf.BGM.trackCount);
    values["useScriptNames"] = conf.useScriptNames;
    values["customScript"] =
        paths.path(conf.customScript, "effective.customScript");
    values["launchArgs"] = stringArray(conf.launchArgs);
    values["preloadScripts"] = pathArray(
        conf.preloadScripts, paths, "effective.preloadScripts"
    );
    values["postloadScripts"] = pathArray(
        conf.postloadScripts, paths, "effective.postloadScripts"
    );
    values["rtps"] = pathArray(
        conf.rtps, paths, "effective.rtps"
    );
    values["patchPaths"] = pathArray(
        conf.patchPaths, paths, "effective.patchPaths"
    );
    values["patches"] = pathArray(
        conf.patches, paths, "effective.patches"
    );
    values["fontSubs"] = stringArray(conf.fontSubs);
    values["fontScale"] = canonicalNumber(conf.fontScale);
    values["fontKerning"] = conf.fontKerning;
    values["fontHinting"] =
        static_cast<json5pp::value::integer_type>(conf.fontHinting);
    values["fontHeightReporting"] =
        static_cast<json5pp::value::integer_type>(
            conf.fontHeightReporting);
    values["fontOutlineCrop"] = conf.fontOutlineCrop;
    values["rubyLoadpaths"] = pathArray(
        conf.rubyLoadpaths, paths, "effective.rubyLoadpaths"
    );

    json5pp::value editor = json5pp::object({});
    editor.as_object()["debug"] = conf.editor.debug;
    editor.as_object()["battleTest"] = conf.editor.battleTest;
    values["editor"] = editor;

    json5pp::value game = json5pp::object({});
    game.as_object()["scripts"] =
        paths.path(conf.game.scripts, "effective.game.scripts");
    game.as_object()["title"] = conf.game.title;
    values["game"] = game;

    json5pp::value jit = json5pp::object({});
    jit.as_object()["enabled"] = conf.jit.enabled;
    jit.as_object()["verboseLevel"] =
        static_cast<json5pp::value::integer_type>(
            conf.jit.verboseLevel);
    jit.as_object()["maxCache"] =
        static_cast<json5pp::value::integer_type>(conf.jit.maxCache);
    jit.as_object()["minCalls"] =
        static_cast<json5pp::value::integer_type>(conf.jit.minCalls);
    values["jit"] = jit;
    values["yjitEnabled"] = conf.yjit.enabled;
    values["dumpAtlas"] = conf.dumpAtlas;

    json5pp::value bindingNames = json5pp::object({});
    bindingNames.as_object()["a"] = conf.kbActionNames.a;
    bindingNames.as_object()["b"] = conf.kbActionNames.b;
    bindingNames.as_object()["c"] = conf.kbActionNames.c;
    bindingNames.as_object()["x"] = conf.kbActionNames.x;
    bindingNames.as_object()["y"] = conf.kbActionNames.y;
    bindingNames.as_object()["z"] = conf.kbActionNames.z;
    bindingNames.as_object()["l"] = conf.kbActionNames.l;
    bindingNames.as_object()["r"] = conf.kbActionNames.r;
    values["bindingNames"] = bindingNames;
    values["userConfPath"] =
        paths.path(conf.userConfPath, "effective.userConfPath");
    values["customDataPath"] =
        paths.path(conf.customDataPath, "effective.customDataPath");

    json5pp::value host = json5pp::object({});
    json5pp::value::object_type &hostValues = host.as_object();
    hostValues["selectedRubyVariant"] =
        static_cast<json5pp::value::integer_type>(
            context.selectedRubyVariant);
    hostValues["verticalAlignment"] =
        static_cast<json5pp::value::integer_type>(
            context.verticalAlignment);
    hostValues["postloadEnabled"] = context.postloadEnabled;
    hostValues["useInGameKeyboard"] = context.useInGameKeyboard;
    hostValues["networkPolicy"] =
        static_cast<json5pp::value::integer_type>(
            context.networkPolicy);
    hostValues["certifiedProfileIdentifier"] =
        context.certifiedProfileIdentifier;
    hostValues["audioOutputLimiter"] =
        context.audioOutputLimiter;
    hostValues["audioEffectResampler"] =
        context.audioEffectResampler;
    hostValues["audioDiagnostics"] = context.audioDiagnostics;
    hostValues["actualEngineVersion"] =
        context.actualEngineVersion;
    hostValues["presentedEngineVersion"] =
        context.presentedEngineVersion;
    hostValues["bindingSourceRevision"] =
        context.bindingSourceRevision;
    hostValues["bindingSourceFingerprint"] =
        context.bindingSourceFingerprint;
    hostValues["bindingCapabilities"] =
        context.bindingCapabilities;
    hostValues["hostCapabilities"] = context.hostCapabilities;
    hostValues["rendererBackend"] = "angle_egl_metal";
    hostValues["angleVersion"] = context.angleVersion;
    hostValues["metalDeviceName"] = context.metalDeviceName;
    hostValues["gameContentFingerprintAlgorithm"] =
        gameContentFingerprintAlgorithm;
    hostValues["gameContentFingerprint"] =
        context.gameContentFingerprint;
    hostValues["gameContentFingerprintValid"] =
        isLowercaseSHA256(context.gameContentFingerprint);
    hostValues["gameContentFingerprintMatchesLeaseMarker"] =
        leaseMarkerMatchesFingerprint;
    hostValues["displayRefreshRate"] =
        static_cast<json5pp::value::integer_type>(
            context.displayRefreshRate);
    hostValues["displayScalingFactor"] =
        canonicalNumber(context.displayScalingFactor);
    hostValues["initialRuntimeTimeScaleMillis"] =
        static_cast<json5pp::value::integer_type>(
            context.initialRuntimeTimeScaleMillis);
    hostValues["timeScaleProtocolRevision"] =
        static_cast<json5pp::value::integer_type>(1);
    hostValues["managedConfigurationRoot"] =
        paths.path(context.runtimeRoot, "host.managedConfigurationRoot");
    hostValues["saveRoot"] =
        paths.path(context.saveRoot, "host.saveRoot");
    hostValues["gameRoot"] =
        paths.path(context.gameRoot, "host.gameRoot");
    hostValues["bundleRoot"] =
        paths.path(context.bundleRoot, "host.bundleRoot");

    json5pp::value document = json5pp::object({});
    json5pp::value::object_type &documentValues = document.as_object();
    documentValues["attestationSchemaVersion"] =
        static_cast<json5pp::value::integer_type>(schemaVersion);
    documentValues["platform"] = "ios";
    documentValues["effectiveConfig"] = effective;
    documentValues["host"] = host;
    documentValues["dependencies"] = dependencies;

    json5pp::value rejectionReasons = json5pp::array({});
    for (std::set<std::string>::const_iterator it =
             paths.rejectionReasons().begin();
         it != paths.rejectionReasons().end(); ++it)
        rejectionReasons.as_array().push_back(*it);
    documentValues["certificationEligible"] =
        paths.certificationEligible();
    documentValues["rejectionReasons"] = rejectionReasons;
    json5pp::value unsealed = json5pp::array({});
    for (std::size_t index = 0;
         index < unsealedDependencies.size();
         ++index)
        unsealed.as_array().push_back(unsealedDependencies[index]);
    documentValues["unsealedDependencies"] = unsealed;

    RuntimeConfigurationAttestationDocument result;
    result.canonicalRepresentation =
        canonicalizeDocument(document);
    result.certificationEligible =
        paths.certificationEligible();
    return result;
}

} // namespace RuntimeConfigurationAttestation

#endif
