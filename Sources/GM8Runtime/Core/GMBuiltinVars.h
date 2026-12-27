// FGplay GameMaker 8 runtime — builtin variable identifiers.
#pragma once

namespace gm8 {

#define GM8_INSTANCE_VARS(X) \
    X(x) X(y) X(xprevious) X(yprevious) X(xstart) X(ystart) X(hspeed) X(vspeed) X(direction) X(speed) \
    X(friction) X(gravity) X(gravity_direction) X(path_index) X(path_position) X(path_positionprevious) \
    X(path_speed) X(path_scale) X(path_orientation) X(path_endaction) X(object_index) X(id) X(solid) \
    X(persistent) X(mask_index) X(alarm) X(timeline_index) X(timeline_position) X(timeline_speed) \
    X(timeline_running) X(timeline_loop) X(visible) X(sprite_index) X(sprite_width) X(sprite_height) \
    X(sprite_xoffset) X(sprite_yoffset) X(image_number) X(image_index) X(image_speed) X(depth) \
    X(image_xscale) X(image_yscale) X(image_angle) X(image_alpha) X(image_blend) X(bbox_left) \
    X(bbox_right) X(bbox_top) X(bbox_bottom)

#define GM8_GLOBAL_VARS(X) \
    X(room) X(room_first) X(room_last) X(transition_kind) X(transition_steps) X(score) X(lives) X(health) \
    X(game_id) X(working_directory) X(temp_directory) X(program_directory) X(instance_count) X(instance_id) \
    X(fps) X(current_time) X(current_year) X(current_month) X(current_day) X(current_weekday) \
    X(current_hour) X(current_minute) X(current_second) X(room_speed) X(room_width) X(room_height) \
    X(room_caption) X(room_persistent) X(background_color) X(background_showcolor) X(background_visible) \
    X(background_foreground) X(background_index) X(background_x) X(background_y) X(background_width) \
    X(background_height) X(background_htiled) X(background_vtiled) X(background_xscale) \
    X(background_yscale) X(background_hspeed) X(background_vspeed) X(background_blend) \
    X(background_alpha) X(view_enabled) X(view_current) X(view_visible) X(view_xview) X(view_yview) \
    X(view_wview) X(view_hview) X(view_xport) X(view_yport) X(view_wport) X(view_hport) X(view_angle) \
    X(view_hborder) X(view_vborder) X(view_hspeed) X(view_vspeed) X(view_object) X(mouse_x) X(mouse_y) \
    X(mouse_button) X(mouse_lastbutton) X(keyboard_key) X(keyboard_lastkey) X(keyboard_lastchar) \
    X(keyboard_string) X(cursor_sprite) X(show_score) X(show_lives) X(show_health) X(caption_score) \
    X(caption_lives) X(caption_health) X(error_occurred) X(error_last) X(event_type) X(event_number) \
    X(event_object) X(event_action) X(secure_mode) X(debug_mode) X(gamemaker_pro) \
    X(gamemaker_registered) X(gamemaker_version) X(argument_relative) X(background_colour)

enum BuiltinVarId {
#define GM8_ENUM(n) BV_##n,
    GM8_INSTANCE_VARS(GM8_ENUM) BV_FIRST_GLOBAL_PLACEHOLDER,
    GM8_GLOBAL_VARS(GM8_ENUM)
#undef GM8_ENUM
    BV_COUNT
};

constexpr int BV_FIRST_GLOBAL = BV_FIRST_GLOBAL_PLACEHOLDER;

} // namespace gm8
