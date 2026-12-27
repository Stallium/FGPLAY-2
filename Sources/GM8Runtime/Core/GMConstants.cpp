// FGplay GameMaker 8 runtime — builtin constants.
#include "GMRuntime.h"

namespace gm8 {

void registerConstants(std::unordered_map<std::string, Value>& out) {
    struct C { const char* name; double value; };
    static const C table[] = {
        {"true", 1}, {"false", 0}, {"pi", 3.14159265358979323846},
        {"self", -1}, {"other", -2}, {"all", -3}, {"noone", -4}, {"global", -5}, {"local", -7},
        // colours (BGR)
        {"c_aqua", 16776960}, {"c_black", 0}, {"c_blue", 16711680}, {"c_dkgray", 4210752},
        {"c_fuchsia", 16711935}, {"c_gray", 8421504}, {"c_green", 32768}, {"c_lime", 65280},
        {"c_ltgray", 12632256}, {"c_maroon", 128}, {"c_navy", 8388608}, {"c_olive", 32896},
        {"c_orange", 4235519}, {"c_purple", 8388736}, {"c_red", 255}, {"c_silver", 12632256},
        {"c_teal", 8421376}, {"c_white", 16777215}, {"c_yellow", 65535},
        // keys
        {"vk_nokey", 0}, {"vk_anykey", 1}, {"vk_backspace", 8}, {"vk_tab", 9}, {"vk_return", 13},
        {"vk_enter", 13}, {"vk_shift", 16}, {"vk_control", 17}, {"vk_alt", 18}, {"vk_pause", 19},
        {"vk_escape", 27}, {"vk_space", 32}, {"vk_pageup", 33}, {"vk_pagedown", 34}, {"vk_end", 35},
        {"vk_home", 36}, {"vk_left", 37}, {"vk_up", 38}, {"vk_right", 39}, {"vk_down", 40},
        {"vk_printscreen", 44}, {"vk_insert", 45}, {"vk_delete", 46}, {"vk_numpad0", 96}, {"vk_numpad1", 97},
        {"vk_numpad2", 98}, {"vk_numpad3", 99}, {"vk_numpad4", 100}, {"vk_numpad5", 101}, {"vk_numpad6", 102},
        {"vk_numpad7", 103}, {"vk_numpad8", 104}, {"vk_numpad9", 105}, {"vk_multiply", 106}, {"vk_add", 107},
        {"vk_subtract", 109}, {"vk_decimal", 110}, {"vk_divide", 111}, {"vk_f1", 112}, {"vk_f2", 113},
        {"vk_f3", 114}, {"vk_f4", 115}, {"vk_f5", 116}, {"vk_f6", 117}, {"vk_f7", 118}, {"vk_f8", 119},
        {"vk_f9", 120}, {"vk_f10", 121}, {"vk_f11", 122}, {"vk_f12", 123}, {"vk_lshift", 160},
        {"vk_rshift", 161}, {"vk_lcontrol", 162}, {"vk_rcontrol", 163}, {"vk_lalt", 164}, {"vk_ralt", 165},
        // mouse
        {"mb_any", -1}, {"mb_none", 0}, {"mb_left", 1}, {"mb_right", 2}, {"mb_middle", 3},
        // events
        {"ev_create", 0}, {"ev_destroy", 1}, {"ev_alarm", 2}, {"ev_step", 3}, {"ev_collision", 4},
        {"ev_keyboard", 5}, {"ev_mouse", 6}, {"ev_other", 7}, {"ev_draw", 8}, {"ev_keypress", 9},
        {"ev_keyrelease", 10}, {"ev_trigger", 11}, {"ev_left_button", 0}, {"ev_right_button", 1},
        {"ev_middle_button", 2}, {"ev_no_button", 3}, {"ev_left_press", 4}, {"ev_right_press", 5},
        {"ev_middle_press", 6}, {"ev_left_release", 7}, {"ev_right_release", 8}, {"ev_middle_release", 9},
        {"ev_mouse_enter", 10}, {"ev_mouse_leave", 11}, {"ev_mouse_wheel_up", 60}, {"ev_mouse_wheel_down", 61},
        {"ev_global_left_button", 50}, {"ev_global_right_button", 51}, {"ev_global_middle_button", 52},
        {"ev_global_left_press", 53}, {"ev_global_right_press", 54}, {"ev_global_middle_press", 55},
        {"ev_global_left_release", 56}, {"ev_global_right_release", 57}, {"ev_global_middle_release", 58},
        {"ev_step_normal", 0}, {"ev_step_begin", 1}, {"ev_step_end", 2}, {"ev_outside", 0}, {"ev_boundary", 1},
        {"ev_game_start", 2}, {"ev_game_end", 3}, {"ev_room_start", 4}, {"ev_room_end", 5},
        {"ev_no_more_lives", 6}, {"ev_animation_end", 7}, {"ev_end_of_path", 8}, {"ev_no_more_health", 9},
        {"ev_close_button", 30}, {"ev_user0", 10}, {"ev_user1", 11}, {"ev_user2", 12}, {"ev_user3", 13},
        {"ev_user4", 14}, {"ev_user5", 15}, {"ev_user6", 16}, {"ev_user7", 17}, {"ev_user8", 18},
        {"ev_user9", 19}, {"ev_user10", 20}, {"ev_user11", 21}, {"ev_user12", 22}, {"ev_user13", 23},
        {"ev_user14", 24}, {"ev_user15", 25},
        // text alignment
        {"fa_left", 0}, {"fa_center", 1}, {"fa_right", 2}, {"fa_top", 0}, {"fa_middle", 1}, {"fa_bottom", 2},
        // blending
        {"bm_normal", 0}, {"bm_add", 1}, {"bm_max", 2}, {"bm_subtract", 3}, {"bm_zero", 1}, {"bm_one", 2},
        {"bm_src_color", 3}, {"bm_inv_src_color", 4}, {"bm_src_alpha", 5}, {"bm_inv_src_alpha", 6},
        {"bm_dest_alpha", 7}, {"bm_inv_dest_alpha", 8}, {"bm_dest_color", 9}, {"bm_inv_dest_color", 10},
        {"bm_src_alpha_sat", 11},
        // effects & particles
        {"ef_explosion", 0}, {"ef_ring", 1}, {"ef_ellipse", 2}, {"ef_firework", 3}, {"ef_smoke", 4},
        {"ef_smokeup", 5}, {"ef_star", 6}, {"ef_spark", 7}, {"ef_flare", 8}, {"ef_cloud", 9}, {"ef_rain", 10},
        {"ef_snow", 11}, {"pt_shape_pixel", 0}, {"pt_shape_disk", 1}, {"pt_shape_square", 2},
        {"pt_shape_line", 3}, {"pt_shape_star", 4}, {"pt_shape_circle", 5}, {"pt_shape_ring", 6},
        {"pt_shape_sphere", 7}, {"pt_shape_flare", 8}, {"pt_shape_spark", 9}, {"pt_shape_explosion", 10},
        {"pt_shape_cloud", 11}, {"pt_shape_smoke", 12}, {"pt_shape_snow", 13}, {"ps_shape_rectangle", 0},
        {"ps_shape_ellipse", 1}, {"ps_shape_diamond", 2}, {"ps_shape_line", 3}, {"ps_distr_linear", 0},
        {"ps_distr_gaussian", 1}, {"ps_distr_invgaussian", 2}, {"ps_force_constant", 0},
        {"ps_force_linear", 1}, {"ps_force_quadratic", 2}, {"ps_change_all", 0}, {"ps_change_shape", 1},
        {"ps_change_motion", 2}, {"ps_deflect_horizontal", 1}, {"ps_deflect_vertical", 0},
        // cursors
        {"cr_default", 0}, {"cr_none", -1}, {"cr_arrow", -2}, {"cr_cross", -3}, {"cr_beam", -4},
        {"cr_size_nesw", -6}, {"cr_size_ns", -7}, {"cr_size_nwse", -8}, {"cr_size_we", -9}, {"cr_uparrow", -10},
        {"cr_hourglass", -11}, {"cr_drag", -12}, {"cr_nodrop", -13}, {"cr_hsplit", -14}, {"cr_vsplit", -15},
        {"cr_multidrag", -16}, {"cr_sqlwait", -17}, {"cr_no", -18}, {"cr_appstart", -19}, {"cr_help", -20},
        {"cr_handpoint", -21}, {"cr_size_all", -22},
        // misc
        {"se_none", 0}, {"se_chorus", 1}, {"se_echo", 2}, {"se_flanger", 4}, {"se_gargle", 8},
        {"se_reverb", 16}, {"se_compressor", 32}, {"se_equalizer", 64}, {"ty_real", 0}, {"ty_string", 1},
        {"dll_cdecl", 0}, {"dll_stdcall", 1}, {"fs_readonly", 1}, {"fs_hidden", 2}, {"fs_sysfile", 4},
        {"fs_volumeid", 8}, {"fs_directory", 16}, {"fs_archive", 32}, {"pr_pointlist", 1}, {"pr_linelist", 2},
        {"pr_linestrip", 3}, {"pr_trianglelist", 4}, {"pr_trianglestrip", 5}, {"pr_trianglefan", 6},
        {"tm_sleep", 0}, {"tm_countvsyncs", 1},
    };
    for (const C& c : table) out[c.name] = Value(c.value);
}

} // namespace gm8
