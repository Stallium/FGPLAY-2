#ifndef RPGMR_SCRIPT_NORMALIZER_H
#define RPGMR_SCRIPT_NORMALIZER_H

#include <cstddef>
#include <string>

namespace rpgmrScriptNormalizer
{

inline bool matchCanonicalContextAt(const std::string &source,
                                    const std::string &canonicalContext,
                                    std::size_t sourceOffset,
                                    std::size_t canonicalInsertionOffset,
                                    std::size_t &rawInsertionOffset)
{
    std::size_t sourceIndex = sourceOffset;
    std::size_t canonicalIndex = 0;
    bool capturedInsertion = false;

    while (canonicalIndex < canonicalContext.size())
    {
        if (canonicalIndex == canonicalInsertionOffset)
        {
            rawInsertionOffset = sourceIndex;
            capturedInsertion = true;
        }

        const char expected = canonicalContext[canonicalIndex];
        if (expected == '\n')
        {
            if (sourceIndex < source.size() && source[sourceIndex] == '\n')
            {
                ++sourceIndex;
            }
            else if (sourceIndex + 1 < source.size() &&
                     source[sourceIndex] == '\r' &&
                     source[sourceIndex + 1] == '\n')
            {
                sourceIndex += 2;
            }
            else
            {
                return false;
            }
            ++canonicalIndex;
            continue;
        }

        if (sourceIndex >= source.size() || source[sourceIndex] != expected)
            return false;

        ++sourceIndex;
        ++canonicalIndex;
    }

    if (canonicalIndex == canonicalInsertionOffset)
    {
        rawInsertionOffset = sourceIndex;
        capturedInsertion = true;
    }

    return capturedInsertion;
}

inline bool insertLineBeforeSingleExactContext(
    std::string &source,
    const std::string &canonicalContext,
    std::size_t canonicalInsertionOffset,
    const std::string &line)
{
    if (canonicalContext.empty() ||
        canonicalInsertionOffset == 0 ||
        canonicalInsertionOffset >= canonicalContext.size() ||
        canonicalContext[canonicalInsertionOffset - 1] != '\n' ||
        canonicalContext.find('\r') != std::string::npos ||
        line.empty() ||
        line.find('\r') != std::string::npos ||
        line.find('\n') != std::string::npos)
    {
        return false;
    }

    const std::size_t firstLineEnd = canonicalContext.find('\n');
    const std::string firstLine = canonicalContext.substr(0, firstLineEnd);
    if (firstLine.empty())
        return false;

    std::size_t matchCount = 0;
    std::size_t insertionOffset = 0;
    std::size_t searchOffset = 0;
    while (searchOffset < source.size())
    {
        const std::size_t candidate = source.find(firstLine, searchOffset);
        if (candidate == std::string::npos)
            break;

        std::size_t candidateInsertion = 0;
        if (matchCanonicalContextAt(
                source,
                canonicalContext,
                candidate,
                canonicalInsertionOffset,
                candidateInsertion))
        {
            ++matchCount;
            insertionOffset = candidateInsertion;
            if (matchCount > 1)
                return false;
        }
        searchOffset = candidate + 1;
    }

    if (matchCount != 1 ||
        insertionOffset == 0 ||
        source[insertionOffset - 1] != '\n')
    {
        return false;
    }

    const bool usesCRLF = insertionOffset >= 2 &&
                          source[insertionOffset - 2] == '\r';
    source.insert(insertionOffset, line + (usesCRLF ? "\r\n" : "\n"));
    return true;
}

// Ruby 1.8 as this engine builds it refuses a "{" with nothing before it to
// repeat, such as /{(.*?)}/. The players that games were made with, and every
// later Ruby, read it as a plain brace, which is also what "\{" means in all of
// them. Only regular expressions written on one line are touched: "{1}/{2}" in
// a text is not one.
inline bool escapeBracesWithNothingToRepeat(std::string &source)
{
    static const char *const kBeforeRegex[] = {
        "if", "elsif", "unless", "while", "until", "when", "and", "or", "not",
        "return", "then", "else", "do", "in"};

    std::string result;
    std::size_t copied = 0;
    std::size_t lineStart = 0;
    char quote = 0;

    for (std::size_t i = 0; i < source.size(); ++i)
    {
        const char c = source[i];
        if (c == '\n')
        {
            lineStart = i + 1;
            quote = 0;
            continue;
        }
        if (c == '\\')
        {
            if (i + 1 < source.size() && source[i + 1] != '\n')
                ++i;
            continue;
        }
        if (quote)
        {
            if (c == quote)
                quote = 0;
            continue;
        }
        if (c == '"' || c == '\'' || c == '`')
        {
            // ?" is a character, not the start of a text.
            if (i == lineStart || source[i - 1] != '?')
                quote = c;
            continue;
        }
        if (c == '#')
        {
            const std::size_t end = source.find('\n', i);
            if (end == std::string::npos)
                break;
            i = end - 1;
            continue;
        }
        if (c != '/' || (i > lineStart && source[i - 1] == '?'))
            continue;

        std::size_t before = i;
        while (before > lineStart &&
               (source[before - 1] == ' ' || source[before - 1] == '\t'))
            --before;
        bool opens = before == lineStart ||
                     std::string("(,=~|&!?:;[{<>").find(source[before - 1]) !=
                         std::string::npos ||
                     (i + 1 < source.size() && source[i + 1] == '{');
        if (!opens)
        {
            std::size_t word = before;
            while (word > lineStart && source[word - 1] >= 'a' && source[word - 1] <= 'z')
                --word;
            const std::string name = source.substr(word, before - word);
            for (std::size_t k = 0; k < sizeof(kBeforeRegex) / sizeof(*kBeforeRegex); ++k)
                opens = opens || name == kBeforeRegex[k];
        }
        if (!opens)
            continue;

        std::size_t end = i + 1;
        while (end < source.size() && source[end] != '/' && source[end] != '\n')
            end += source[end] == '\\' ? 2 : 1;
        if (end >= source.size() || source[end] != '/')
            continue;

        bool nothingBefore = true;
        bool inSet = false;
        for (std::size_t k = i + 1; k < end; ++k)
        {
            const char r = source[k];
            if (r == '\\')
            {
                ++k;
                nothingBefore = false;
            }
            else if (inSet)
                inSet = r != ']';
            else if (r == '[')
            {
                inSet = true;
                nothingBefore = false;
            }
            else if (r == '(')
            {
                nothingBefore = true;
                if (k + 2 < end && source[k + 1] == '?' &&
                    std::string(":=!>").find(source[k + 2]) != std::string::npos)
                    k += 2;
            }
            else if (r == '|' || r == '^')
                nothingBefore = true;
            else
            {
                if (r == '{' && nothingBefore)
                {
                    result.append(source, copied, k - copied);
                    result += '\\';
                    copied = k;
                }
                nothingBefore = false;
            }
        }
        i = end;
    }

    if (copied == 0)
        return false;
    result.append(source, copied, std::string::npos);
    source.swap(result);
    return true;
}

} // namespace rpgmrScriptNormalizer

#endif // RPGMR_SCRIPT_NORMALIZER_H
