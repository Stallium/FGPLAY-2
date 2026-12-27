#ifndef HOST_ERRORS_H
#define HOST_ERRORS_H

#include <cstdio>
#include <cstdlib>
#include <string>

/* An error that ends the game, told on one line to the app that opened it.
 * FGplay explains it in its own window, in the player's words. Returns false
 * when nobody is there to do so: the engine then shows the text itself. */
inline bool tellHostAboutFatalError(const std::string &message)
{
    const char *host = std::getenv("MKXPZ_HOST_EXPLAINS_ERRORS");
    if (!host || std::string(host) != "1")
        return false;

    std::string line = message;
    for (size_t i = 0; i < line.size(); ++i)
        if (line[i] == '\n' || line[i] == '\r')
            line[i] = ' ';

    std::fprintf(stderr, "RGSS fatal error: %s\n", line.c_str());
    std::fflush(stderr);
    return true;
}

#endif // HOST_ERRORS_H
