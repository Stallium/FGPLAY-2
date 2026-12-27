//
//  encoding.h
//  mkxp-z
//
//  Created by ゾロアーク on 6/22/21.
//

#ifndef encoding_h
#define encoding_h

#include <string>
#include <string.h>

#include "util/exception.h"
#include <iconv.h>
#include <uchardet.h>
#include <errno.h>

namespace Encoding {

static bool isValidUTF8(const std::string &str) {
    size_t i = 0;
    while (i < str.size()) {
        unsigned char c = static_cast<unsigned char>(str[i]);
        size_t remaining = 0;

        if ((c & 0x80) == 0x00) {
            i += 1;
            continue;
        } else if ((c & 0xE0) == 0xC0) {
            remaining = 1;
            if (c < 0xC2)
                return false;
        } else if ((c & 0xF0) == 0xE0) {
            remaining = 2;
        } else if ((c & 0xF8) == 0xF0) {
            remaining = 3;
            if (c > 0xF4)
                return false;
        } else {
            return false;
        }

        if (i + remaining >= str.size())
            return false;

        for (size_t j = 1; j <= remaining; ++j) {
            unsigned char continuation = static_cast<unsigned char>(str[i + j]);
            if ((continuation & 0xC0) != 0x80)
                return false;
        }

        i += remaining + 1;
    }

    return true;
}

static std::string convertStringToCharset(const std::string &str, const char *charset) {
    if (!strcmp(charset, "UTF-8") || !strcmp(charset, "ASCII")) {
        return std::string(str);
    }

    iconv_t cd = iconv_open(charset, "UTF-8");
    if (cd == (iconv_t)-1)
        throw Exception(Exception::MKXPError, "Unable to open iconv output charset %s", charset);

    size_t inLen = str.size();
    size_t outLen = (inLen * 4) + 8;
    std::string buf(outLen, '\0');
    char *inPtr = const_cast<char *>(str.data());
    char *outPtr = buf.empty() ? nullptr : &buf[0];

    errno = 0;
    size_t result = iconv(cd, &inPtr, &inLen, &outPtr, &outLen);

    iconv_close(cd);

    if (result == (size_t)-1 || errno != 0)
        throw Exception(Exception::MKXPError, "Unable to convert UTF-8 string to %s", charset);

    buf.resize(buf.size() - outLen);
    return buf;
}

static bool looksLikeMacRomanMojibake(const std::string &str) {
    static const char *markers[] = {
        u8"√",
        u8"∂",
        u8"±",
        u8"©",
        u8"®",
        u8"•",
        u8"Ç",
        u8"Å"
    };

    for (const char *marker : markers) {
        if (str.find(marker) != std::string::npos)
            return true;
    }

    return false;
}

static std::string normalizeUTF8ForDisplay(const std::string &input) {
    if (input.empty() || !looksLikeMacRomanMojibake(input))
        return input;

    try {
        std::string repaired = convertStringToCharset(input, "MACINTOSH");
        if (isValidUTF8(repaired))
            return repaired;
    } catch (const Exception &) {
    }

    try {
        std::string repaired = convertStringToCharset(input, "MACROMAN");
        if (isValidUTF8(repaired))
            return repaired;
    } catch (const Exception &) {
    }

    return input;
}

static std::string getCharset(std::string &str) {
    uchardet_t ud = uchardet_new();
    uchardet_handle_data(ud, str.c_str(), str.length());
    uchardet_data_end(ud);
    
    std::string ret(uchardet_get_charset(ud));
    uchardet_delete(ud);
    
    if (ret.empty())
        throw Exception(Exception::MKXPError, "Could not detect string encoding", str.c_str());
    return ret;
}

static std::string convertString(std::string &str, const char *charset) {
    // Conversion doesn't need to happen if it's already UTF-8
    if (!strcmp(charset, "UTF-8") || !strcmp(charset, "ASCII")) {
        return std::string(str);
    }
    
    iconv_t cd = iconv_open("UTF-8", charset);
    
    size_t inLen = str.size();
    size_t outLen = inLen * 4;
    std::string buf(outLen, '\0');
    char *inPtr = const_cast<char*>(str.c_str());
    char *outPtr = const_cast<char*>(buf.c_str());
    
    errno = 0;
    size_t result = iconv(cd, &inPtr, &inLen, &outPtr, &outLen);
    
    iconv_close(cd);
    
    if (result != (size_t)-1 && errno == 0)
    {
        buf.resize(buf.size()-outLen);
    }
    else {
        throw Exception(Exception::MKXPError, "Unable to convert string (Guessed encoding: %s)", charset);
    }
    
    return buf;
}

static std::string convertString(std::string &str) {
    return convertString(str, getCharset(str).c_str());
}
}

#endif /* encoding_h */
