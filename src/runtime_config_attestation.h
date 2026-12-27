/*
 * Native, fail-closed runtime configuration attestation for the macOS helper.
 *
 * The launcher must not certify the configuration it intended to send.  This
 * snapshot is built from Config after mkxp-z has read the primary file, the
 * game INI, user overrides and Apple environment overrides.  Paths are made
 * installation-independent, while every executable/resource dependency is
 * tied either to the immutable game-content lease or to a native SHA-256.
 */
#ifndef RUNTIME_CONFIG_ATTESTATION_H
#define RUNTIME_CONFIG_ATTESTATION_H

#if defined(__APPLE__) && defined(MKXPZ_BUILD_XCODE)

#include "config.h"
#include "util/json5pp.hpp"

#include <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>

#include <algorithm>
#include <cerrno>
#include <climits>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fstream>
#include <set>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

namespace RuntimeConfigAttestation
{

static const int schemaVersion = 1;
static const char *const fingerprintAlgorithm =
	"rpgmr-native-runtime-config-v1";
static const size_t maximumCanonicalBytes = 64 * 1024;
static const size_t transportChunkBytes = 180;

struct Snapshot
{
	Snapshot()
	    : allExternalDependenciesSealed(false)
	{}

	std::string canonicalJSON;
	std::string sha256;
	/* Per-launch metadata witness. This deliberately stays outside canonical
	 * JSON: inode/ctime values close the live TOCTOU window but must never make
	 * the product certificate installation-specific. */
	std::string runtimeLeaseWitness;
	bool allExternalDependenciesSealed;
	std::vector<std::string> unsealedExternalDependencies;
};

inline std::string environmentValue(const char *name)
{
	const char *value = std::getenv(name);
	return value ? value : "";
}

inline bool isLowercaseSHA256(const std::string &value)
{
	if (value.size() != 64)
		return false;
	for (size_t i = 0; i < value.size(); ++i)
		if (!((value[i] >= '0' && value[i] <= '9') ||
		      (value[i] >= 'a' && value[i] <= 'f')))
			return false;
	return true;
}

inline std::string hexDigest(const unsigned char *digest, size_t length)
{
	static const char digits[] = "0123456789abcdef";
	std::string result(length * 2, '0');
	for (size_t i = 0; i < length; ++i)
	{
		result[i * 2] = digits[(digest[i] >> 4) & 0x0f];
		result[i * 2 + 1] = digits[digest[i] & 0x0f];
	}
	return result;
}

inline std::string sha256Bytes(const void *bytes, size_t length)
{
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(bytes, static_cast<CC_LONG>(length), digest);
	return hexDigest(digest, sizeof(digest));
}

inline std::string sha256String(const std::string &value)
{
	return sha256Bytes(value.data(), value.size());
}

inline bool sha256File(const std::string &path, std::string &digest)
{
	std::ifstream input(path.c_str(), std::ios::in | std::ios::binary);
	if (!input)
		return false;
	CC_SHA256_CTX context;
	CC_SHA256_Init(&context);
	char buffer[64 * 1024];
	while (input)
	{
		input.read(buffer, sizeof(buffer));
		const std::streamsize count = input.gcount();
		if (count > 0)
			CC_SHA256_Update(
				&context,
				buffer,
				static_cast<CC_LONG>(count)
			);
	}
	if (!input.eof())
		return false;
	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256_Final(bytes, &context);
	digest = hexDigest(bytes, sizeof(bytes));
	return true;
}

inline std::string canonicalExistingPath(const std::string &path)
{
	if (path.empty())
		return path;
	char resolved[PATH_MAX];
	if (realpath(path.c_str(), resolved))
		return resolved;
	return path;
}

inline std::string trimTrailingSlashes(std::string path)
{
	while (path.size() > 1 && path[path.size() - 1] == '/')
		path.erase(path.size() - 1);
	return path;
}

inline bool pathIsWithin(
	const std::string &candidate,
	const std::string &root,
	std::string *relative = 0)
{
	if (root.empty())
		return false;
	const std::string normalizedCandidate =
		trimTrailingSlashes(canonicalExistingPath(candidate));
	const std::string normalizedRoot =
		trimTrailingSlashes(canonicalExistingPath(root));
	if (normalizedCandidate == normalizedRoot)
	{
		if (relative)
			relative->clear();
		return true;
	}
	const std::string prefix = normalizedRoot + "/";
	if (normalizedCandidate.compare(0, prefix.size(), prefix) != 0)
		return false;
	if (relative)
		*relative = normalizedCandidate.substr(prefix.size());
	return true;
}

inline std::string parentPath(const std::string &path)
{
	const size_t slash = path.find_last_of('/');
	if (slash == std::string::npos)
		return ".";
	if (slash == 0)
		return "/";
	return path.substr(0, slash);
}

inline std::string lastPathComponent(const std::string &path)
{
	const std::string trimmed = trimTrailingSlashes(path);
	const size_t slash = trimmed.find_last_of('/');
	return slash == std::string::npos
		? trimmed
		: trimmed.substr(slash + 1);
}

inline std::string asciiLowercased(std::string value)
{
	for (size_t index = 0; index < value.size(); ++index)
		if (value[index] >= 'A' && value[index] <= 'Z')
			value[index] = static_cast<char>(
				value[index] - 'A' + 'a'
			);
	return value;
}

inline bool normalizedNFC(
	const std::string &input,
	std::string &output)
{
	CFStringRef immutable = CFStringCreateWithBytes(
		kCFAllocatorDefault,
		reinterpret_cast<const UInt8 *>(input.data()),
		static_cast<CFIndex>(input.size()),
		kCFStringEncodingUTF8,
		false
	);
	if (!immutable)
		return false;
	CFMutableStringRef normalized = CFStringCreateMutableCopy(
		kCFAllocatorDefault,
		0,
		immutable
	);
	CFRelease(immutable);
	if (!normalized)
		return false;
	CFStringNormalize(normalized, kCFStringNormalizationFormC);
	const CFIndex scalarLength = CFStringGetLength(normalized);
	const CFIndex capacity = CFStringGetMaximumSizeForEncoding(
		scalarLength,
		kCFStringEncodingUTF8
	) + 1;
	std::vector<char> bytes(static_cast<size_t>(capacity), '\0');
	const bool converted = CFStringGetCString(
		normalized,
		bytes.data(),
		capacity,
		kCFStringEncodingUTF8
	);
	CFRelease(normalized);
	if (!converted)
		return false;
	output.assign(bytes.data());
	return true;
}

struct LeaseWitnessEntry
{
	std::string relativePath;
	struct stat status;
};

inline bool collectLeaseWitnessEntries(
	const std::string &root,
	const std::string &relative,
	std::vector<LeaseWitnessEntry> &entries)
{
	if (entries.size() >= 100000)
		return false;
	const std::string path =
		relative.empty() ? root : root + "/" + relative;
	struct stat status;
	if (lstat(path.c_str(), &status) != 0 ||
	    (!S_ISDIR(status.st_mode) && !S_ISREG(status.st_mode)) ||
	    (status.st_mode & (S_IWUSR | S_IWGRP | S_IWOTH)) != 0)
		return false;
#ifdef UF_IMMUTABLE
	if ((status.st_flags & UF_IMMUTABLE) == 0)
		return false;
#else
	return false;
#endif

	std::string normalizedRelative;
	if (!normalizedNFC(
		relative.empty() ? "." : relative,
		normalizedRelative
	))
		return false;
	LeaseWitnessEntry witnessEntry;
	witnessEntry.relativePath = normalizedRelative;
	witnessEntry.status = status;
	entries.push_back(witnessEntry);

	if (!S_ISDIR(status.st_mode))
		return true;
	DIR *directory = opendir(path.c_str());
	if (!directory)
		return false;
	std::vector<std::string> names;
	errno = 0;
	for (dirent *entry = readdir(directory); entry; entry = readdir(directory))
	{
		if (!std::strcmp(entry->d_name, ".") ||
		    !std::strcmp(entry->d_name, ".."))
			continue;
		names.push_back(entry->d_name);
	}
	const int readError = errno;
	closedir(directory);
	if (readError != 0)
		return false;
	std::sort(names.begin(), names.end());
	for (size_t i = 0; i < names.size(); ++i)
	{
		const std::string child =
			relative.empty() ? names[i] : relative + "/" + names[i];
		if (!collectLeaseWitnessEntries(root, child, entries))
			return false;
	}
	return true;
}

inline void updateWitnessField(
	CC_SHA256_CTX &context,
	const std::string &value)
{
	const uint64_t length = static_cast<uint64_t>(value.size());
	unsigned char bigEndianLength[8];
	for (size_t index = 0; index < sizeof(bigEndianLength); ++index)
		bigEndianLength[index] = static_cast<unsigned char>(
			(length >> ((7 - index) * 8)) & 0xff
		);
	CC_SHA256_Update(
		&context,
		bigEndianLength,
		static_cast<CC_LONG>(sizeof(bigEndianLength))
	);
	if (!value.empty())
		CC_SHA256_Update(
			&context,
			value.data(),
			static_cast<CC_LONG>(value.size())
		);
}

inline bool contentLeaseSealWitness(
	const std::string &gameRoot,
	std::string &digest)
{
	std::vector<LeaseWitnessEntry> entries;
	const std::string root =
		trimTrailingSlashes(canonicalExistingPath(gameRoot));
	if (root.empty() ||
	    !collectLeaseWitnessEntries(root, "", entries))
		return false;
	std::sort(
		entries.begin(),
		entries.end(),
		[](const LeaseWitnessEntry &left, const LeaseWitnessEntry &right) {
			return left.relativePath < right.relativePath;
		}
	);

	CC_SHA256_CTX context;
	CC_SHA256_Init(&context);
	updateWitnessField(
		context,
		"rpgmr-content-lease-seal-witness-v1"
	);
	updateWitnessField(context, std::to_string(entries.size()));
	for (size_t index = 0; index < entries.size(); ++index)
	{
		const LeaseWitnessEntry &entry = entries[index];
		const struct stat &status = entry.status;
		updateWitnessField(context, entry.relativePath);
		updateWitnessField(
			context,
			S_ISDIR(status.st_mode) ? "directory" : "file"
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<unsigned long long>(status.st_dev)
			)
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<unsigned long long>(status.st_ino)
			)
		);
		updateWitnessField(
			context,
			std::to_string(static_cast<long long>(status.st_size))
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<unsigned long long>(
					status.st_mode & (S_IFMT | 07777)
				)
			)
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<unsigned long long>(status.st_flags)
			)
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<long long>(status.st_ctimespec.tv_sec)
			)
		);
		updateWitnessField(
			context,
			std::to_string(
				static_cast<long long>(status.st_ctimespec.tv_nsec)
			)
		);
	}
	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256_Final(bytes, &context);
	digest = hexDigest(bytes, sizeof(bytes));
	return true;
}

