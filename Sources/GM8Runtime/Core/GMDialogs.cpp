// FGplay GameMaker 8 runtime — modal dialogs (show_message, show_question, get_string…).
//
// GameMaker 8 opens Windows dialogs that stop the game until the player answers. Here
// they are drawn over the last frame and answered with the keyboard, a controller
// (through its mapped keys) or a tap.
#include <algorithm>
#include <cmath>
#include <cstdlib>

#include "GMFunctionsCommon.h"
#include "GMRuntime.h"

namespace gm8 {

namespace {

constexpr int kPanel = 0x302820;     // BGR: dark slate
constexpr int kBorder = 0xB0A8A0;
constexpr int kButton = 0x504840;
constexpr int kSelected = 0xC08040;  // blue-ish highlight
constexpr int kWhite = 0xFFFFFF;

struct Rect {
    int x = 0, y = 0, w = 0, h = 0;
    bool contains(double px, double py) const { return px >= x && py >= y && px < x + w && py < y + h; }
};

} // namespace

Font* Game::dialogFont() {
    if (!dialogFontTried_) {
        dialogFontTried_ = true;
        // Windows draws its dialogs at screen size; on a small game picture a smaller
        // font keeps several lines on screen.
        int height = std::max(1, fb_.height);
        double points = std::max(7.0, std::min(12.0, std::floor(height / 18.0)));
        auto f = std::make_unique<Font>();
        if (platform_.rasterizeFont("Arial", points, false, false, 32, 255, *f)) {
            f->exists = true;
            dialogFont_ = std::move(f);
        }
    }
    return dialogFont_ ? dialogFont_.get() : defaultFont();
}

int Game::modalDialog(const std::string& text, const std::vector<std::string>& buttons, int defaultButton,
                      int cancelButton, std::string* input, bool vertical) {
    const Font* font = dialogFont();
    std::vector<uint32_t> background = fb_.px;
    int width = fb_.width, height = fb_.height;
    int selected = std::max(0, std::min(static_cast<int>(buttons.size()) - 1, defaultButton));
    std::string savedKeyboard = input_.keyboardString;
    std::string initialText = input ? *input : std::string();
    bool edited = false;  // the default text starts selected: typing replaces it, as in Windows
    if (input) {
        input_.keyboardString = initialText;
        platform_.textInputRequested(true);
    }
    for (int k = 0; k < 256; ++k) input_.pressed[k] = input_.released[k] = false;
    for (int k = 0; k < 4; ++k) input_.mousePressed[k] = input_.mouseReleased[k] = false;

    // Saved draw state: the game's own colour, alpha, font and alignment survive the dialog.
    int savedColour = renderer_.colour, savedFont = renderer_.font, savedH = renderer_.halign, savedV = renderer_.valign;
    double savedAlpha = renderer_.alpha;
    BlendFactor savedSrc = renderer_.blendSrc, savedDst = renderer_.blendDst;
    bool savedFog = renderer_.fog;

    int lineHeight = Renderer::fontLineHeight(font);
    int margin = std::max(4, lineHeight / 2);
    int panelW = std::min(width - 8, std::max(width * 3 / 4, 160));
    int textW = panelW - margin * 2;
    auto lines = text.empty() ? std::vector<std::string>() : gmTextLines(font, text, textW);
    int buttonH = lineHeight + 6;
    int buttonsH = vertical ? static_cast<int>(buttons.size()) * (buttonH + 3) : buttonH;
    int inputH = input ? buttonH + margin : 0;
    int maxTextLines = std::max(1, (height - 8 - margin * 3 - buttonsH - inputH) / std::max(1, lineHeight));
    if (static_cast<int>(lines.size()) > maxTextLines) lines.resize(static_cast<size_t>(maxTextLines));
    int textH = static_cast<int>(lines.size()) * lineHeight;
    int panelH = std::min(height - 4, margin * 3 + textH + inputH + buttonsH);
    Rect panel{(width - panelW) / 2, (height - panelH) / 2, panelW, panelH};

    // Button rectangles.
    std::vector<Rect> rects(buttons.size());
    if (vertical) {
        int y = panel.y + margin * 2 + textH + inputH;
        for (size_t k = 0; k < buttons.size(); ++k) {
            rects[k] = {panel.x + margin, y, textW, buttonH};
            y += buttonH + 3;
        }
    } else {
        int total = 0;
        std::vector<int> widths;
        for (auto& b : buttons) {
            int w, h;
            Renderer::textSize(font, b, -1, -1, w, h);
            widths.push_back(std::max(w + 16, 44));
            total += widths.back();
        }
        int gap = buttons.size() > 1 ? std::max(6, std::min(24, (textW - total) / static_cast<int>(buttons.size() - 1))) : 0;
        total += gap * static_cast<int>(buttons.size() > 0 ? buttons.size() - 1 : 0);
        int x = panel.x + (panelW - total) / 2;
        int y = panel.y + panelH - margin - buttonH;
        for (size_t k = 0; k < buttons.size(); ++k) {
            rects[k] = {x, y, widths[k], buttonH};
            x += widths[k] + gap;
        }
    }

    auto render = [&](bool caretOn) {
        fb_.px = background;
        renderer_.resetView();
        renderer_.setBlendMode(0);
        renderer_.fog = false;
        renderer_.halign = 0;
        renderer_.valign = 0;
        renderer_.drawRect(0, 0, width - 1, height - 1, 0, 0, 0, 0, 0.45, false);
        renderer_.drawRect(panel.x, panel.y, panel.x + panel.w - 1, panel.y + panel.h - 1, kPanel, kPanel, kPanel, kPanel,
                           0.94, false);
        renderer_.drawRect(panel.x, panel.y, panel.x + panel.w - 1, panel.y + panel.h - 1, kBorder, kBorder, kBorder,
                           kBorder, 1, true);
        int y = panel.y + margin;
        for (auto& line : lines) {
            renderer_.drawText(font, panel.x + margin, y, line, -1, -1, 1, 1, 0, kWhite, kWhite, kWhite, kWhite, 1);
            y += lineHeight;
        }
        if (input) {
            int fy = panel.y + margin * 2 + textH;
            renderer_.drawRect(panel.x + margin, fy, panel.x + margin + textW - 1, fy + buttonH - 1, 0, 0, 0, 0, 1, false);
            renderer_.drawRect(panel.x + margin, fy, panel.x + margin + textW - 1, fy + buttonH - 1, kBorder, kBorder,
                               kBorder, kBorder, 1, true);
            if (!edited && !initialText.empty()) {
                int w, h;
                Renderer::textSize(font, initialText, -1, -1, w, h);
                int sw = std::min(w + 2, textW - 8);
                renderer_.drawRect(panel.x + margin + 3, fy + 3, panel.x + margin + 3 + sw, fy + buttonH - 4, kSelected,
                                   kSelected, kSelected, kSelected, 1, false);
            }
            std::string shown = input_.keyboardString + (caretOn ? "|" : "");
            // Keep the end of long text visible.
            while (shown.size() > 1) {
                int w, h;
                Renderer::textSize(font, shown, -1, -1, w, h);
                if (w <= textW - 8) break;
                shown.erase(0, 1);
            }
            renderer_.drawText(font, panel.x + margin + 4, fy + 3, shown, -1, -1, 1, 1, 0, kWhite, kWhite, kWhite,
                               kWhite, 1);
        }
        for (size_t k = 0; k < buttons.size(); ++k) {
            const Rect& r = rects[k];
            int fill = static_cast<int>(k) == selected ? kSelected : kButton;
            renderer_.drawRect(r.x, r.y, r.x + r.w - 1, r.y + r.h - 1, fill, fill, fill, fill, 1, false);
            if (static_cast<int>(k) == selected)
                renderer_.drawRect(r.x, r.y, r.x + r.w - 1, r.y + r.h - 1, kWhite, kWhite, kWhite, kWhite, 1, true);
            int w, h;
            Renderer::textSize(font, buttons[k], -1, -1, w, h);
            int tx = vertical ? r.x + 6 : r.x + (r.w - w) / 2;
            renderer_.drawText(font, tx, r.y + 3, buttons[k], -1, -1, 1, 1, 0, kWhite, kWhite, kWhite, kWhite, 1);
        }
        present();
    };

    int result = -2;
    int polls = 0;
    while (result == -2) {
        processHostInput();
        if (input && !edited && input_.keyboardString != initialText) {
            edited = true;
            const std::string& now = input_.keyboardString;
            input_.keyboardString = now.size() > initialText.size() && now.compare(0, initialText.size(), initialText) == 0
                                        ? now.substr(initialText.size())
                                        : std::string();
        }
        const bool* pressed = input_.pressed;
        int count = static_cast<int>(buttons.size());
        bool prev = pressed[37] || pressed[38];
        bool next = pressed[39] || pressed[40] || pressed[9];
        if (count > 0 && prev) selected = (selected + count - 1) % count;
        if (count > 0 && next) selected = (selected + 1) % count;
        bool accept = pressed[13] || (!input && (pressed[32] || pressed['Z']));
        bool cancel = pressed[27] || (!input && pressed['X']);
        if (accept) result = selected;
        else if (cancel) result = cancelButton >= 0 ? cancelButton : (count == 1 ? 0 : -1);
        if (input_.mousePressed[1]) {
            double mx = input_.mouseX, my = input_.mouseY;
            for (int k = 0; k < count; ++k)
                if (rects[static_cast<size_t>(k)].contains(mx, my)) result = k;
        }
        for (int k = 0; k < 256; ++k) input_.pressed[k] = input_.released[k] = false;
        for (int k = 0; k < 4; ++k) input_.mousePressed[k] = input_.mouseReleased[k] = false;
        if (result != -2) break;
        render((polls / 15) % 2 == 0);
        ++polls;
        if (headless_ && polls > 600) result = cancelButton >= 0 ? cancelButton : 0;  // never block a test run
        sleepMs(16);
    }

    if (input) {
        *input = input_.keyboardString;
        input_.keyboardString = savedKeyboard;
        platform_.textInputRequested(false);
    }
    // The answer key must not also act in the game.
    for (int k = 0; k < 256; ++k) input_.down[k] = input_.pressed[k] = input_.released[k] = false;
    for (int k = 0; k < 4; ++k) input_.mouseDown[k] = input_.mousePressed[k] = input_.mouseReleased[k] = false;
    renderer_.colour = savedColour;
    renderer_.font = savedFont;
    renderer_.halign = savedH;
    renderer_.valign = savedV;
    renderer_.alpha = savedAlpha;
    renderer_.blendSrc = savedSrc;
    renderer_.blendDst = savedDst;
    renderer_.fog = savedFog;
    fb_.px = background;
    present();
    return result;
}

namespace {

std::string dialogText(const Value& v) { return v.isString() ? v.str() : realToString(v.real()); }

FN(show_message) {
    g.modalDialog(dialogText(n > 0 ? a[0] : Value("")), {"Aceptar"}, 0, 0);
    return Value(0.0);
}
FN(show_message_ext) {
    std::vector<std::string> buttons;
    std::vector<int> numbers;
    for (int k = 1; k <= 3 && k < n; ++k) {
        std::string b = dialogText(a[k]);
        if (b.empty()) continue;
        // "&Yes" style accelerators are not shown.
        b.erase(std::remove(b.begin(), b.end(), '&'), b.end());
        buttons.push_back(b);
        numbers.push_back(k);
    }
    if (buttons.empty()) {
        buttons.push_back("Aceptar");
        numbers.push_back(1);
    }
    int pressed = g.modalDialog(dialogText(n > 0 ? a[0] : Value("")), buttons, 0, -1);
    return Value(pressed >= 0 ? numbers[static_cast<size_t>(pressed)] : 0);
}
FN(show_question) {
    int pressed = g.modalDialog(dialogText(n > 0 ? a[0] : Value("")), {"S\xED", "No"}, 0, 1);
    return Value(pressed == 0);
}
FN(get_string) {
    std::string text = n > 1 ? dialogText(a[1]) : std::string();
    std::string original = text;
    int pressed = g.modalDialog(dialogText(n > 0 ? a[0] : Value("")), {"Aceptar", "Cancelar"}, 0, 1, &text);
    return Value(pressed == 0 ? text : original);
}
FN(get_integer) {
    double def = n > 1 ? (a[1].isReal() ? a[1].real() : std::strtod(a[1].str().c_str(), nullptr)) : 0.0;
    std::string text = realToString(def);
    int pressed = g.modalDialog(dialogText(n > 0 ? a[0] : Value("")), {"Aceptar", "Cancelar"}, 0, 1, &text);
    if (pressed != 0) return Value(def);
    char* end = nullptr;
    double v = std::strtod(text.c_str(), &end);
    return Value(end == text.c_str() ? def : v);
}
Value showMenu(Game& g, const std::string& items, double def) {
    std::vector<std::string> options;
    size_t start = 0;
    while (start <= items.size()) {
        size_t bar = items.find('|', start);
        std::string item = items.substr(start, bar == std::string::npos ? std::string::npos : bar - start);
        item.erase(std::remove(item.begin(), item.end(), '&'), item.end());
        options.push_back(item);
        if (bar == std::string::npos) break;
        start = bar + 1;
    }
    int pressed = g.modalDialog("", options, 0, -1, nullptr, true);
    return Value(pressed >= 0 ? static_cast<double>(pressed) : def);
}
FN(show_menu) { return showMenu(g, S(0), R(1)); }
FN(show_menu_pos) { return showMenu(g, S(2), R(3)); }
FN(get_color) { return n > 0 ? a[0] : Value(0.0); }
FN(show_error) {
    std::string message = S(0);
    g.error(message);
    bool abort = n > 1 && a[1].truthy();
    g.modalDialog("ERROR:\n" + message, {abort ? "Salir" : "Ignorar"}, 0, 0);
    if (abort) g.abortGame();
    return Value(0.0);
}

} // namespace

void addDialogFunctions(std::vector<BuiltinFunction>& out) {
    const BuiltinFunction table[] = {
        REG(show_message, 1, 1), REG(show_message_ext, 4, 4), REG(show_question, 1, 1), REG(get_string, 2, 2),
        REG(get_integer, 2, 2), REG(show_menu, 2, 2), REG(show_menu_pos, 4, 4), REG(get_color, 1, 1),
        REG(show_error, 2, 2),
    };
    out.insert(out.end(), std::begin(table), std::end(table));
}

} // namespace gm8
