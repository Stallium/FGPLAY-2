#include "binding/rpgmr-script-normalizer.h"

#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace
{

const char kContext[] =
    "def pbGetFileChar(file)\n"
    "  file=canonicalize(file)\n"
    "  if !(safeExists?(\"./Game.rgssad\") || safeExists?(\"./Game.rgss2a\"))\n"
    "    return nil if !safeExists?(file)\n"
    "    begin";
const char kGuard[] = "    return nil if File.directory?(file)";

void require(bool condition, const char *message)
{
    if (condition)
        return;

    std::cerr << "FAIL: " << message << std::endl;
    std::exit(1);
}

std::size_t countExact(const std::string &source, const std::string &needle)
{
    std::size_t count = 0;
    std::size_t offset = 0;
    while ((offset = source.find(needle, offset)) != std::string::npos)
    {
        ++count;
        offset += needle.size();
    }
    return count;
}

std::size_t countCRLF(const std::string &source)
{
    return countExact(source, "\r\n");
}

std::size_t countBareLF(const std::string &source)
{
    std::size_t count = 0;
    for (std::size_t index = 0; index < source.size(); ++index)
    {
        if (source[index] == '\n' &&
            (index == 0 || source[index - 1] != '\r'))
        {
            ++count;
        }
    }
    return count;
}

bool applyProbeV2(std::string &source)
{
    if (source.find(kGuard) != std::string::npos)
        return false;

    std::string normalized = source;
    const std::string context(kContext);
    const std::size_t insertionOffset = context.rfind("    begin");
    if (!rpgmrScriptNormalizer::insertLineBeforeSingleExactContext(
            normalized,
            context,
            insertionOffset,
            kGuard) ||
        countExact(normalized, kGuard) != 1)
    {
        return false;
    }

    source.swap(normalized);
    return true;
}

std::string readFile(const char *path)
{
    std::ifstream stream(path, std::ios::binary);
    require(stream.good(), "could not read binding source");
    return std::string(
        std::istreambuf_iterator<char>(stream),
        std::istreambuf_iterator<char>());
}

} // namespace