inline bool appendRuntimeLeasePathWitness(
	CC_SHA256_CTX &context,
	const std::string &label,
	const std::string &path,
	bool expectDirectory)
{
	struct stat status;
	if (path.empty() ||
	    lstat(path.c_str(), &status) != 0 ||
	    (expectDirectory
		? !S_ISDIR(status.st_mode)
		: !S_ISREG(status.st_mode)) ||
	    S_ISLNK(status.st_mode))
		return false;
	updateWitnessField(context, label);
	updateWitnessField(context, trimTrailingSlashes(path));
	updateWitnessField(
		context,
		trimTrailingSlashes(canonicalExistingPath(path))
	);
	updateWitnessField(
		context,
		expectDirectory ? "directory" : "file"
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<unsigned long long>(status.st_dev)
		)
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<unsigned long long>(status.st_ino)
		)
	);
	updateWitnessField(
		context,
		std::to_string(static_cast<long long>(status.st_size))
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<unsigned long long>(
				status.st_mode & (S_IFMT | 07777)
			)
		)
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<unsigned long long>(status.st_flags)
		)
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<long long>(status.st_ctimespec.tv_sec)
		)
	);
	updateWitnessField(
		context,
		std::to_string(
			static_cast<long long>(status.st_ctimespec.tv_nsec)
		)
	);
	return true;
}

