#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>

namespace
{

const char kFgetbNeedle[] = "      ret=i || 0\n";
const char kFgetbReplacement[] =
    "      ret=i || 0\n"
    "      ret=ret.unpack(\"C\")[0] if ret.is_a?(String)\n";
const char kWideNeedle[] = "      break if !i\n";
const char kWideReplacement[] =
    "      break if !i\n"
    "      i=i.unpack(\"C\")[0] if i.is_a?(String)\n";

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

bool applyByteReadersV1(std::string &source)
{
    std::string normalized = source;
    if (!replaceExactCount(
            normalized, kFgetbNeedle, kFgetbReplacement, 1) ||
        !replaceExactCount(
            normalized, kWideNeedle, kWideReplacement, 2))
    {
        return false;
    }
    source.swap(normalized);
    return true;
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
    require(
        binding.find("\"realidea_file_mixin_byte_readers_v1;\"") !=
            std::string::npos,
        "native manifest omits File_Mixins capability");
    require(
        binding.find("scriptIndex != 40") != std::string::npos &&
            binding.find("std::strcmp(scriptName, \"File_Mixins\")") !=
                std::string::npos,
        "File_Mixins index/name gate changed");
    require(
        binding.find(
            "8e472fe3b36436b7bc7a09624b639ca2da92bc391039a59dac092012eaa52b68") !=
            std::string::npos,
        "certified File_Mixins SHA changed");
    require(
        binding.find("RGSS Script normalization: File_Mixins ") !=
                std::string::npos &&
            binding.find("realidea_file_mixin_byte_readers_v1") !=
                std::string::npos,
        "File_Mixins normalization marker missing");
    require(
        binding.find("realideaFileMixinApplications != 1") !=
            std::string::npos,
        "script-array loading does not require exactly one File_Mixins patch");

    const std::string fixture =
        "module FileInputMixin\n"
        "  def fgetb\n"
        "    each_byte do |i|\n"
        "      ret=i || 0\n"
        "      break\n"
        "    end\n"
        "  end\n"
        "  def fgetw\n"
        "    each_byte do |i|\n"
        "      break if !i\n"
        "      ret|=(i<<x)\n"
        "    end\n"
        "  end\n"
        "  def fgetdw\n"
        "    each_byte do |i|\n"
        "      break if !i\n"
        "      ret|=(i<<x)\n"
        "    end\n"
        "  end\n"
        "end\n";
    std::string normalized = fixture;
    require(applyByteReadersV1(normalized), "valid reader fixture was rejected");
    require(
        countExact(normalized, "ret=ret.unpack(\"C\")[0]") == 1 &&
            countExact(normalized, "i=i.unpack(\"C\")[0]") == 2,
        "reader fixture was not transformed exactly");

    std::string missing = fixture;
    const std::size_t secondWide = missing.rfind(kWideNeedle);
    missing.erase(secondWide, std::string(kWideNeedle).size());
    const std::string originalMissing = missing;
    require(!applyByteReadersV1(missing), "missing reader did not fail closed");
    require(missing == originalMissing, "failed normalization mutated source");

    if (argc == 2)
    {
        std::string certifiedSource = readFile(argv[1]);
        require(
            certifiedSource.size() == 2181,
            "certified File_Mixins byte length changed");
        const std::string originalCertifiedSource = certifiedSource;
        require(
            applyByteReadersV1(certifiedSource),
            "certified File_Mixins source was rejected");
        require(
            countExact(certifiedSource, "ret=ret.unpack(\"C\")[0]") == 1 &&
                countExact(certifiedSource, "i=i.unpack(\"C\")[0]") == 2,
            "certified File_Mixins source was not transformed exactly");
        require(
            certifiedSource.size() > originalCertifiedSource.size(),
            "certified source did not gain the three conversions");
    }
    else
    {
        require(argc == 1, "expected zero or one certified fixture path");
    }

    std::cout << "OK: test_realidea_file_mixin_byte_readers.cpp passed"
              << std::endl;
    return 0;
}
