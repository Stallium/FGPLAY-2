#ifndef RPGMR_NATIVE_BRIDGE_H
#define RPGMR_NATIVE_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Stable adapter owned by FGplay.
 *
 * The mkxp-z mobile engine is linked as a collection of static objects. During
 * the foundation phase those objects are intentionally absent, so every
 * engine symbol is weak-imported by RPGMRNativeBridge.c. Callers can therefore
 * build and test IOSRuntimeKit before the native engine is added to the final
 * app target. No function in this header may call through a missing symbol.
 */

enum {
    RPGMR_NATIVE_BRIDGE_OK = 0,
    RPGMR_NATIVE_BRIDGE_UNLINKED = 1,
    RPGMR_NATIVE_BRIDGE_INVALID_ARGUMENT = 2,
    RPGMR_NATIVE_BRIDGE_OPERATION_FAILED = 3,
};

enum {
    RPGMR_NATIVE_NETWORK_DEFAULT = 0,
    RPGMR_NATIVE_NETWORK_CERTIFIED_OFFLINE = 1,
};

enum {
    RPGMR_NATIVE_RUBY_UNSET = -1,
    RPGMR_NATIVE_RUBY_18 = 18,
    RPGMR_NATIVE_RUBY_19 = 19,
    RPGMR_NATIVE_RUBY_30 = 30,
    RPGMR_NATIVE_RUBY_31 = 31,
};

enum {
    RPGMR_NATIVE_SYNTAX_UNSET = -1,
    RPGMR_NATIVE_SYNTAX_DISABLED = 0,
    RPGMR_NATIVE_SYNTAX_CUSTOM = 1,
    RPGMR_NATIVE_SYNTAX_LEGACY = 2,
};

enum {
    RPGMR_NATIVE_VALIGN_TOP = 0,
    RPGMR_NATIVE_VALIGN_TOP_CENTER = 1,
    RPGMR_NATIVE_VALIGN_CENTER = 2,
};

enum {
    RPGMR_NATIVE_POINTER_BEGAN = 0,
    RPGMR_NATIVE_POINTER_MOVED = 1,
    RPGMR_NATIVE_POINTER_ENDED = 2,
    RPGMR_NATIVE_POINTER_CANCELLED = 3,
};

typedef struct RPGMRNativeSessionConfig {
    const char *managed_config_dir;
    const char *user_data_directory;
    int32_t ruby_version;
    int32_t syntax_transform_mode;
    int32_t fixed_framerate;
    int32_t vertical_alignment;
    uint8_t postload_enabled;
    uint8_t use_in_game_keyboard;
    const char *compatibility_engine_version;
    int32_t network_policy;
    const char *certified_profile_identifier;
    const char *game_content_fingerprint;
    uint8_t audio_output_limiter_enabled;
    const char *audio_effect_resampler;
    uint8_t audio_diagnostics_enabled;
} RPGMRNativeSessionConfig;

typedef void (*RPGMRNativeVoidCallback)(void *userdata);
typedef void (*RPGMRNativeTeardownProgressCallback)(int32_t stage,
                                                     double elapsed_seconds,
                                                     void *userdata);
typedef void (*RPGMRNativeGameRectCallback)(float x, float y, float width,
                                             float height, void *userdata);
typedef void (*RPGMRNativeKeyCallback)(int32_t scancode, int32_t pressed,
                                       void *userdata);
typedef void (*RPGMRNativeFlagCallback)(int32_t active, void *userdata);
typedef void (*RPGMRNativeMessageCallback)(const char *message,
                                           void *userdata);

uint32_t    rpgmr_native_bridge_contract_version(void);
int32_t     rpgmr_native_bridge_is_linked(void);
const char *rpgmr_native_bridge_missing_symbol(void);

int32_t rpgmr_native_bridge_reset_session(void);
int32_t rpgmr_native_bridge_apply_session_config(
    const RPGMRNativeSessionConfig *config);
