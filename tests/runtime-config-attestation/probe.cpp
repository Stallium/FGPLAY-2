#define MKXPZ_BUILD_XCODE 1

#include "../../src/runtime_config_attestation.h"

#include <cassert>
#include <fstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

namespace
{

void writeFile(const std::string &path, const std::string &contents)
{
	std::ofstream output(path.c_str(), std::ios::out | std::ios::binary);
	assert(output);
	output.write(contents.data(), contents.size());
	output.close();
	assert(output.good());
}

void sealPath(const std::string &path, mode_t mode)
{
	assert(chmod(path.c_str(), mode) == 0);
	assert(chflags(path.c_str(), UF_IMMUTABLE) == 0);
}

void unsealPath(const std::string &path, mode_t mode)
{
	assert(chflags(path.c_str(), 0) == 0);
	assert(chmod(path.c_str(), mode) == 0);
}

void removeLeaseFixture(
	const std::string &leaseRoot,
	const std::string &filename)
{
	const std::string gameRoot = leaseRoot + "/Game";
	const std::string file = gameRoot + "/" + filename;
	unsealPath(file, 0600);
	unsealPath(gameRoot, 0700);
	assert(unlink(file.c_str()) == 0);
	const std::string marker =
		leaseRoot + "/.rpgmr-content-lease-v1.json";
	if (unlink(marker.c_str()) != 0)
		assert(errno == ENOENT);
	assert(rmdir(gameRoot.c_str()) == 0);
	assert(rmdir(leaseRoot.c_str()) == 0);
}

} /* namespace */

