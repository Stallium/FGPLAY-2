#include "savepath-override.h"

#include <cstdlib>
#include <iostream>
#include <string>

namespace {

void require(bool condition, const char *message)
{
    if (condition)
        return;
    std::cerr << "FAIL: " << message << std::endl;
    std::exit(1);
}

} // namespace

int main()
{
    using mkxp_config::SaveRootOverride;
    using mkxp_config::resolveSaveRootOverride;

    SaveRootOverride result = resolveSaveRootOverride(0);
    require(!result.present, "unset override must preserve SDL_GetPrefPath fallback");

    result = resolveSaveRootOverride("");
    require(result.present && !result.valid, "defined empty override must fail closed");

    result = resolveSaveRootOverride("relative/saves");
    require(result.present && !result.valid, "relative override must fail closed");

    result = resolveSaveRootOverride("/");
    require(result.valid && result.normalized == "/", "filesystem root must stay intact");

    result = resolveSaveRootOverride("/tmp/rpgmr-saves///");
    require(
        result.valid && result.normalized == "/tmp/rpgmr-saves",
        "trailing separators must be normalized"
    );

    result = resolveSaveRootOverride("/tmp/rpgmr\\nested\\saves/");
    require(
        result.valid && result.normalized == "/tmp/rpgmr/nested/saves",
        "alternate separators must be normalized"
    );

    std::cout << "PASS save-root-override probe" << std::endl;
    return 0;
}