/*
 * The host witness intentionally covers Game only: the lease marker is
 * written after Game has been sealed and the outer directory must remain
 * writable for safe cleanup.  Native code therefore adds a per-process
 * witness for the live path.  It is never part of the portable product
 * fingerprint, but it makes an outer-directory rename, symlink swap, marker
 * replacement, or byte-identical clone observable before turbo and during
 * the two-second integrity poll.
 */
inline bool contentLeaseRuntimeWitness(
	const std::string &leaseRoot,
	const std::string &gameRoot,
	const std::string &gameSealWitness,
	std::string &digest)
{
	const std::string normalizedLeaseRoot =
		trimTrailingSlashes(leaseRoot);
	const std::string normalizedGameRoot =
		trimTrailingSlashes(gameRoot);
	if (normalizedLeaseRoot.empty() ||
	    normalizedGameRoot != normalizedLeaseRoot + "/Game" ||
	    !isLowercaseSHA256(gameSealWitness))
		return false;

	CC_SHA256_CTX context;
	CC_SHA256_Init(&context);
	updateWitnessField(
		context,
		"rpgmr-native-content-lease-runtime-witness-v1"
	);
	if (!appendRuntimeLeasePathWitness(
		context,
		"lease_root",
		normalizedLeaseRoot,
		true
	) ||
	    !appendRuntimeLeasePathWitness(
		context,
		"lease_marker",
		normalizedLeaseRoot +
			"/.rpgmr-content-lease-v1.json",
		false
	) ||
	    !appendRuntimeLeasePathWitness(
		context,
		"game_root",
		normalizedGameRoot,
		true
	))
		return false;
	updateWitnessField(context, "game_tree_witness");
	updateWitnessField(context, gameSealWitness);

	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256_Final(bytes, &context);
	digest = hexDigest(bytes, sizeof(bytes));
	return true;
}

/*
 * Universal Turbo deliberately has no immutable content lease. Its native
 * baseline still needs a same-process witness that detects game-root swaps
 * while the canonical snapshot hashes every consumed game input. This witness
 * is launch-local and, like the lease witness, stays outside portable JSON.
 */
inline bool liveGameRootRuntimeWitness(
	const std::string &gameRoot,
	std::string &digest)
{
	const std::string normalizedRoot =
		trimTrailingSlashes(canonicalExistingPath(gameRoot));
	if (normalizedRoot.empty())
		return false;
	CC_SHA256_CTX context;
	CC_SHA256_Init(&context);
	updateWitnessField(
		context,
		"rpgmr-native-live-game-root-runtime-witness-v1"
	);
	if (!appendRuntimeLeasePathWitness(
		context,
		"game_root",
		normalizedRoot,
		true
	))
		return false;
	unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256_Final(bytes, &context);
	digest = hexDigest(bytes, sizeof(bytes));
	return true;
}

inline bool completedLeaseMarkerMatches(
	const std::string &leaseRoot,
	const std::string &leaseID,
	const std::string &identityAlgorithm,
	const std::string &identity,
	const std::string &witnessAlgorithm,
	const std::string &witness)
{
	const std::string markerPath =
		trimTrailingSlashes(leaseRoot) +
		"/.rpgmr-content-lease-v1.json";
	struct stat status;
	if (lstat(markerPath.c_str(), &status) != 0 ||
	    !S_ISREG(status.st_mode) ||
	    status.st_size < 2 ||
	    status.st_size > 64 * 1024)
		return false;
	std::ifstream input(markerPath.c_str(), std::ios::in | std::ios::binary);
	if (!input)
		return false;
	std::ostringstream encoded;
	encoded << input.rdbuf();
	if (!input.eof() && input.fail())
		return false;
	try
	{
		json5pp::value marker = json5pp::parse(encoded.str());
		if (!marker.is_object())
			return false;
		json5pp::value::object_type &fields = marker.as_object();
		return fields["schemaVersion"].is_integer() &&
			fields["schemaVersion"].as_integer() == 1 &&
			fields["leaseID"].is_string() &&
			asciiLowercased(fields["leaseID"].as_string()) ==
				asciiLowercased(leaseID) &&
			fields["leaseDirectoryName"].is_string() &&
			fields["leaseDirectoryName"].as_string() ==
				lastPathComponent(leaseRoot) &&
			fields["gameRootRelativePath"].is_string() &&
			fields["gameRootRelativePath"].as_string() == "Game" &&
			fields["identityAlgorithm"].is_string() &&
			fields["identityAlgorithm"].as_string() ==
				identityAlgorithm &&
			fields["identityDigest"].is_string() &&
			fields["identityDigest"].as_string() == identity &&
			fields["sealWitnessAlgorithm"].is_string() &&
			fields["sealWitnessAlgorithm"].as_string() ==
				witnessAlgorithm &&
			fields["sealWitnessDigest"].is_string() &&
			fields["sealWitnessDigest"].as_string() == witness;
	}
	catch (const std::exception &)
	{
		return false;
	}
}

