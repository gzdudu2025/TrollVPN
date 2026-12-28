#include <stdlib.h>

// Must run before Libbox's Go runtime initializer. Keeping GOMAXPROCS at 1
// limits the number of OS threads the embedded Go runtime keeps alive inside
// a large host process such as Telegram.
__attribute__((constructor(101)))
static void TVConfigureEmbeddedRuntime(void) {
    setenv("GOMAXPROCS", "1", 1);
    setenv("GOMEMLIMIT", "256MiB", 1);
    setenv("GODEBUG", "netdns=go", 1);
}
