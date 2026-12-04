// binary-trees after the Computer Language Benchmarks Game's program, under its Revised BSD
// license: Copyright (c) 2004-2008 Brent Fulgham, 2005-2025 Isaac Gouy (snakehead/tools/bench_drafts/langs/LICENSE-BENCHMARKS-GAME).
#include "mt.h"
typedef struct Node { struct Node *left, *right; } Node;
static Node *make(int d) {
    Node *n = malloc(sizeof(Node));
    if (d == 0) { n->left = n->right = NULL; } else { n->left = make(d - 1); n->right = make(d - 1); }
    return n;
}
static long check(const Node *n) { if (!n->left || !n->right) return 1; return 1 + check(n->left) + check(n->right); }
static void destroy(Node *n) { if (n->left) destroy(n->left); if (n->right) destroy(n->right); free(n); }
int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 10, min_depth = 4, max_depth = n > min_depth + 2 ? n : min_depth + 2;
    double start = now();
    int stretch = max_depth + 1;
    Node *t = make(stretch); printf("stretch tree of depth %d\t check: %ld\n", stretch, check(t)); destroy(t);
    Node *long_lived = make(max_depth);
    for (int d = min_depth; d <= max_depth; d += 2) {
        long iters = 1L << (max_depth - d + min_depth), total = 0;
        for (long i = 0; i < iters; i++) { Node *x = make(d); total += check(x); destroy(x); }
        printf("%ld\t trees of depth %d\t check: %ld\n", iters, d, total);
    }
    printf("long lived tree of depth %d\t check: %ld\n", max_depth, check(long_lived));
    fprintf(stderr, "time: %.4f s\n", now() - start);
    return 0;
}