struct PathContext
{
	std::string gameRoot;
	std::string leaseRoot;
	std::string leaseID;
	std::string leaseIdentity;
	std::string leaseAlgorithm;
	std::string leaseWitness;
	std::string leaseWitnessAlgorithm;
	std::string runtimeLeaseWitness;
	std::string runtimeRoot;
	std::string helperRoot;
	std::string saveRoot;
	bool leaseRootSealIntact;
	bool liveAttestationEnabled;

	PathContext()
	    : leaseRootSealIntact(false),
	      liveAttestationEnabled(false)
	{}

	static PathContext capture(const Config &config, const char *argv0)
	{
		PathContext result;
		result.gameRoot = environmentValue("RPGMR_CONTENT_LEASE_GAME_ROOT");
		if (result.gameRoot.empty())
			result.gameRoot = config.gameFolder;
		result.leaseRoot = environmentValue("RPGMR_CONTENT_LEASE_ROOT");
		result.leaseID =
			environmentValue("RPGMR_CONTENT_LEASE_ID");
		result.leaseIdentity =
			environmentValue("RPGMR_CONTENT_LEASE_FINGERPRINT");
		result.leaseAlgorithm =
			environmentValue("RPGMR_CONTENT_LEASE_IDENTITY_ALGORITHM");
		result.leaseWitness =
			environmentValue("RPGMR_CONTENT_LEASE_SEAL_WITNESS");
		result.leaseWitnessAlgorithm =
			environmentValue(
				"RPGMR_CONTENT_LEASE_SEAL_WITNESS_ALGORITHM"
			);
		result.runtimeRoot = environmentValue("RPGMR_RUNTIME_ROOT");
		result.helperRoot = environmentValue("RPGMR_HELPER_ROOT");
		result.saveRoot = environmentValue("MKXPZ_SAVE_ROOT");
		if (result.helperRoot.empty() && argv0)
			result.helperRoot = parentPath(parentPath(argv0));
		const bool hasAnyLeaseMetadata =
			!result.leaseRoot.empty() ||
			!result.leaseID.empty() ||
			!result.leaseIdentity.empty() ||
			!result.leaseAlgorithm.empty() ||
			!result.leaseWitness.empty() ||
			!result.leaseWitnessAlgorithm.empty() ||
			environmentValue("RPGMR_CONTENT_LEASE_SEALED") == "1";
		result.liveAttestationEnabled =
			environmentValue(
				"RPGMR_RUNTIME_CONFIG_LIVE_ATTESTATION"
			) == "1" &&
			!hasAnyLeaseMetadata;
		if (result.liveAttestationEnabled)
			result.gameRoot =
				canonicalExistingPath(result.gameRoot);

		struct stat status;
		const bool rootStat =
			!result.gameRoot.empty() &&
			lstat(result.gameRoot.c_str(), &status) == 0 &&
			S_ISDIR(status.st_mode) &&
			!S_ISLNK(status.st_mode);
		const bool permissionsSealed =
			rootStat && (status.st_mode & (S_IWUSR | S_IWGRP | S_IWOTH)) == 0;
#ifdef UF_IMMUTABLE
		const bool immutableSealed =
			rootStat && (status.st_flags & UF_IMMUTABLE) != 0;
#else
		const bool immutableSealed = false;
#endif
		struct stat runtimeRootStatus;
		const bool runtimeRootIsReal =
			!result.runtimeRoot.empty() &&
			lstat(
				result.runtimeRoot.c_str(),
				&runtimeRootStatus
			) == 0 &&
			S_ISDIR(runtimeRootStatus.st_mode) &&
			!S_ISLNK(runtimeRootStatus.st_mode);
		struct stat leaseRootStatus;
		const bool leaseRootIsReal =
			!result.leaseRoot.empty() &&
			lstat(
				result.leaseRoot.c_str(),
				&leaseRootStatus
			) == 0 &&
			S_ISDIR(leaseRootStatus.st_mode) &&
			!S_ISLNK(leaseRootStatus.st_mode);
		const bool directLeaseLayout =
			runtimeRootIsReal &&
			leaseRootIsReal &&
			trimTrailingSlashes(result.leaseRoot) ==
				trimTrailingSlashes(result.runtimeRoot) +
					"/content-lease" &&
			trimTrailingSlashes(result.gameRoot) ==
				trimTrailingSlashes(result.leaseRoot) + "/Game";
		std::string leaseRelativeGameRoot;
		const bool gameRootMatchesLease =
			directLeaseLayout &&
			pathIsWithin(
				result.gameRoot,
				result.leaseRoot,
				&leaseRelativeGameRoot
			) &&
			leaseRelativeGameRoot == "Game";
		std::string computedWitness;
		const bool computedWitnessMatches =
			gameRootMatchesLease &&
			contentLeaseSealWitness(
				result.gameRoot,
				computedWitness
			) &&
			computedWitness == result.leaseWitness;
		const bool markerMatches =
			computedWitnessMatches &&
			completedLeaseMarkerMatches(
				result.leaseRoot,
				result.leaseID,
				result.leaseAlgorithm,
				result.leaseIdentity,
				result.leaseWitnessAlgorithm,
				result.leaseWitness
			);
		std::string runtimeWitness;
		const bool runtimeWitnessValid =
			markerMatches &&
			contentLeaseRuntimeWitness(
				result.leaseRoot,
				result.gameRoot,
				computedWitness,
				runtimeWitness
			);
		result.leaseRootSealIntact =
			environmentValue("RPGMR_CONTENT_LEASE_SEALED") == "1" &&
			environmentValue("RPGMR_CONTENT_LEASE_SCHEMA_VERSION") == "1" &&
			!result.leaseID.empty() &&
			result.leaseAlgorithm == "rpgmr-game-content-v2" &&
			isLowercaseSHA256(result.leaseIdentity) &&
			result.leaseWitnessAlgorithm ==
				"rpgmr-content-lease-seal-witness-v1" &&
			isLowercaseSHA256(result.leaseWitness) &&
			permissionsSealed &&
			immutableSealed &&
			runtimeWitnessValid;
		if (result.leaseRootSealIntact)
			result.runtimeLeaseWitness = runtimeWitness;
		else if (result.liveAttestationEnabled)
		{
			std::string liveWitness;
			if (rootStat &&
			    liveGameRootRuntimeWitness(
				    result.gameRoot,
				    liveWitness
			    ))
				result.runtimeLeaseWitness = liveWitness;
			else
				result.liveAttestationEnabled = false;
		}
		return result;
	}

