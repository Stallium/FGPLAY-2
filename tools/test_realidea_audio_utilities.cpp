#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace
{

const char kTarget[] = "file.read(1)[0]";
const char kReplacement[] = "file.read(1).unpack(\"C\")[0]";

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

bool replaceExactCount(
    std::string &source,
    const std::string &needle,
    const std::string &replacement,
    std::size_t expectedCount)
{
    if (countExact(source, needle) != expectedCount)
        return false;

    std::size_t offset = 0;
    while ((offset = source.find(needle, offset)) != std::string::npos)
    {
        source.replace(offset, needle.size(), replacement);
        offset += replacement.size();
    }
    return true;
}

bool applyAudioV2(std::string &source)
{
    return replaceExactCount(source, kTarget, kReplacement, 5);
}

std::string fixtureWithOccurrences(std::size_t count)
{
    std::string source = "def certified_audio_fixture(file)\n";
    for (std::size_t index = 0; index < count; ++index)
    {
        source += "  value";
        source += static_cast<char>('0' + index);
        source += " = ";
        source += kTarget;
        source += "\n";
    }
    source += "end\n";
    return source;
}

std::string readFile(const char *path)
{
    std::ifstream stream(path, std::ios::binary);
    require(stream.good(), "could not read fixture or binding source");
    return std::string(
        std::istreambuf_iterator<char>(stream),
        std::istreambuf_iterator<char>());
}

} // namespace

int main(int argc, char **argv)
{
    const std::string binding = readFile("binding/binding-mri.cpp");
    const std::size_t functionStart =
        binding.find("static bool normalizeRealideaAudioUtilities");
    const std::size_t functionEnd =
        binding.find(
            "static bool normalizeRealideaGraphicsDirectoryProbe",
            functionStart);
    require(
        functionStart != std::string::npos &&
            functionEnd != std::string::npos &&
            functionEnd > functionStart,
        "AudioUtilities normalizer could not be isolated");
    const std::string normalizer =
        binding.substr(functionStart, functionEnd - functionStart);

    require(
        binding.find("\"realidea_audio_utilities_byte_read_v2;\"") !=
            std::string::npos,
        "native manifest omits AudioUtilities v2 capability");
    require(
        normalizer.find("scriptIndex != 46") != std::string::npos &&
            normalizer.find(
                "std::strcmp(scriptName, \"AudioUtilities\")") !=
                std::string::npos &&
            normalizer.find("isCertifiedRealideaProfile()") !=
                std::string::npos &&
            binding.find(
                "std::strcmp(profile, \"pokemon_realidea\")") !=
                std::string::npos,
        "certified profile, index, or script-name gate changed");
    require(
        normalizer.find(
            "d00c066a619a0ec8e89cce5cba1a19f29a3143c9bcd583931628aa82e57045c6") !=
            std::string::npos,
        "certified AudioUtilities SHA changed");
    require(
        normalizer.find(kTarget) != std::string::npos &&
            normalizer.find("file.read(1).unpack(\\\"C\\\")[0]") !=
                std::string::npos,
        "closed byte-read transformation changed");
    require(
        countExact(
            normalizer,
            "Certified Realidea AudioUtilities normalization failed:") == 2,
        "AudioUtilities rejection paths are not fail closed");

    const std::size_t protectedStart = normalizer.find("static const char expectedHash");
    const std::size_t protectedEnd = normalizer.find(
        "RGSS Script normalization: AudioUtilities",
        protectedStart);
    require(
        protectedStart != std::string::npos &&
            protectedEnd != std::string::npos &&
            protectedEnd > protectedStart,
        "protected AudioUtilities normalization region changed");
    const std::string protectedRegion =
        normalizer.substr(protectedStart, protectedEnd - protectedStart);
    require(
        countExact(protectedRegion, "throw Exception(") == 2,
        "a protected rejection does not throw");
    require(
        protectedRegion.find("return false;") == std::string::npos,
        "a protected rejection can execute the original script");
    require(
        binding.find("realideaAudioUtilitiesApplications") !=
                std::string::npos &&
            binding.find(
                "Certified Realidea AudioUtilities normalization ") !=
                std::string::npos &&
            binding.find("failed: script missing or moved") !=
                std::string::npos &&
            binding.find(
                "realideaAudioUtilitiesApplications != 1") !=
                std::string::npos,
        "script-array loading does not require exactly one AudioUtilities v2 "
        "application before Main");

    std::string valid = fixtureWithOccurrences(5);
    const std::string originalValid = valid;
    require(applyAudioV2(valid), "five-read fixture was rejected");
    require(
        countExact(valid, kTarget) == 0 &&
            countExact(valid, kReplacement) == 5,
        "five-read fixture was not transformed exactly");
    std::string reconstructed = valid;
    require(
        replaceExactCount(reconstructed, kReplacement, kTarget, 5),
        "transformed fixture could not be reconstructed");
    require(
        reconstructed == originalValid,
        "transformation changed bytes outside the five reads");

    std::string missing = fixtureWithOccurrences(4);
    const std::string originalMissing = missing;
    require(!applyAudioV2(missing), "four-read fixture did not fail closed");
    require(missing == originalMissing, "four-read rejection mutated source");

    std::string duplicate = fixtureWithOccurrences(6);
    const std::string originalDuplicate = duplicate;
    require(!applyAudioV2(duplicate), "six-read fixture did not fail closed");
    require(duplicate == originalDuplicate, "six-read rejection mutated source");

    if (argc == 2)
    {
        std::string certifiedSource = readFile(argv[1]);
        require(
            certifiedSource.size() == 37020,
            "certified AudioUtilities byte length changed");
        require(
            countExact(certifiedSource, kTarget) == 5,
            "certified AudioUtilities read count changed");
        const std::string originalCertifiedSource = certifiedSource;
        require(
            applyAudioV2(certifiedSource),
            "certified AudioUtilities source was rejected");
        require(
            countExact(certifiedSource, kTarget) == 0 &&
                countExact(certifiedSource, kReplacement) == 5,
            "certified AudioUtilities source was not transformed exactly");
        require(
            replaceExactCount(certifiedSource, kReplacement, kTarget, 5),
            "certified AudioUtilities source could not be reconstructed");
        require(
            certifiedSource == originalCertifiedSource,
            "certified source changed outside the five byte reads");
    }
    else
    {
        require(argc == 1, "expected zero or one fixture path");
    }

    std::cout << "OK: test_realidea_audio_utilities.cpp passed" << std::endl;
    return 0;
}
