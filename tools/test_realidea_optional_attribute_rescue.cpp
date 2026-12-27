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

bool normalizeOptionalAttributeRescues(std::string &source,
                                       std::size_t expectedCount)
{
    std::string normalized;
    normalized.reserve(source.size() + expectedCount * 40);
    std::size_t replacementCount = 0;
    std::string::size_type lineStart = 0;

    while (lineStart < source.size())
    {
        const std::string::size_type newline = source.find('\n', lineStart);
        const std::string::size_type lineEnd =
            newline == std::string::npos ? source.size() : newline;
        std::string line = source.substr(lineStart, lineEnd - lineStart);
        const bool hasCarriageReturn = !line.empty() && line.back() == '\r';
        if (hasCarriageReturn)
            line.erase(line.size() - 1);

        static const char rescueSuffix[] = " rescue nil";
        const std::string::size_type rescue = line.find(rescueSuffix);
        bool shouldNormalize = false;
        if (rescue != std::string::npos &&
            line.find(rescueSuffix, rescue + sizeof(rescueSuffix) - 1) ==
                std::string::npos)
        {
            const std::string::size_type assignment = line.find('=');
            if (assignment != std::string::npos && assignment < rescue)
            {
                const std::string::size_type receiverDot =
                    line.rfind('.', assignment);
                const std::string::size_type receiver =
                    line.rfind('@', assignment);
                shouldNormalize =
                    receiverDot != std::string::npos &&
                    receiver != std::string::npos &&
                    receiver < receiverDot;
            }
        }

        if (shouldNormalize)
        {
            std::string::size_type indentation = 0;
            while (indentation < line.size() &&
                   (line[indentation] == ' ' || line[indentation] == '\t'))
            {
                ++indentation;
            }

            normalized.append(line, 0, indentation);
            normalized.append("begin; ");
            normalized.append(line, indentation, rescue - indentation);
            normalized.append("; rescue StandardError; nil; end");
            normalized.append(
                line,
                rescue + sizeof(rescueSuffix) - 1,
                std::string::npos);
            ++replacementCount;
        }
        else
        {
            normalized.append(line);
        }

        if (hasCarriageReturn)
            normalized.push_back('\r');
        if (newline != std::string::npos)
            normalized.push_back('\n');
        if (newline == std::string::npos)
            break;
        lineStart = newline + 1;
    }

    if (replacementCount != expectedCount)
        return false;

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

void verifyFixture(const std::string &source, std::size_t expectedCount)
{
    std::string normalized = source;
    require(
        normalizeOptionalAttributeRescues(normalized, expectedCount),
        "certified-shape fixture was rejected");
    require(
        countExact(normalized, " rescue nil") ==
            countExact(source, " rescue nil") - expectedCount,
        "normalizer changed an unexpected rescue count");
    require(
        countExact(normalized, "rescue StandardError; nil; end") ==
            expectedCount,
        "normalizer did not emit the expected guarded assignments");

    std::string rejected = source;
    rejected += "@sprite.opacity -= 1 rescue nil\n";
    const std::string originalRejected = rejected;
    require(
        !normalizeOptionalAttributeRescues(rejected, expectedCount),
        "extra assignment did not fail closed");
    require(
        rejected == originalRejected,
        "failed normalization mutated source");
}

} // namespace

int main(int argc, char **argv)
{
    const std::string binding = readFile("binding/binding-mri.cpp");
    require(
        binding.find("\"realidea_optional_attribute_rescue_v1;\"") !=
            std::string::npos,
        "native manifest omits optional attribute capability");
    require(
        binding.find("static bool normalizeRealideaOptionalAttributeRescues") !=
            std::string::npos,
        "optional attribute normalizer is missing");
    require(
        binding.find(
            "static void prepareAndCommitRealideaOptionalAttributeRescues") !=
            std::string::npos,
        "atomic script-array preparation is missing");
    require(
        binding.find("if (prepared.size() != 3)") != std::string::npos &&
            binding.find("failed: script missing or moved") !=
                std::string::npos &&
            binding.find("failed: hash mismatch") != std::string::npos &&
            binding.find("failed: occurrence mismatch") != std::string::npos,
        "optional attribute rejection paths are not fail closed");
    const std::size_t prepareCall = binding.find(
        "prepareAndCommitRealideaOptionalAttributeRescues(\n"
        "        scriptArray, scriptCount);");
    const std::size_t preloadCall =
        binding.find("mkxp::ScriptBootstrap::loadEnginePreloads();");
    const std::size_t evaluation =
        binding.find("evalRubyString", prepareCall);
    require(
        prepareCall != std::string::npos &&
            preloadCall != std::string::npos &&
            evaluation != std::string::npos &&
            prepareCall < preloadCall &&
            prepareCall < evaluation,
        "certified scripts are not committed atomically before evaluation");

    const std::string tilemap =
        "class TilemapLoader\r\n"
        "  def tone=(value)\r\n"
        "    @tilemap.tone=value rescue nil\r\n"
        "  end\r\n"
        "end\r\n";
    verifyFixture(tilemap, 1);

    std::string quests;
    for (std::size_t index = 0; index < 17; ++index)
    {
        quests += "  @sprites[\"char\"].opacity -= 32 rescue nil\n";
        quests +=
            "  @sprites[\"text\"].opacity -= 32 rescue nil if visible\n";
    }
    quests += "  @text.clear rescue nil\n";
    verifyFixture(quests, 34);

    const std::string poketch =
        "  @overlay.opacity += 256 / 23.0 rescue nil\n"
        "  @overlay.opacity -= 256 / 20.0 rescue nil\n"
        "  return PoketchApps.const_get(const) rescue nil\n";
    verifyFixture(poketch, 2);

    if (argc == 4)
    {
        const std::string tilemapSource = readFile(argv[1]);
        const std::string questsSource = readFile(argv[2]);
        const std::string poketchSource = readFile(argv[3]);
        verifyFixture(tilemapSource, 1);
        verifyFixture(questsSource, 34);
        verifyFixture(poketchSource, 2);
    }
    else
    {
        require(argc == 1, "expected zero or three certified source paths");
    }

    std::cout
        << "OK: test_realidea_optional_attribute_rescue.cpp passed"
        << std::endl;
    return 0;
}