int32_t rpgmr_native_bridge_configure_session(
    const char *managed_config_dir, const char *user_data_directory,
    int32_t ruby_version, int32_t syntax_transform_mode,
    int32_t fixed_framerate,
    int32_t vertical_alignment, int32_t postload_enabled,
    int32_t use_in_game_keyboard,
    const char *compatibility_engine_version, int32_t network_policy,
    const char *certified_profile_identifier,
    const char *game_content_fingerprint,
    int32_t audio_output_limiter_enabled,
    const char *audio_effect_resampler,
    int32_t audio_diagnostics_enabled);
int32_t rpgmr_native_bridge_set_game_path(const char *path);
int32_t rpgmr_native_bridge_set_debug_log_path(const char *path);

int32_t rpgmr_native_bridge_request_pause(void);
int32_t rpgmr_native_bridge_request_resume(void);
/*
 * Pause-menu screenshot. Arm right before the host's own pause closes the
 * presentation gate; RGSS then keeps the native-resolution frame as opaque,
 * top-down RGBA. frame_size/copy_frame only copy memory and are safe while
 * paused. Both return OPERATION_FAILED while no frame is available, and
 * copy_frame also when `capacity` is below width * height * 4.
 */
int32_t rpgmr_native_bridge_request_paused_frame_capture(void);
int32_t rpgmr_native_bridge_cancel_paused_frame_capture(void);
int32_t rpgmr_native_bridge_paused_frame_size(int32_t *width,
                                              int32_t *height);
int32_t rpgmr_native_bridge_copy_paused_frame(uint8_t *destination,
                                              int32_t capacity,
                                              int32_t *width,
                                              int32_t *height);
int32_t rpgmr_native_bridge_request_audio_recovery(void);
int32_t rpgmr_native_bridge_request_presentation_state(
    int32_t suspended, uint64_t *desired_state_token);
int32_t rpgmr_native_bridge_apply_presentation_state(
    uint64_t desired_state_token, int32_t *applied);
int32_t rpgmr_native_bridge_begin_surface_mutation(void);
int32_t rpgmr_native_bridge_end_surface_mutation(void);
int32_t rpgmr_native_bridge_request_frame_timing_reset(void);
int32_t rpgmr_native_bridge_request_terminate(void);
int32_t rpgmr_native_bridge_confirm_surface_detached(void);
int32_t rpgmr_native_bridge_inject_key(int32_t scancode, int32_t pressed);
int32_t rpgmr_native_bridge_set_direct_pointer_enabled(int32_t enabled);
int32_t rpgmr_native_bridge_inject_pointer(
    int32_t phase, float x, float y, uint64_t sequence);
int32_t rpgmr_native_bridge_cancel_pointer(void);
int32_t
rpgmr_native_bridge_invalidate_pointer_input_for_surface_mutation(void);
int32_t rpgmr_native_bridge_push_text(const char *utf8);
int32_t rpgmr_native_bridge_set_safe_area(float top, float bottom, float left,
                                           float right);
int32_t rpgmr_native_bridge_update_embedded_surface_metrics(
    double width_points, double height_points, double native_scale,
    double safe_area_top, double safe_area_bottom,
    double safe_area_left, double safe_area_right,
    uint64_t generation);
uint64_t rpgmr_native_bridge_graphics_metrics_applied_generation(void);