int main(int argc, char **argv)
{
    const std::string binding = readFile("binding/binding-mri.cpp");
    require(
        binding.find("\"realidea_graphics_directory_probe_v2;\"") !=
            std::string::npos,
        "native manifest omits v2 capability");
    require(
        binding.find("scriptIndex != 50") != std::string::npos &&
            binding.find("std::strcmp(scriptName, \"SpriteWindow\")") !=
                std::string::npos,
        "SpriteWindow index/name gate changed");
    require(
        binding.find("std::strcmp(profile, \"pokemon_realidea\")") !=
            std::string::npos,
        "Realidea profile gate changed");
    require(
        binding.find(
            "ce2633916ae0baa90ee7c9e6caa4f03008712186b5b632461e3a56da8ff85e67") !=
            std::string::npos,
        "certified SpriteWindow SHA changed");
    require(
        binding.find(
            "RGSS Script normalization: SpriteWindow "
            "realidea_graphics_directory_probe_v2") != std::string::npos,
        "v2 normalization marker missing");
    require(
        countExact(
            binding,
            "Certified Realidea SpriteWindow normalization failed:") == 3,
        "SpriteWindow hash, guard, and context rejection paths are not fail closed");
    require(
        binding.find("realideaGraphicsProbeApplications") !=
                std::string::npos &&
            binding.find(
                "Certified Realidea SpriteWindow normalization ") !=
                std::string::npos &&
            binding.find("failed: script missing or moved") !=
                std::string::npos &&
            binding.find(
                "realideaGraphicsProbeApplications != 1") !=
                std::string::npos,
        "script-array loading does not require exactly one SpriteWindow v2 "
        "application before Main");

    // The certified 117,838-byte SpriteWindow script contains exactly 22
    // CRLF pairs and 4,691 bare LFs. Its pbGetFileChar body uses bare LF even
    // though other regions use CRLF. Reproduce that byte distribution around
    // the exact real body without copying the game's remaining source.
    std::string realMixedFixture;
    for (std::size_t index = 0; index < 22; ++index)
        realMixedFixture += "# certified-crlf\r\n";
    realMixedFixture += kContext;
    realMixedFixture += "\n";
    for (std::size_t index = 0; index < 4686; ++index)
        realMixedFixture += "# certified-lf\n";
    require(countCRLF(realMixedFixture) == 22, "mixed fixture CRLF count changed");
    require(countBareLF(realMixedFixture) == 4691, "mixed fixture LF count changed");

    const std::string originalRealMixedFixture = realMixedFixture;
    require(applyProbeV2(realMixedFixture), "real mixed fixture was rejected");
    require(
        countExact(realMixedFixture, kGuard) == 1,
        "real mixed fixture did not receive exactly one guard");
    require(
        countCRLF(realMixedFixture) == 22 &&
            countBareLF(realMixedFixture) == 4692,
        "guard did not preserve the target LF convention");
    std::string reconstructed = realMixedFixture;
    const std::size_t insertedGuard = reconstructed.find(kGuard);
    reconstructed.erase(insertedGuard, std::string(kGuard).size() + 1);
    require(
        reconstructed == originalRealMixedFixture,
        "normalizer changed bytes outside the inserted guard");

    std::string crlfContext(kContext);
    std::size_t newline = 0;
    while ((newline = crlfContext.find('\n', newline)) != std::string::npos)
    {
        crlfContext.replace(newline, 1, "\r\n");
        newline += 2;
    }
    require(applyProbeV2(crlfContext), "CRLF context was rejected");
    require(
        crlfContext.find(std::string(kGuard) + "\r\n    begin") !=
            std::string::npos,
        "guard did not inherit CRLF");

    std::string mixedContext(kContext);
    const std::size_t firstNewline = mixedContext.find('\n');
    mixedContext.replace(firstNewline, 1, "\r\n");
    const std::size_t beforeBegin = mixedContext.rfind("\n    begin");
    mixedContext.replace(beforeBegin, 1, "\r\n");
    require(applyProbeV2(mixedContext), "line-by-line mixed context was rejected");
    require(
        mixedContext.find(std::string(kGuard) + "\r\n    begin") !=
            std::string::npos,
        "mixed context guard did not inherit local CRLF");

    std::string duplicate = std::string(kContext) + "\n" + kContext;
    const std::string originalDuplicate = duplicate;
    require(!applyProbeV2(duplicate), "duplicate context did not fail closed");
    require(duplicate == originalDuplicate, "duplicate rejection mutated source");

    std::string drifted(kContext);
    drifted.replace(drifted.find("file=canonicalize"), 17, "file = canonicalize");
    const std::string originalDrifted = drifted;
    require(!applyProbeV2(drifted), "context drift did not fail closed");
    require(drifted == originalDrifted, "context drift rejection mutated source");

    std::string alreadyGuarded(kContext);
    alreadyGuarded.insert(
        alreadyGuarded.rfind("    begin"),
        std::string(kGuard) + "\n");
    const std::string originalGuarded = alreadyGuarded;
    require(!applyProbeV2(alreadyGuarded), "pre-patched source was accepted");
    require(alreadyGuarded == originalGuarded, "pre-patched rejection mutated source");

    if (argc == 2)
    {
        std::string certifiedSource = readFile(argv[1]);
        require(
            certifiedSource.size() == 117838,
            "certified SpriteWindow byte length changed");
        require(
            countCRLF(certifiedSource) == 22 &&
                countBareLF(certifiedSource) == 4691,
            "certified SpriteWindow mixed newline shape changed");
        const std::string originalCertifiedSource = certifiedSource;
        require(
            applyProbeV2(certifiedSource),
            "certified SpriteWindow source was rejected");
        require(
            countExact(certifiedSource, kGuard) == 1,
            "certified SpriteWindow did not receive exactly one guard");
        const std::size_t certifiedGuard = certifiedSource.find(kGuard);
        certifiedSource.erase(
            certifiedGuard,
            std::string(kGuard).size() + 1);
        require(
            certifiedSource == originalCertifiedSource,
            "certified SpriteWindow bytes changed outside the guard");
    }
    else
    {
        require(argc == 1, "expected zero or one fixture path");
    }

    std::cout << "OK: test_realidea_graphics_directory_probe.cpp passed"
              << std::endl;
    return 0;
}
