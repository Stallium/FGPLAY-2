// FGplay GameMaker 8 runtime — builtin variables.
#include <cmath>
#include <ctime>

#include "GMBuiltinVars.h"
#include "GMRuntime.h"

namespace gm8 {

void registerBuiltinVars(std::unordered_map<std::string, int>& out) {
#define GM8_REG(n) out[#n] = BV_##n;
    GM8_INSTANCE_VARS(GM8_REG)
    GM8_GLOBAL_VARS(GM8_REG)
#undef GM8_REG
}

namespace {

// Headless runs (engine tests) see a fixed date that advances with the game clock,
// so scripted runs replay identically whatever the time of day.
std::tm localNow(const Game& g) {
    std::tm tmv{};
    if (g.isHeadless()) {
        std::time_t t = 1792065600 + static_cast<std::time_t>(g.nowMs() / 1000.0);  // 2026-10-15 12:00 UTC
        gmtime_r(&t, &tmv);
        return tmv;
    }
    std::time_t t = std::time(nullptr);
    localtime_r(&t, &tmv);
    return tmv;
}

double normalizeDirection(double d) {
    d = std::fmod(d, 360.0);
    if (d < 0) d += 360.0;
    return d;
}

} // namespace

Value Game::getBuiltin(int id, Instance* in, int i, Ctx& c) {
    Instance& s = in ? *in : dummy_;
    auto view = [&]() -> ViewState& { return room_.views[(i >= 0 && i < 8) ? i : 0]; };
    auto bg = [&]() -> RoomBackgroundState& { return room_.backgrounds[(i >= 0 && i < 8) ? i : 0]; };
    switch (id) {
    case BV_x: return Value(s.x);
    case BV_y: return Value(s.y);
    case BV_xprevious: return Value(s.xprevious);
    case BV_yprevious: return Value(s.yprevious);
    case BV_xstart: return Value(s.xstart);
    case BV_ystart: return Value(s.ystart);
    case BV_hspeed: return Value(s.hspeed);
    case BV_vspeed: return Value(s.vspeed);
    case BV_direction: return Value(s.direction);
    case BV_speed: return Value(s.speed);
    case BV_friction: return Value(s.friction);
    case BV_gravity: return Value(s.gravity);
    case BV_gravity_direction: return Value(s.gravityDirection);
    case BV_path_index: return Value(s.pathIndex);
    case BV_path_position: return Value(s.pathPosition);
    case BV_path_positionprevious: return Value(s.pathPositionPrevious);
    case BV_path_speed: return Value(s.pathSpeed);
    case BV_path_scale: return Value(s.pathScale);
    case BV_path_orientation: return Value(s.pathOrientation);
    case BV_path_endaction: return Value(s.pathEndAction);
    case BV_object_index: return Value(s.objectIndex);
    case BV_id: return Value(s.id);
    case BV_solid: return Value(s.solid);
    case BV_persistent: return Value(s.persistent);
    case BV_mask_index: return Value(s.maskIndex);
    case BV_alarm: return Value((i >= 0 && i < 12) ? s.alarm[i] : -1.0);
    case BV_timeline_index: return Value(s.timelineIndex);
    case BV_timeline_position: return Value(s.timelinePosition);
    case BV_timeline_speed: return Value(s.timelineSpeed);
    case BV_timeline_running: return Value(s.timelineRunning);
    case BV_timeline_loop: return Value(s.timelineLoop);
    case BV_visible: return Value(s.visible);
    case BV_sprite_index: return Value(s.spriteIndex);
    case BV_sprite_width: {
        Sprite* sp = sprite(s.spriteIndex);
        return Value(sp && !sp->frames.empty() ? sp->frames[0].width * s.imageXscale : 0.0);
    }
    case BV_sprite_height: {
        Sprite* sp = sprite(s.spriteIndex);
        return Value(sp && !sp->frames.empty() ? sp->frames[0].height * s.imageYscale : 0.0);
    }
    case BV_sprite_xoffset: {
        Sprite* sp = sprite(s.spriteIndex);
        return Value(sp ? sp->xorigin : 0);
    }
    case BV_sprite_yoffset: {
        Sprite* sp = sprite(s.spriteIndex);
        return Value(sp ? sp->yorigin : 0);
    }
    case BV_image_number: {
        Sprite* sp = sprite(s.spriteIndex);
        return Value(sp ? static_cast<double>(sp->frames.size()) : 0.0);
    }
    case BV_image_index: return Value(s.imageIndex);
    case BV_image_speed: return Value(s.imageSpeed);
    case BV_depth: return Value(s.depth);
    case BV_image_xscale: return Value(s.imageXscale);
    case BV_image_yscale: return Value(s.imageYscale);
    case BV_image_angle: return Value(s.imageAngle);
    case BV_image_alpha: return Value(s.imageAlpha);
    case BV_image_blend: return Value(s.imageBlend);
    case BV_bbox_left:
    case BV_bbox_right:
    case BV_bbox_top:
    case BV_bbox_bottom: {
        double l, t, r, b;
        bool ok;
        collisionBox(&s, s.x, s.y, l, t, r, b, ok);
        if (!ok) return Value(id == BV_bbox_left || id == BV_bbox_right ? s.x : s.y);
        return Value(id == BV_bbox_left ? l : id == BV_bbox_right ? r : id == BV_bbox_top ? t : b);
    }
    case BV_room: return Value(room_.index);
    case BV_room_first: return Value(data_->roomOrder.empty() ? 0 : data_->roomOrder.front());
    case BV_room_last: return Value(data_->roomOrder.empty() ? 0 : data_->roomOrder.back());
    case BV_transition_kind: return Value(transitionKind_);
    case BV_transition_steps: return Value(transitionSteps_);
    case BV_score: return Value(score_);
    case BV_lives: return Value(lives_);
    case BV_health: return Value(health_);
    case BV_game_id: return Value(static_cast<double>(data_->gameId));
    case BV_working_directory:
    case BV_program_directory:
        return Value(gameDir_);
    case BV_temp_directory: return Value(gameDir_ + "/.fgplay-temp");
    case BV_instance_count: {
        int n = 0;
        for (Instance* x : live_) n += !x->destroyed;
        return Value(n);
    }
    case BV_instance_id: {
        int n = 0;
        for (Instance* x : live_) {
            if (x->destroyed) continue;
            if (n == i) return Value(x->id);
            ++n;
        }
        return Value(kNoone);
    }
    case BV_fps: return Value(std::round(fps_));
    case BV_current_time: return Value(std::floor(nowMs()));
    case BV_current_year: return Value(localNow(*this).tm_year + 1900);
    case BV_current_month: return Value(localNow(*this).tm_mon + 1);
    case BV_current_day: return Value(localNow(*this).tm_mday);
    case BV_current_weekday: return Value(localNow(*this).tm_wday);
    case BV_current_hour: return Value(localNow(*this).tm_hour);
    case BV_current_minute: return Value(localNow(*this).tm_min);
    case BV_current_second: return Value(localNow(*this).tm_sec);
    case BV_room_speed: return Value(room_.speed);
    case BV_room_width: return Value(room_.width);
    case BV_room_height: return Value(room_.height);
    case BV_room_caption: return Value(room_.caption);
    case BV_room_persistent: return Value(room_.persistent);
    case BV_background_color:
    case BV_background_colour: return Value(static_cast<double>(room_.colour));
    case BV_background_showcolor: return Value(room_.showColour);
    case BV_background_visible: return Value(bg().visible);
    case BV_background_foreground: return Value(bg().foreground);
    case BV_background_index: return Value(bg().index);
    case BV_background_x: return Value(bg().x);
    case BV_background_y: return Value(bg().y);
    case BV_background_width:
    case BV_background_height: {
        Background* b = background(bg().index);
        if (!b) return Value(0.0);
        return Value(id == BV_background_width ? b->image.width : b->image.height);
    }
    case BV_background_htiled: return Value(bg().htiled);
    case BV_background_vtiled: return Value(bg().vtiled);
    case BV_background_xscale: return Value(bg().xscale);
    case BV_background_yscale: return Value(bg().yscale);
    case BV_background_hspeed: return Value(bg().hspeed);
    case BV_background_vspeed: return Value(bg().vspeed);
    case BV_background_blend: return Value(bg().blend);
    case BV_background_alpha: return Value(bg().alpha);
    case BV_view_enabled: return Value(room_.viewsEnabled);
    case BV_view_current: return Value(viewCurrent_);
    case BV_view_visible: return Value(view().visible);
    case BV_view_xview: return Value(view().xview);
    case BV_view_yview: return Value(view().yview);
    case BV_view_wview: return Value(view().wview);
    case BV_view_hview: return Value(view().hview);
    case BV_view_xport: return Value(view().xport);
    case BV_view_yport: return Value(view().yport);
    case BV_view_wport: return Value(view().wport);
    case BV_view_hport: return Value(view().hport);
    case BV_view_angle: return Value(view().angle);
    case BV_view_hborder: return Value(view().hborder);
    case BV_view_vborder: return Value(view().vborder);
    case BV_view_hspeed: return Value(view().hspeed);
    case BV_view_vspeed: return Value(view().vspeed);
    case BV_view_object: return Value(view().object);
    case BV_mouse_x:
    case BV_mouse_y: {
        double rx, ry;
        mapMouseToRoom(input_.mouseX, input_.mouseY, rx, ry);
        return Value(std::floor(id == BV_mouse_x ? rx : ry));
    }
    case BV_mouse_button:
        return Value(input_.mouseDown[1] ? 1 : input_.mouseDown[2] ? 2 : input_.mouseDown[3] ? 3 : 0);
    case BV_mouse_lastbutton: return Value(input_.mouseLastButton);
    case BV_keyboard_key: return Value(input_.currentKey);
    case BV_keyboard_lastkey: return Value(input_.lastKey);
    case BV_keyboard_lastchar: return Value(std::string(1, static_cast<char>(input_.lastChar)));
    case BV_keyboard_string: return Value(input_.keyboardString);
    case BV_cursor_sprite: return Value(cursorSprite_);
    case BV_show_score:
    case BV_show_lives:
    case BV_show_health:
        return Value(0.0);
    case BV_caption_score: return Value("Score: ");
    case BV_caption_lives: return Value("Lives: ");
    case BV_caption_health: return Value("Health: ");
    case BV_error_occurred: return Value(errorOccurred_);
    case BV_error_last: return Value(errorLast_);
    case BV_event_type: return Value(c.eventType);
    case BV_event_number: return Value(c.eventSub);
    case BV_event_object: return Value(c.eventObject);
    case BV_event_action: return Value(0.0);
    case BV_secure_mode: return Value(0.0);
    case BV_debug_mode: return Value(0.0);
    case BV_gamemaker_pro: return Value(1.0);
    case BV_gamemaker_registered: return Value(1.0);
    case BV_gamemaker_version: return Value(800.0);
    case BV_argument_relative: return Value(0.0);
    default: break;
    }
    return Value(0.0);
}

void Game::setBuiltin(int id, Instance* in, int i, const Value& v, Ctx& c) {
    (void)c;
    Instance& s = in ? *in : dummy_;
    double r = v.real();
    auto view = [&]() -> ViewState& { return room_.views[(i >= 0 && i < 8) ? i : 0]; };
    auto bg = [&]() -> RoomBackgroundState& { return room_.backgrounds[(i >= 0 && i < 8) ? i : 0]; };
    switch (id) {
    case BV_x: s.x = r; return;
    case BV_y: s.y = r; return;
    case BV_xprevious: s.xprevious = r; return;
    case BV_yprevious: s.yprevious = r; return;
    case BV_xstart: s.xstart = r; return;
    case BV_ystart: s.ystart = r; return;
    case BV_hspeed: s.setHVSpeed(r, s.vspeed); return;
    case BV_vspeed: s.setHVSpeed(s.hspeed, r); return;
    case BV_direction: s.setSpeedDirection(s.speed, normalizeDirection(r)); return;
    case BV_speed: s.setSpeedDirection(r, s.direction); return;
    case BV_friction: s.friction = r; return;
    case BV_gravity: s.gravity = r; return;
    case BV_gravity_direction: s.gravityDirection = r; return;
    case BV_path_position: s.pathPosition = r; return;
    case BV_path_positionprevious: s.pathPositionPrevious = r; return;
    case BV_path_speed: s.pathSpeed = r; return;
    case BV_path_scale: s.pathScale = r; return;
    case BV_path_orientation: s.pathOrientation = r; return;
    case BV_path_endaction: s.pathEndAction = gmRoundInt(r); return;
    case BV_solid: s.solid = v.truthy(); return;
    case BV_persistent: s.persistent = v.truthy(); return;
    case BV_mask_index: s.maskIndex = gmRoundInt(r); return;
    case BV_alarm:
        if (i >= 0 && i < 12) s.alarm[i] = std::round(r);
        return;
    case BV_timeline_index: s.timelineIndex = gmRoundInt(r); return;
    case BV_timeline_position: s.timelinePosition = r; return;
    case BV_timeline_speed: s.timelineSpeed = r; return;
    case BV_timeline_running: s.timelineRunning = v.truthy(); return;
    case BV_timeline_loop: s.timelineLoop = v.truthy(); return;
    case BV_visible: s.visible = v.truthy(); return;
    case BV_sprite_index: s.spriteIndex = gmRoundInt(r); return;
    case BV_image_index: s.imageIndex = r; return;
    case BV_image_speed: s.imageSpeed = r; return;
    case BV_depth: s.depth = r; return;
    case BV_image_xscale: s.imageXscale = r; return;
    case BV_image_yscale: s.imageYscale = r; return;
    case BV_image_angle: s.imageAngle = r; return;
    case BV_image_alpha: s.imageAlpha = r; return;
    case BV_image_blend: s.imageBlend = gmRoundInt(r); return;
    case BV_room: gotoRoom(gmRoundInt(r)); return;
    case BV_transition_kind: transitionKind_ = gmRoundInt(r); return;
    case BV_transition_steps: transitionSteps_ = gmRoundInt(r); return;
    case BV_score: score_ = r; return;
    case BV_lives: lives_ = r; return;
    case BV_health: health_ = r; return;
    case BV_room_speed: room_.speed = std::max(1, gmRoundInt(r)); return;
    case BV_room_caption: room_.caption = v.str(); return;
    case BV_room_persistent: room_.persistent = v.truthy(); return;
    case BV_background_color:
    case BV_background_colour: room_.colour = static_cast<uint32_t>(gmRoundInt(r)); return;
    case BV_background_showcolor: room_.showColour = v.truthy(); return;
    case BV_background_visible: bg().visible = v.truthy(); return;
    case BV_background_foreground: bg().foreground = v.truthy(); return;
    case BV_background_index: bg().index = gmRoundInt(r); return;
    case BV_background_x: bg().x = r; return;
    case BV_background_y: bg().y = r; return;
    case BV_background_htiled: bg().htiled = v.truthy(); return;
    case BV_background_vtiled: bg().vtiled = v.truthy(); return;
    case BV_background_xscale: bg().xscale = r; return;
    case BV_background_yscale: bg().yscale = r; return;
    case BV_background_hspeed: bg().hspeed = r; return;
    case BV_background_vspeed: bg().vspeed = r; return;
    case BV_background_blend: bg().blend = gmRoundInt(r); return;
    case BV_background_alpha: bg().alpha = r; return;
    case BV_view_enabled: room_.viewsEnabled = v.truthy(); computeWindowSize(); return;
    case BV_view_visible: view().visible = v.truthy(); computeWindowSize(); return;
    case BV_view_xview: view().xview = r; return;
    case BV_view_yview: view().yview = r; return;
    case BV_view_wview: view().wview = r; return;
    case BV_view_hview: view().hview = r; return;
    case BV_view_xport: view().xport = r; computeWindowSize(); return;
    case BV_view_yport: view().yport = r; computeWindowSize(); return;
    case BV_view_wport: view().wport = r; computeWindowSize(); return;
    case BV_view_hport: view().hport = r; computeWindowSize(); return;
    case BV_view_angle: view().angle = r; return;
    case BV_view_hborder: view().hborder = r; return;
    case BV_view_vborder: view().vborder = r; return;
    case BV_view_hspeed: view().hspeed = r; return;
    case BV_view_vspeed: view().vspeed = r; return;
    case BV_view_object: view().object = gmRoundInt(r); return;
    case BV_keyboard_key: input_.currentKey = gmRoundInt(r); return;
    case BV_keyboard_lastkey: input_.lastKey = gmRoundInt(r); return;
    case BV_keyboard_lastchar: input_.lastChar = v.str().empty() ? 0 : static_cast<unsigned char>(v.str()[0]); return;
    case BV_keyboard_string: input_.keyboardString = v.str(); return;
    case BV_cursor_sprite: cursorSprite_ = gmRoundInt(r); return;
    case BV_error_occurred: errorOccurred_ = v.truthy(); return;
    case BV_error_last: errorLast_ = v.str(); return;
    default:
        warnOnce("ro:" + std::to_string(id), "asignación a variable de solo lectura (" + std::to_string(id) + ")");
        return;
    }
}

} // namespace gm8
