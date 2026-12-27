/* Test-host seam written with the runtime lifecycle: ENV/STDIO first, then
 * time, then Ruby; joined Ruby workers first, then time, then ENV/zone.
 * This is a pure CLI fixture, never linked into the installed application. */
typedef struct TimeAPI {
    unsigned (*abi)(void);
    int (*initialize)(const char *, const char *);
    int (*ready)(void);
    int (*destroy)(void);
    size_t (*buffers)(void);
} TimeAPI;
static TimeAPI privateTime;

static void beginPrivateTime(void *image, int cycle) {
    privateTime.abi = dlsym(image, "rpgmr_session_time_abi");
    privateTime.initialize = dlsym(image, "rpgmr_session_time_initialize");
    privateTime.ready = dlsym(image, "rpgmr_session_time_ready");
    privateTime.destroy = dlsym(image, "rpgmr_session_time_destroy");
    privateTime.buffers = dlsym(image, "rpgmr_session_time_buffer_count");
    REQUIRE(privateTime.abi && privateTime.initialize && privateTime.ready && privateTime.destroy && privateTime.buffers);
    REQUIRE(privateTime.abi() == 1 && !privateTime.ready() && !privateTime.buffers());
    char *zone = strdup("GMT-2"), *locale = strdup("C");
    REQUIRE(zone && locale);
    int result = privateTime.initialize(zone, locale);
    free(zone); free(locale);
    REQUIRE(!result && privateTime.ready());
    report_printf("PRIVATE_TIME_INIT cycle=%d abi=1 result=0 afterEnvironmentAndStdio=1 beforeRuby=1 callerCopiesFreed=1 default=GMT-2 locale=C\n", cycle);
}

static void finishPrivateTime(int cycle) {
    REQUIRE(privateTime.ready());
    size_t before = privateTime.buffers();
    int result = privateTime.destroy();
    REQUIRE(!result && !privateTime.ready() && !privateTime.buffers());
    report_printf("PRIVATE_TIME_DESTROY cycle=%d result=0 afterRubyAndJoins=1 beforeEnvironmentAndZone=1 priorBuffers=%zu finalBuffers=0\n", cycle, before);
}
