#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int local_add(int a, int b) {
    return a + b;
}

int main(int argc, char **argv) {
    char buf[128];
    const char *s = argc > 1 ? argv[1] : "default";
    size_t n = strlen(s);
    if (n > sizeof(buf) - 1) {
        n = sizeof(buf) - 1;
    }
    memcpy(buf, s, n);
    buf[n] = '\0';

    printf("s=%s n=%zu\n", buf, n);
    puts("puts line");
    fprintf(stderr, "local_add=%d\n", local_add(1, 2));

    time_t t = time(NULL);
    void *p = malloc(32);
    free(p);

    printf("t=%ld\n", (long)t);
    return 0;
}
