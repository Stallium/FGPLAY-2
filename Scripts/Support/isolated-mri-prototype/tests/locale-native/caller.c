/* Deliberately ordinary caller TU: this import must bind to image-local nl_langinfo. */
#include <langinfo.h>
__attribute__((visibility("default"))) char *test_information(nl_item item){return nl_langinfo(item);}