	std::string stablePath(const std::string &rawPath) const
	{
		if (rawPath.empty())
			return "";
		std::string relative;
		if (pathIsWithin(rawPath, gameRoot, &relative))
			return relative.empty() ? "$GAME" : "$GAME/" + relative;
		if (pathIsWithin(rawPath, runtimeRoot, &relative))
			return relative.empty() ? "$RUNTIME" : "$RUNTIME/" + relative;
		if (pathIsWithin(rawPath, helperRoot, &relative))
			return relative.empty() ? "$HELPER" : "$HELPER/" + relative;
		if (pathIsWithin(rawPath, saveRoot, &relative))
			return relative.empty() ? "$SAVE" : "$SAVE/" + relative;
		if (!rawPath.empty() && rawPath[0] == '/')
			return "$EXTERNAL/" + sha256String(rawPath);
		return rawPath;
	}

	std::string resolveGameRelative(const std::string &path) const
	{
		if (path.empty() || path[0] == '/')
			return path;
		return trimTrailingSlashes(gameRoot) + "/" + path;
	}
};

inline json5pp::value stringArray(const std::vector<std::string> &values)
{
	json5pp::value result = json5pp::array({});
	for (size_t i = 0; i < values.size(); ++i)
		result.as_array().push_back(values[i]);
	return result;
}

inline json5pp::value pathArray(
	const std::vector<std::string> &values,
	const PathContext &paths)
{
	json5pp::value result = json5pp::array({});
	for (size_t i = 0; i < values.size(); ++i)
		result.as_array().push_back(
			paths.stablePath(paths.resolveGameRelative(values[i]))
		);
	return result;
}

inline json5pp::value normalizedLaunchArguments(
	const std::vector<std::string> &values,
	const PathContext &paths)
{
	json5pp::value result = json5pp::array({});
	for (size_t i = 0; i < values.size(); ++i)
		result.as_array().push_back(
			!values[i].empty() && values[i][0] == '/'
				? paths.stablePath(values[i])
				: values[i]
		);
	return result;
}

inline json5pp::value normalizedRawValue(
	const json5pp::value &input,
	const PathContext &paths)
{
	if (input.is_object())
	{
		json5pp::value result = json5pp::object({});
		const json5pp::value::object_type &source = input.as_object();
		for (json5pp::value::object_type::const_iterator it = source.begin();
		     it != source.end(); ++it)
			result.as_object()[it->first] =
				normalizedRawValue(it->second, paths);
		return result;
	}
	if (input.is_array())
	{
		json5pp::value result = json5pp::array({});
		const json5pp::value::array_type &source = input.as_array();
		for (size_t i = 0; i < source.size(); ++i)
			result.as_array().push_back(
				normalizedRawValue(source[i], paths)
			);
		return result;
	}
	if (input.is_string())
	{
		const std::string value = input.as_string();
		return value.empty() || value[0] != '/'
			? json5pp::value(value)
			: json5pp::value(paths.stablePath(value));
	}
	if (input.is_integer())
		return json5pp::value(input.as_integer());
	if (input.is_number())
		return json5pp::value(input.as_number());
	if (input.is_boolean())
		return json5pp::value(input.as_boolean());
	return json5pp::value();
}