void   *rpgmr_native_bridge_get_sdl_uikit_window(void);
int32_t rpgmr_native_bridge_is_game_ready(void);
int32_t rpgmr_native_bridge_is_engine_terminated(void);
int32_t rpgmr_native_bridge_did_engine_exit_cleanly(void);
int32_t rpgmr_native_bridge_is_engine_hung(void);
int32_t rpgmr_native_bridge_is_paused(void);
int32_t rpgmr_native_bridge_is_text_input_active(void);
const char * rpgmr_native_bridge_frame_timing_snapshot(void);
int32_t rpgmr_native_bridge_set_frame_diagnostics_enabled(int32_t enabled);
int32_t rpgmr_native_bridge_set_runtime_diagnostic_context(const char *json);
int32_t rpgmr_native_bridge_set_runtime_environment(int32_t thermal, int32_t lowPower);
int32_t rpgmr_native_bridge_update_display_timing(double timestamp, double targetTimestamp, int32_t maximumFPS);
int32_t rpgmr_native_bridge_request_keyboard_visibility(int32_t visible);
int32_t rpgmr_native_bridge_set_keyboard_presented(int32_t visible);
int32_t rpgmr_native_bridge_is_keyboard_presented(void);
double  rpgmr_native_bridge_average_fps(void);
double  rpgmr_native_bridge_process_cpu_seconds(void);
uint64_t rpgmr_native_bridge_resident_memory_bytes(void);
uint64_t rpgmr_native_bridge_peak_memory_bytes(void);
int32_t rpgmr_native_bridge_rgss_version(void);
int32_t rpgmr_native_bridge_supported_rgss_mask(void);
const char *rpgmr_native_bridge_ruby_version(void);
const char *rpgmr_native_bridge_angle_version(void);
const char *rpgmr_native_bridge_metal_device_name(void);
const char *rpgmr_native_bridge_actual_engine_version(void);
const char *rpgmr_native_bridge_presented_engine_version(void);
const char *rpgmr_native_bridge_binding_source_revision(void);
const char *rpgmr_native_bridge_binding_source_fingerprint(void);
const char *rpgmr_native_bridge_binding_capabilities(void);
const char *rpgmr_native_bridge_host_capabilities(void);
int32_t rpgmr_native_bridge_runtime_configuration_attestation_ready(void);
uint32_t
rpgmr_native_bridge_runtime_configuration_attestation_schema_version(void);
uint64_t
rpgmr_native_bridge_runtime_configuration_attestation_generation(void);
int32_t
rpgmr_native_bridge_runtime_configuration_attestation_certifiable(void);
const char *
rpgmr_native_bridge_runtime_configuration_attestation(void);
int32_t rpgmr_native_bridge_set_show_viewport_bounds(int32_t enabled);
int32_t rpgmr_native_bridge_set_magnifier(int32_t visible, float x, float y,
                                          float width, float height,
                                          float pan_x, float pan_y,
                                          int32_t zoom_millis);
int32_t rpgmr_native_bridge_set_screen_fit(int32_t fit);
int32_t rpgmr_native_bridge_notify_memory_pressure(void);
int32_t rpgmr_native_bridge_set_runtime_time_scale_millis(
    int32_t scale_millis);
int32_t rpgmr_native_bridge_runtime_time_scale_millis(void);

int32_t rpgmr_native_bridge_signal_error_dismissed(void);
int32_t rpgmr_native_bridge_signal_info_dismissed(void);

int32_t rpgmr_native_bridge_can_start_another_session(void);
int32_t rpgmr_native_bridge_callback_ownership_supported(void);
int32_t rpgmr_native_bridge_adopt_callback_context(
    void *userdata, RPGMRNativeVoidCallback release);
int32_t rpgmr_native_bridge_retire_callback_context(void *userdata);

int32_t rpgmr_native_bridge_set_engine_terminated_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_engine_teardown_completed_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_engine_teardown_progress_callback(
    RPGMRNativeTeardownProgressCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_surface_detachment_requested_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_game_rect_callback(
    RPGMRNativeGameRectCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_key_callback(
    RPGMRNativeKeyCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_text_input_callback(
    RPGMRNativeFlagCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_error_callback(
    RPGMRNativeMessageCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_info_callback(
    RPGMRNativeMessageCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_paused_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_resumed_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_audio_recovery_failed_callback(
    RPGMRNativeMessageCallback callback, void *userdata);
int32_t rpgmr_native_bridge_set_frame_rendered_callback(
    RPGMRNativeVoidCallback callback, void *userdata);
// Game-online sessions: the engine asks before the game's first connection
// (message = destination); answer from any thread.
int32_t rpgmr_native_bridge_set_network_consent_callback(
    RPGMRNativeMessageCallback callback, void *userdata);
int32_t rpgmr_native_bridge_answer_network_consent(int32_t allowed);
double rpgmr_native_bridge_seconds_since_last_frame(void);
int32_t rpgmr_native_bridge_is_waiting_for_network(void);
int32_t rpgmr_native_bridge_cancel_network_waits(void);

#ifdef __cplusplus
}
#endif

#endif
