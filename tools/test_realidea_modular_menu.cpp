#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace
{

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

bool replaceExactCount(std::string &source,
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

bool normalizeMenu(std::string &source)
{
    std::string normalized = source;
    if (!replaceExactCount(normalized, "proc{ return ", "proc{ ", 22) ||
        !replaceExactCount(normalized, "      return\n", "      next\n", 2))
    {
        return false;
    }
    source.swap(normalized);
    return true;
}

std::string readFile(const char *path)
{
    std::ifstream stream(path, std::ios::binary);
    require(stream.good(), "could not read source");
    return std::string(
        std::istreambuf_iterator<char>(stream),
        std::istreambuf_iterator<char>());
}

} // namespace

int main(int argc, char **argv)
{
    const std::string binding = readFile("binding/binding-mri.cpp");
    require(
        binding.find("\"realidea_modular_menu_proc_return_v1;\"") !=
            std::string::npos,
        "native manifest omits Modular_Menu capability");
    require(
        binding.find("static bool normalizeRealideaModularMenu") !=
            std::string::npos,
        "Modular_Menu normalizer is missing");
    require(
        binding.find("scriptIndex != 186") != std::string::npos &&
            binding.find("std::strcmp(scriptName, \"Modular_Menu\")") !=
                std::string::npos,
        "Modular_Menu index/name gate changed");
    require(
        binding.find(
            "f66917088bfe7fab347a9306f46f5148e46d73585fc4176856e4b0aacc66a038") !=
            std::string::npos,
        "certified Modular_Menu SHA changed");
    require(
        binding.find("realideaModularMenuApplications != 1") !=
            std::string::npos,
        "script-array loading does not require one Modular_Menu application");
    require(
        countExact(
            binding,
            "Certified Realidea Modular_Menu normalization failed:") == 2,
        "Modular_Menu hash/occurrence rejection paths are not fail closed");
    require(
        binding.find("Certified Realidea Modular_Menu normalization ") !=
                std::string::npos &&
            binding.find("failed: script missing or moved") != std::string::npos,
        "script-array position rejection is missing");

    std::string fixture;
    for (std::size_t index = 0; index < 22; ++index)
        fixture += "entry = proc{ return condition }\n";
    fixture += "action = proc do\n      return\nend\n";
    fixture += "action = proc do\n      return\nend\n";
    const std::string originalFixture = fixture;
    require(normalizeMenu(fixture), "certified-shape fixture was rejected");
    require(
        countExact(fixture, "proc{ return ") == 0 &&
            countExact(fixture, "proc{ condition }") == 22,
        "availability callbacks were not normalized exactly");
    require(
        countExact(fixture, "      next\n") == 2,
        "stored action returns were not converted to Proc-local exits");

    std::string reconstructed = fixture;
    require(
        replaceExactCount(reconstructed, "proc{ ", "proc{ return ", 22) &&
            replaceExactCount(
                reconstructed, "      next\n", "      return\n", 2),
        "normalized fixture could not be reconstructed");
    require(
        reconstructed == originalFixture,
        "normalizer changed bytes outside the certified replacements");

    std::string missing = originalFixture;
    missing.erase(missing.find("proc{ return "), std::string("proc{ return ").size());
    const std::string originalMissing = missing;
    require(!normalizeMenu(missing), "21-callback fixture did not fail closed");
    require(missing == originalMissing, "failed normalization mutated source");

    std::string duplicate = originalFixture + "entry = proc{ return condition }\n";
    const std::string originalDuplicate = duplicate;
    require(!normalizeMenu(duplicate), "23-callback fixture did not fail closed");
    require(duplicate == originalDuplicate, "duplicate rejection mutated source");

    if (argc == 2)
    {
        std::string certifiedSource = readFile(argv[1]);
        require(
            certifiedSource.size() == 28439,
            "certified Modular_Menu byte length changed");
        require(
            countExact(certifiedSource, "proc{ return ") == 22 &&
                countExact(certifiedSource, "      return\n") == 2,
            "certified Modular_Menu occurrence shape changed");
        const std::string originalCertifiedSource = certifiedSource;
        require(
            normalizeMenu(certifiedSource),
            "certified Modular_Menu source was rejected");
        require(
            certifiedSource.size() == 28281,
            "normalized Modular_Menu byte length changed");
        require(
            countExact(certifiedSource, "proc{ return ") == 0 &&
                countExact(certifiedSource, "      next\n") == 2,
            "certified Modular_Menu was not transformed exactly");
        require(
            originalCertifiedSource.size() - certifiedSource.size() == 158,
            "certified normalization changed an unexpected byte count");
    }
    else
    {
        require(argc == 1, "expected zero or one certified source path");
    }

    std::cout << "OK: test_realidea_modular_menu.cpp passed" << std::endl;
    return 0;
}
