extern void rpgmr_session_zone_destroy(void);
__attribute__((visibility("default"))) void rpgmr_dispose_native_tls(void) { rpgmr_session_zone_destroy(); }