int main(int argc, char *argv[])
{
	using namespace RuntimeConfigAttestation;
	if (argc == 3)
	{
		std::string observed;
		if (!contentLeaseSealWitness(argv[1], observed))
			return 2;
		return observed == argv[2] ? 0 : 3;
	}
	assert(argc == 1);
	assert(schemaVersion == 1);
	assert(std::string(fingerprintAlgorithm) ==
	       "rpgmr-native-runtime-config-v1");
	assert(sha256String("abc") ==
	       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
	assert(base64Encode(
		reinterpret_cast<const unsigned char *>("attest"),
		6
	) == "YXR0ZXN0");
	assert(isLowercaseSHA256(std::string(64, 'a')));
	assert(!isLowercaseSHA256(std::string(64, 'A')));

	PathContext paths;
	paths.gameRoot = "/private/lease/Game";
	paths.runtimeRoot = "/private/runtime";
	paths.helperRoot = "/Applications/Runner.app";
	paths.saveRoot = "/private/save";
	assert(paths.stablePath("/private/lease/Game/Data/Scripts.rxdata") ==
	       "$GAME/Data/Scripts.rxdata");
	assert(paths.stablePath("/private/runtime/compatibility/a.rb") ==
	       "$RUNTIME/compatibility/a.rb");
	assert(paths.stablePath("/Applications/Runner.app/Contents/a") ==
	       "$HELPER/Contents/a");
	assert(paths.stablePath("/private/save/Save01.rxdata") ==
	       "$SAVE/Save01.rxdata");
	assert(paths.stablePath("/outside/plugin.so").find("$EXTERNAL/") == 0);

	json5pp::value raw = json5pp::object({
		{"gameFolder", "/private/lease/Game"},
		{"nested", json5pp::array({
			"/private/runtime/a.rb",
			"literal"
		})}
	});
	const std::string first = normalizedRawValue(raw, paths).stringify();
	const std::string second = normalizedRawValue(raw, paths).stringify();
	assert(first == second);
	assert(first.find("/private/") == std::string::npos);
	assert(first.find("$GAME") != std::string::npos);
	assert(first.find("$RUNTIME/a.rb") != std::string::npos);

	char temporaryTemplate[] =
		"/tmp/rpgmr-native-config-witness-XXXXXX";
	char *temporaryPath = mkdtemp(temporaryTemplate);
	assert(temporaryPath);
	const std::string parent(temporaryPath);
	const std::string liveGame = parent + "/LiveGame";
	assert(mkdir(liveGame.c_str(), 0700) == 0);
	const std::string liveScript = liveGame + "/Scripts.rxdata";
	writeFile(liveScript, "live-script-v1");
	PathContext livePaths;
	livePaths.gameRoot = canonicalExistingPath(liveGame);
	livePaths.liveAttestationEnabled = true;
	assert(liveGameRootRuntimeWitness(
		liveGame,
		livePaths.runtimeLeaseWitness
	));
	assert(isLowercaseSHA256(livePaths.runtimeLeaseWitness));
	bool liveRootSealed = false;
	std::string liveRootUnsealed;
	json5pp::value liveRootDependency = dependencyRecord(
		"game_root",
		liveGame,
		livePaths,
		false,
		liveRootSealed,
		liveRootUnsealed
	);
	assert(liveRootSealed);
	assert(liveRootUnsealed.empty());
	assert(
		liveRootDependency.as_object()["sealKind"].as_string() ==
			"live_game_root_witness_v1"
	);
	bool liveScriptSealed = false;
	std::string liveScriptUnsealed;
	json5pp::value liveScriptDependency = dependencyRecord(
		"game_scripts",
		liveScript,
		livePaths,
		false,
		liveScriptSealed,
		liveScriptUnsealed
	);
	assert(liveScriptSealed);
	assert(liveScriptUnsealed.empty());
	assert(
		liveScriptDependency.as_object()["sealKind"].as_string() ==
			"live_game_input_sha256"
	);
	const std::string firstLiveScriptIdentity =
		liveScriptDependency.as_object()["sealIdentity"].as_string();
	writeFile(liveScript, "live-script-v2");
	bool changedLiveScriptSealed = false;
	std::string changedLiveScriptUnsealed;
	json5pp::value changedLiveScriptDependency = dependencyRecord(
		"game_scripts",
		liveScript,
		livePaths,
		false,
		changedLiveScriptSealed,
		changedLiveScriptUnsealed
	);
	assert(changedLiveScriptSealed);
	assert(
		changedLiveScriptDependency
			.as_object()["sealIdentity"].as_string() !=
			firstLiveScriptIdentity
	);
	const std::string lease = parent + "/content-lease";
	const std::string game = lease + "/Game";
	assert(mkdir(lease.c_str(), 0700) == 0);
	assert(mkdir(game.c_str(), 0700) == 0);
	const std::string script = game + "/script.rb";
	writeFile(script, "safe-v1");
	sealPath(script, 0400);
	sealPath(game, 0500);

	std::string originalWitness;
	std::string repeatedWitness;
	assert(contentLeaseSealWitness(game, originalWitness));
	assert(contentLeaseSealWitness(game, repeatedWitness));
	assert(isLowercaseSHA256(originalWitness));
	assert(originalWitness == repeatedWitness);

	const std::string leaseID =
		"01234567-89ab-cdef-0123-456789abcdef";
	const std::string identity(64, 'a');
	const std::string marker =
		"{\"gameRootRelativePath\":\"Game\","
		"\"identityAlgorithm\":\"rpgmr-game-content-v2\","
		"\"identityDigest\":\"" + identity + "\","
		"\"leaseDirectoryName\":\"content-lease\","
		"\"leaseID\":\"01234567-89AB-CDEF-0123-456789ABCDEF\","
		"\"schemaVersion\":1,"
		"\"sealWitnessAlgorithm\":"
		"\"rpgmr-content-lease-seal-witness-v1\","
		"\"sealWitnessDigest\":\"" + originalWitness + "\"}";
	writeFile(
		lease + "/.rpgmr-content-lease-v1.json",
		marker
	);
	std::string originalRuntimeWitness;
	assert(contentLeaseRuntimeWitness(
		lease,
		game,
		originalWitness,
		originalRuntimeWitness
	));
	assert(isLowercaseSHA256(originalRuntimeWitness));
	const std::string replacementMarker =
		lease + "/.rpgmr-content-lease-v1.json.replacement";
	writeFile(replacementMarker, marker);
	assert(rename(
		replacementMarker.c_str(),
		(lease + "/.rpgmr-content-lease-v1.json").c_str()
	) == 0);
	std::string replacedMarkerRuntimeWitness;
	assert(contentLeaseRuntimeWitness(
		lease,
		game,
		originalWitness,
		replacedMarkerRuntimeWitness
	));
	assert(replacedMarkerRuntimeWitness != originalRuntimeWitness);

	/* The lease root intentionally stays writable. A same-user replacement of
	 * that outer directory by a symlink to the exact original tree must fail
	 * before any comparison can accept it. */
	const std::string originalLease = parent + "/content-lease-original";
	assert(rename(lease.c_str(), originalLease.c_str()) == 0);
	assert(symlink(originalLease.c_str(), lease.c_str()) == 0);
	std::string symlinkRuntimeWitness;
	assert(!contentLeaseRuntimeWitness(
		lease,
		game,
		originalWitness,
		symlinkRuntimeWitness
	));
	assert(unlink(lease.c_str()) == 0);

	assert(mkdir(lease.c_str(), 0700) == 0);
	assert(mkdir(game.c_str(), 0700) == 0);
	/* The bytes are intentionally identical. A replacement clone still has
	 * different inodes/ctimes and therefore cannot inherit the old witness. */
	writeFile(script, "safe-v1");
	sealPath(script, 0400);
	sealPath(game, 0500);
	std::string replacementWitness;
	assert(contentLeaseSealWitness(game, replacementWitness));
	assert(replacementWitness != originalWitness);

	writeFile(
		lease + "/.rpgmr-content-lease-v1.json",
		marker
	);
	assert(completedLeaseMarkerMatches(
		lease,
		leaseID,
		"rpgmr-game-content-v2",
		identity,
		"rpgmr-content-lease-seal-witness-v1",
		originalWitness
	));
	assert(replacementWitness != originalWitness);
	std::string replacementRuntimeWitness;
	assert(contentLeaseRuntimeWitness(
		lease,
		game,
		replacementWitness,
		replacementRuntimeWitness
	));
	assert(replacementRuntimeWitness != originalRuntimeWitness);

	removeLeaseFixture(lease, "script.rb");
	removeLeaseFixture(originalLease, "script.rb");
	assert(unlink(liveScript.c_str()) == 0);
	assert(rmdir(liveGame.c_str()) == 0);
	assert(rmdir(parent.c_str()) == 0);
	return 0;
}
