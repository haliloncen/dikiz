#include <stdio.h>
#define N 4

/* Sum an array. */
static int sum(const int *a, size_t n) {
    int s = 0;
    for (size_t i = 0; i < n; ++i) s += a[i];
    return s;
}

int main(void) {
    int a[N] = {1, 2, 3, 4};
    printf("%d\n", sum(a, N));
    return 0;
}