inline bool appendDirectoryInventory(
	const std::string &root,
	const std::string &relative,
	std::ostringstream &material,
	size_t &entryCount)
{
	if (++entryCount > 100000)
		return false;
	const std::string path =
		relative.empty() ? root : root + "/" + relative;
	struct stat status;
	if (lstat(path.c_str(), &status) != 0 || S_ISLNK(status.st_mode))
		return false;
	if (S_ISREG(status.st_mode))
	{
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
	DIR *directory = opendir(path.c_str());
	if (!directory)
		return false;
	std::vector<std::string> names;
	for (dirent *entry = readdir(directory); entry; entry = readdir(directory))
	{
		if (!std::strcmp(entry->d_name, ".") ||
		    !std::strcmp(entry->d_name, ".."))
			continue;
		names.push_back(entry->d_name);
	}
	closedir(directory);
	std::sort(names.begin(), names.end());
	for (size_t i = 0; i < names.size(); ++i)
	{
		const std::string child =
			relative.empty() ? names[i] : relative + "/" + names[i];
		if (!appendDirectoryInventory(root, child, material, entryCount))
			return false;
	}
	return true;
}

inline bool sha256Path(const std::string &path, std::string &digest)
{
	struct stat status;
	if (lstat(path.c_str(), &status) != 0 || S_ISLNK(status.st_mode))
		return false;
	if (S_ISREG(status.st_mode))
		return sha256File(path, digest);
	if (!S_ISDIR(status.st_mode))
		return false;
	std::ostringstream material;
	size_t entryCount = 0;
	if (!appendDirectoryInventory(
		trimTrailingSlashes(canonicalExistingPath(path)),
		"",
		material,
		entryCount
	))
		return false;
	digest = sha256String(material.str());
	return true;
}

inline json5pp::value dependencyRecord(
	const std::string &role,
	const std::string &rawPath,
	const PathContext &paths,
	bool consumedInput,
	bool &sealed,
	std::string &unsealedLabel)
{
	const std::string path = paths.resolveGameRelative(rawPath);
	const std::string stable = paths.stablePath(path);
	struct stat status;
	const bool exists = !path.empty() && lstat(path.c_str(), &status) == 0;
	std::string kind;
	std::string identity;
	sealed = false;
	unsealedLabel.clear();

	if (pathIsWithin(path, paths.gameRoot))
	{
		if (paths.leaseRootSealIntact ||
		    !paths.liveAttestationEnabled)
		{
			kind = "content_lease_v1";
			identity = paths.leaseIdentity;
			sealed = paths.leaseRootSealIntact;
		}
		else if (!exists && consumedInput)
		{
			kind = "consumed_absence_v1";
			identity = sha256String(stable + "\\0absent");
			sealed = true;
		}
		else if (
			trimTrailingSlashes(canonicalExistingPath(path)) ==
				trimTrailingSlashes(paths.gameRoot) &&
			!paths.runtimeLeaseWitness.empty()
		)
		{
			kind = "live_game_root_witness_v1";
			identity = paths.runtimeLeaseWitness;
			sealed = exists && S_ISDIR(status.st_mode);
		}
		else
		{
			kind = "live_game_input_sha256";
			sealed = exists && sha256Path(path, identity);
		}
	}
	else if (pathIsWithin(path, paths.runtimeRoot) ||
	         pathIsWithin(path, paths.helperRoot))
	{
		kind = pathIsWithin(path, paths.runtimeRoot)
			? "native_runtime_sha256"
			: "native_helper_sha256";
		sealed = exists && sha256Path(path, identity);
	}
	else if (consumedInput)
	{
		if (!exists)
		{
			kind = "consumed_absence_v1";
			identity = sha256String(stable + "\\0absent");
			sealed = true;
		}
		else
		{
			kind = "consumed_input_sha256";
			sealed = sha256Path(path, identity);
		}
	}
	else
	{
		kind = "external_unsealed";
		identity = exists ? "present" : "missing";
		sealed = false;
	}

	if (!sealed)
		unsealedLabel = role + ":" + stable;
	return json5pp::object({
		{"role", role},
		{"path", stable},
		{"exists", exists},
		{"sealKind", kind},
		{"sealIdentity", identity},
		{"sealed", sealed}
	});
}

inline void appendDependency(
	json5pp::value &dependencies,
	std::vector<std::string> &unsealed,
	const std::string &role,
	const std::string &path,
	const PathContext &paths,
	bool consumedInput = false)
{
	if (path.empty())
		return;
	bool sealed = false;
	std::string label;
	dependencies.as_array().push_back(
		dependencyRecord(
			role,
			path,
			paths,
			consumedInput,
			sealed,
			label
		)
	);
	if (!sealed)
		unsealed.push_back(label);
}

inline void appendRawAbsoluteDependencies(
	const json5pp::value &value,
	json5pp::value &dependencies,
	std::vector<std::string> &unsealed,
	const PathContext &paths,
	size_t &index)
{
	if (value.is_object())
	{
		const json5pp::value::object_type &object = value.as_object();
		for (json5pp::value::object_type::const_iterator it = object.begin();
		     it != object.end(); ++it)
			appendRawAbsoluteDependencies(
				it->second,
				dependencies,
				unsealed,
				paths,
				index
			);
		return;
	}
	if (value.is_array())
	{
		const json5pp::value::array_type &array = value.as_array();
		for (size_t i = 0; i < array.size(); ++i)
			appendRawAbsoluteDependencies(
				array[i],
				dependencies,
				unsealed,
				paths,
				index
			);
		return;
	}
	if (!value.is_string())
		return;
	const std::string path = value.as_string();
	if (path.empty() || path[0] != '/')
		return;
	appendDependency(
		dependencies,
		unsealed,
		"raw_absolute_" + std::to_string(index++),
		path,
		paths
	);
}

inline json5pp::value effectiveConfiguration(
	const Config &config,
	const PathContext &paths)
{
	json5pp::value renderer = json5pp::object({
		{"preferMetalRenderer", config.preferMetalRenderer},
		{"displayFPS", config.displayFPS},
		{"printFPS", config.printFPS},
		{"enableHires", config.enableHires},
		{"textureScalingFactor", config.textureScalingFactor},
		{"framebufferScalingFactor", config.framebufferScalingFactor},
		{"atlasScalingFactor", config.atlasScalingFactor},
		{"subImageFix", config.subImageFix},
		{"enableBlitting", config.enableBlitting},
		{"largeBitmapRegion32", config.largeBitmapRegion32},
		{"maxTextureSize", config.maxTextureSize},
		{"dumpAtlas", config.dumpAtlas}
	});
#ifdef MKXPZ_SSL
	renderer.as_object()["xbrzScalingFactor"] =
		config.xbrzScalingFactor;
#endif
	return json5pp::object({
		{"rgss", json5pp::object({
			{"version", config.rgssVersion},
			{"debugMode", config.debugMode},
			{"windowsConsole", config.winConsole},
			{"editorDebug", config.editor.debug},
			{"battleTest", config.editor.battleTest},
			{"customScript", paths.stablePath(
				paths.resolveGameRelative(config.customScript)
			)},
			{"useScriptNames", config.useScriptNames}
		})},
		{"renderer", renderer},
		{"pacing", json5pp::object({
			{"fixedFramerate", config.fixedFramerate},
			{"frameSkip", config.frameSkip},
			{"syncToRefreshrate", config.syncToRefreshrate},
			{"vsync", config.vsync}
		})},
		{"resolution", json5pp::object({
			{"defaultWidth", config.defScreenW},
			{"defaultHeight", config.defScreenH},
			{"gameWidth", config.gameScreenW},
			{"gameHeight", config.gameScreenH},
			{"windowScale", config.windowScale},
			{"windowTitle", config.windowTitle},
			{"fullscreen", config.fullscreen},
			{"resizable", config.winResizable},
			{"fixedAspectRatio", config.fixedAspectRatio}
		})},
		{"scaling", json5pp::object({
			{"smooth", config.smoothScaling},
			{"smoothDown", config.smoothScalingDown},
			{"bitmapSmooth", config.bitmapSmoothScaling},
			{"bitmapSmoothDown", config.bitmapSmoothScalingDown},
			{"mipmaps", config.smoothScalingMipmaps},
			{"bicubicSharpness", config.bicubicSharpness},
			{"integerActive", config.integerScaling.active},
			{"integerLastMile", config.integerScaling.lastMileScaling}
		})},
		{"paths", json5pp::object({
			{"gameFolder", paths.stablePath(config.gameFolder)},
			{"manualFolderSelect", config.manualFolderSelect},
			{"allowSymlinks", config.allowSymlinks},
			{"pathCache", config.pathCache},
			{"dataPathOrg", config.dataPathOrg},
			{"dataPathApp", config.dataPathApp},
			{"customDataPath", paths.stablePath(config.customDataPath)},
			{"iconPath", paths.stablePath(
				paths.resolveGameRelative(config.iconPath)
			)},
			{"execName", config.execName},
			{"titleLanguage", config.titleLanguage},
			{"configSource", paths.stablePath(config.configSourcePath)},
			{"gameINI", paths.stablePath(config.gameINIPath)},
			{"userConfig", paths.stablePath(config.userConfPath)}
		})},
		{"scripts", json5pp::object({
			{"gameArchive", paths.stablePath(
				paths.resolveGameRelative(config.game.scripts)
			)},
			{"gameTitle", config.game.title},
			{"launchArguments", normalizedLaunchArguments(
				config.launchArgs,
				paths
			)},
			{"preload", pathArray(config.preloadScripts, paths)},
			{"postload", pathArray(config.postloadScripts, paths)},
			{"rubyLoadpaths", pathArray(config.rubyLoadpaths, paths)},
			{"rtp", pathArray(config.rtps, paths)},
			{"patches", pathArray(config.patches, paths)}
		})},
		{"audio", json5pp::object({
			{"midiSoundFont", paths.stablePath(
				paths.resolveGameRelative(config.midi.soundFont)
			)},
			{"midiChorus", config.midi.chorus},
			{"midiReverb", config.midi.reverb},
			{"soundEffectSources", config.SE.sourceCount},
			{"bgmTracks", config.BGM.trackCount},
			{"outputLimiter", environmentValue("MKXPZ_AUDIO_OUTPUT_LIMITER")},
			{"effectResampler", environmentValue("MKXPZ_AUDIO_SE_RESAMPLER")},
			{"diagnostics", environmentValue("MKXPZ_AUDIO_DIAGNOSTICS")}
		})},
		{"network", json5pp::object({
			{"policy", environmentValue("RPGMR_NETWORK_POLICY")}
		})},
		{"fonts", json5pp::object({
			{"solid", stringArray(config.solidFonts)},
			{"substitutions", stringArray(config.fontSubs)},
			{"scale", static_cast<double>(config.fontScale)},
			{"kerning", config.fontKerning},
			{"hinting", config.fontHinting},
			{"heightReporting", config.fontHeightReporting},
			{"outlineCrop", config.fontOutlineCrop}
		})},
		{"runtime", json5pp::object({
			{"resetEnabled", config.enableReset},
			{"settingsEnabled", config.enableSettings},
			{"alternateFullscreen", config.anyAltToggleFS},
			{"jitEnabled", config.jit.enabled},
			{"jitVerbose", config.jit.verboseLevel},
			{"jitMaxCache", config.jit.maxCache},
			{"jitMinCalls", config.jit.minCalls},
			{"yjitEnabled", config.yjit.enabled},
			{"profile", environmentValue("MKXPZ_CERTIFIED_RUNTIME_PROFILE")},
			{"runnerVariant", environmentValue("MKXPZ_APPLE_RUNNER_VARIANT")},
			{"generatorVersion", environmentValue("MKXPZ_COMPAT_GENERATOR_VERSION")},
			{"contentLeaseIdentity", paths.leaseIdentity},
			{"contentLeaseSealVerified", paths.leaseRootSealIntact},
			{"contentLeaseWitnessAlgorithm", paths.leaseWitnessAlgorithm},
			{"liveGameInputsAttested",
				paths.liveAttestationEnabled}
		})},
		{"bindings", json5pp::object({
			{"a", config.kbActionNames.a},
			{"b", config.kbActionNames.b},
			{"c", config.kbActionNames.c},
			{"x", config.kbActionNames.x},
			{"y", config.kbActionNames.y},
			{"z", config.kbActionNames.z},
			{"l", config.kbActionNames.l},
			{"r", config.kbActionNames.r}
		})}
	});
}

inline Snapshot capture(const Config &config, const char *argv0)
{
	Snapshot result;
	const PathContext paths = PathContext::capture(config, argv0);
	result.runtimeLeaseWitness = paths.runtimeLeaseWitness;
	const json5pp::value normalizedRawConfig =
		normalizedRawValue(config.raw, paths);
	json5pp::value dependencies = json5pp::array({});
	/*
	 * The generated mkxp.json contains per-launch absolute working paths. Its
	 * raw byte hash would therefore make the product certificate change for
	 * every game UUID even though Config applied identical semantics. Attest
	 * the normalized map actually consumed by Config and independently
	 * require the source to be a real file under the private runtime root.
	 */
	struct stat configSourceStatus;
	const bool configSourceExists =
		!config.configSourcePath.empty() &&
		lstat(
			config.configSourcePath.c_str(),
			&configSourceStatus
		) == 0 &&
		S_ISREG(configSourceStatus.st_mode) &&
		!S_ISLNK(configSourceStatus.st_mode);
	const bool configSourceSealed =
		configSourceExists &&
		pathIsWithin(config.configSourcePath, paths.runtimeRoot);
	dependencies.as_array().push_back(json5pp::object({
		{"role", "primary_config"},
		{"path", paths.stablePath(config.configSourcePath)},
		{"exists", configSourceExists},
		{"sealKind", "applied_config_semantics_v1"},
		{"sealIdentity", sha256String(
			normalizedRawConfig.stringify()
		)},
		{"sealed", configSourceSealed}
	}));
	if (!configSourceSealed)
		result.unsealedExternalDependencies.push_back(
			"primary_config:" +
				paths.stablePath(config.configSourcePath)
		);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"game_root",
		config.gameFolder,
		paths
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"game_ini",
		config.gameINIPath,
		paths,
		true
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"user_config",
		config.userConfPath,
		paths,
		true
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"game_scripts",
		config.game.scripts,
		paths
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"custom_script",
		config.customScript,
		paths
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"icon",
		config.iconPath,
		paths
	);
	appendDependency(
		dependencies,
		result.unsealedExternalDependencies,
		"midi_soundfont",
		config.midi.soundFont,
		paths
	);
	for (size_t i = 0; i < config.preloadScripts.size(); ++i)
		appendDependency(
			dependencies,
			result.unsealedExternalDependencies,
			"preload_" + std::to_string(i),
			config.preloadScripts[i],
			paths
		);
	for (size_t i = 0; i < config.postloadScripts.size(); ++i)
		appendDependency(
			dependencies,
			result.unsealedExternalDependencies,
			"postload_" + std::to_string(i),
			config.postloadScripts[i],
			paths
		);
	for (size_t i = 0; i < config.rtps.size(); ++i)
		appendDependency(
			dependencies,
			result.unsealedExternalDependencies,
			"rtp_" + std::to_string(i),
			config.rtps[i],
			paths
		);
	for (size_t i = 0; i < config.patches.size(); ++i)
		appendDependency(
			dependencies,
			result.unsealedExternalDependencies,
			"patch_" + std::to_string(i),
			config.patches[i],
			paths
		);
	for (size_t i = 0; i < config.rubyLoadpaths.size(); ++i)
		appendDependency(
			dependencies,
			result.unsealedExternalDependencies,
			"ruby_loadpath_" + std::to_string(i),
			config.rubyLoadpaths[i],
			paths
		);
	size_t rawAbsoluteIndex = 0;
	appendRawAbsoluteDependencies(
		config.raw,
		dependencies,
		result.unsealedExternalDependencies,
		paths,
		rawAbsoluteIndex
	);

	std::sort(
		result.unsealedExternalDependencies.begin(),
		result.unsealedExternalDependencies.end()
	);
	result.unsealedExternalDependencies.erase(
		std::unique(
			result.unsealedExternalDependencies.begin(),
			result.unsealedExternalDependencies.end()
		),
		result.unsealedExternalDependencies.end()
	);
	result.allExternalDependenciesSealed =
		result.unsealedExternalDependencies.empty();
	json5pp::value unsealed = json5pp::array({});
	for (size_t i = 0; i < result.unsealedExternalDependencies.size(); ++i)
		unsealed.as_array().push_back(
			result.unsealedExternalDependencies[i]
		);
	json5pp::value root = json5pp::object({
		{"schemaVersion", schemaVersion},
		{"fingerprintAlgorithm", fingerprintAlgorithm},
		{"rawConfig", normalizedRawConfig},
		{"effective", effectiveConfiguration(config, paths)},
		{"dependencies", dependencies},
		{"allExternalDependenciesSealed",
			result.allExternalDependenciesSealed},
		{"unsealedExternalDependencies", unsealed}
	});
	result.canonicalJSON = root.stringify();
	if (result.canonicalJSON.size() > maximumCanonicalBytes)
	{
		result.allExternalDependenciesSealed = false;
		result.unsealedExternalDependencies.push_back(
			"canonical_snapshot:oversized"
		);
		json5pp::value failure = json5pp::object({
			{"schemaVersion", schemaVersion},
			{"fingerprintAlgorithm", fingerprintAlgorithm},
			{"rawConfig", json5pp::object({})},
			{"effective", json5pp::object({})},
			{"dependencies", json5pp::array({})},
			{"allExternalDependenciesSealed", false},
			{"unsealedExternalDependencies", json5pp::array({
				"canonical_snapshot:oversized"
			})}
		});
		result.canonicalJSON = failure.stringify();
	}
	result.sha256 = sha256String(result.canonicalJSON);
	return result;
}

inline std::string base64Encode(const unsigned char *bytes, size_t length)
{
	static const char alphabet[] =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	std::string result;
	result.reserve(((length + 2) / 3) * 4);
	for (size_t i = 0; i < length; i += 3)
	{
		const unsigned int a = bytes[i];
		const unsigned int b = i + 1 < length ? bytes[i + 1] : 0;
		const unsigned int c = i + 2 < length ? bytes[i + 2] : 0;
		const unsigned int triple = (a << 16) | (b << 8) | c;
		result.push_back(alphabet[(triple >> 18) & 0x3f]);
		result.push_back(alphabet[(triple >> 12) & 0x3f]);
		result.push_back(
			i + 1 < length ? alphabet[(triple >> 6) & 0x3f] : '='
		);
		result.push_back(
			i + 2 < length ? alphabet[triple & 0x3f] : '='
		);
	}
	return result;
}

} /* namespace RuntimeConfigAttestation */

#endif /* __APPLE__ && MKXPZ_BUILD_XCODE */

#endif /* RUNTIME_CONFIG_ATTESTATION_H */
