// collision_gen.c - parallel, checkpointed 64-bit output-collision generator
// Author: W.A. Susantha Wijesinghe
// Email: susantha@wyb.ac.lk
// Date: 15/10/2026
// SPDX-License-Identifier: MIT
//
// Collision-test harness: generates N 64-bit output blocks for
// PARC / PRINCE-CTR / PRINCE-OFB / a positive control, bucketing them by
// top bits as it goes (no flat intermediate file), with crash-safe
// checkpointing so a run can resume from the last checkpoint rather than
// from block 0.
//
// Links directly against the project's own ../c/prince.c and
// ../c/parc_generator.c -- the exact same code used by ../c/nist_stream_gen.c
// -- so correctness is "use the reference implementation", not a
// reimplementation. Parallelism exploits the fact that both PRINCE
// evaluations per PARC block depend only on the counter (not on prior
// output); the only sequential part is a cheap XOR feedback accumulation,
// which is handled via a per-segment chunk-sum-then-fixup scheme (a
// parallel-prefix / scan), not by breaking the cipher.
//
// Modes:
//   ctr     : O_i = Enc(K, C0+i)                          -- fully parallel
//   ofb     : O_i = Enc(K, O_{i-1}), O_{-1}=F0             -- inherently serial
//   parc    : per parc_generator.c (f_i, r_i, XOR feedback) -- parallel via
//             the chunk-sum-then-fixup scheme below
//   posctrl : high32(Enc(K,C0+i)) | low32(Enc(K',C0+i)), K'=(~k0,k1)
//             -- demonstrably NOT a permutation of i; genuine positive
//             control. Fully parallel (same shape as ctr).
//
// Usage:
//   collision_gen run    <mode> <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <rundir> <threads>
//   collision_gen verify <mode> <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <flatfile> <threads>
//   collision_gen finalize <rundir> <csv_path> <run_label>
//   collision_gen runidx parc <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <rundir> <threads>
//   collision_gen finalizeidx <rundir> <out_csv> <c0hex>
//   collision_gen cleanup <rundir>
//
// Optional milestone hook (off by default): if the environment variable
// COLLISION_MILESTONE_CMD is set, it is run via system() as
//   $COLLISION_MILESTONE_CMD <label> <blocks_done> <n_total> <elapsed_sec>
// roughly every 8 segments and at completion; failures are ignored.
//
// "run" is idempotent/resumable: if <rundir>/checkpoint.bin already exists
// and matches the given mode/key/n, it resumes from the last checkpoint;
// otherwise it starts fresh. Same command either way -- that is the
// documented resume command.

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <pthread.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <time.h>
#include <errno.h>

#include "../c/prince.h"
/* Note: PARC's recurrence is reimplemented here directly from prince.h's
   primitives (prince_encrypt / prince_reflect_encrypt), not via
   parc_generator.c's parc_next_block, because that function mutates
   sequential state and cannot be decomposed across threads. The "verify"
   subcommand's job is precisely to confirm this reimplementation produces
   bit-identical output to parc_next_block's serial reference. */

#define NUM_BUCKETS 128
#define BUCKET_BITS 7  /* top 7 bits of the 64-bit output select the bucket, 0..127 */
#define SEG_BLOCKS (1ULL << 25) /* 33,554,432 blocks/segment */
#define MAX_THREADS 32
#define CKPT_MAGIC 0x50434B32u /* 'PCK2' */

typedef enum { MODE_PARC = 0, MODE_CTR = 1, MODE_OFB = 2, MODE_POSCTRL = 3 } gen_mode_t;

static const char *mode_name(gen_mode_t m) {
    switch (m) {
        case MODE_PARC: return "parc";
        case MODE_CTR: return "ctr";
        case MODE_OFB: return "ofb";
        case MODE_POSCTRL: return "posctrl";
    }
    return "?";
}
static gen_mode_t parse_mode(const char *s) {
    if (!strcmp(s, "parc")) return MODE_PARC;
    if (!strcmp(s, "ctr")) return MODE_CTR;
    if (!strcmp(s, "ofb")) return MODE_OFB;
    if (!strcmp(s, "posctrl")) return MODE_POSCTRL;
    fprintf(stderr, "unknown mode %s\n", s);
    exit(2);
}

/* ---- checkpoint format ---- */
typedef struct {
    uint32_t magic;
    uint32_t mode;
    uint64_t k0, k1, c0, f0;
    uint64_t n_total;
    uint64_t blocks_done;
    uint64_t feedback_state; /* meaningful for parc/ofb; exiting feedback/register value */
    uint32_t num_threads;
    uint32_t num_buckets;
    uint64_t checksum;
    /* followed by num_threads*num_buckets uint64_t byte-offsets, in [t][b] order */
} ckpt_header_t;

/* nist_stream_gen.c writes blocks as big-endian bytes; route_output (the
   production bucket path) writes raw host order instead, which is fine
   since collision-counting only needs value equality, not a byte
   convention. The flat verify-output paths below write big-endian so a
   byte-for-byte diff against nist_stream_gen's output is meaningful. */
static uint64_t g_posctrl_mask = ~0ULL; /* overridable via POSCTRL_MASK_BITS env var, for validation at a narrower effective codomain */

static inline uint64_t to_be64(uint64_t x) {
    return ((x & 0x00000000000000FFULL) << 56) | ((x & 0x000000000000FF00ULL) << 40) |
           ((x & 0x0000000000FF0000ULL) << 24) | ((x & 0x00000000FF000000ULL) << 8)  |
           ((x & 0x000000FF00000000ULL) >> 8)  | ((x & 0x0000FF0000000000ULL) >> 24) |
           ((x & 0x00FF000000000000ULL) >> 40) | ((x & 0xFF00000000000000ULL) >> 56);
}

static uint64_t fnv1a(const void *data, size_t len, uint64_t seed) {
    const uint8_t *p = data;
    uint64_t h = seed ^ 0xcbf29ce484222325ULL;
    for (size_t i = 0; i < len; i++) { h ^= p[i]; h *= 0x100000001b3ULL; }
    return h;
}

static char rundir_g[1024];
/* Each helper gets its own static buffer -- NOT shared -- because
   rename(ckpt_tmp_path(), ckpt_path()) evaluates both arguments before the
   call, in unspecified order; a single shared buffer would make both
   pointers alias the same (last-written) string, silently turning the
   rename into a no-op/self-rename. */
static char path_buf_b[1600];
static const char *bpath(int t, int b) {
    snprintf(path_buf_b, sizeof(path_buf_b), "%s/b_%02d_%03d.bin", rundir_g, t, b);
    return path_buf_b;
}
static char path_buf_ckpt[1600];
static const char *ckpt_path(void) {
    snprintf(path_buf_ckpt, sizeof(path_buf_ckpt), "%s/checkpoint.bin", rundir_g);
    return path_buf_ckpt;
}
static char path_buf_ckpttmp[1600];
static const char *ckpt_tmp_path(void) {
    snprintf(path_buf_ckpttmp, sizeof(path_buf_ckpttmp), "%s/checkpoint.tmp", rundir_g);
    return path_buf_ckpttmp;
}

static int g_fds[MAX_THREADS][NUM_BUCKETS];
static uint64_t g_off[MAX_THREADS][NUM_BUCKETS]; /* current on-disk byte offset (== size) per file,
                                                      i.e. NOT counting whatever still sits in g_buf below */
/* Per-(thread,bucket) write buffer: outputs are spread uniformly across
   128 buckets, so one pwrite() per block would mean enormous numbers of
   tiny extending writes across 768 files. Buffering WBUF_CAP values per
   (thread, bucket) before each pwrite cuts syscall/metadata-update
   frequency by ~3 orders of magnitude. */
#define WBUF_CAP 4096
static uint64_t g_buf[MAX_THREADS][NUM_BUCKETS][WBUF_CAP];
static int g_bufcnt[MAX_THREADS][NUM_BUCKETS];

/* ---- index-tracking mode (for post-hoc collision verification: the
   normal "run"/finalize path only retains the aggregate count, not
   which values collided or where). Same checkpoint format (byte offsets don't care about record
   size); separate buffer so the normal "run" path is untouched. ---- */
typedef struct { uint64_t value; uint64_t counter; } idx_entry_t;
static int g_idx_mode = 0;
static idx_entry_t g_bufidx[MAX_THREADS][NUM_BUCKETS][WBUF_CAP];

static void flush_buffer(int t, int b) {
    int cnt = g_bufcnt[t][b];
    if (cnt == 0) return;
    if (g_idx_mode) {
        ssize_t want = (ssize_t)cnt * (ssize_t)sizeof(idx_entry_t);
        ssize_t w = pwrite(g_fds[t][b], g_bufidx[t][b], (size_t)want, (off_t)g_off[t][b]);
        if (w != want) { perror("pwrite bucket flush (idx)"); exit(1); }
        g_off[t][b] += (uint64_t)want;
    } else {
        ssize_t want = (ssize_t)cnt * (ssize_t)sizeof(uint64_t);
        ssize_t w = pwrite(g_fds[t][b], g_buf[t][b], (size_t)want, (off_t)g_off[t][b]);
        if (w != want) { perror("pwrite bucket flush"); exit(1); }
        g_off[t][b] += (uint64_t)want;
    }
    g_bufcnt[t][b] = 0;
}
static void flush_all_buffers(int nthreads) {
    for (int t = 0; t < nthreads; t++)
        for (int b = 0; b < NUM_BUCKETS; b++)
            flush_buffer(t, b);
}

static void open_bucket_files(int nthreads) {
    mkdir(rundir_g, 0755);
    for (int t = 0; t < nthreads; t++) {
        for (int b = 0; b < NUM_BUCKETS; b++) {
            int fd = open(bpath(t, b), O_RDWR | O_CREAT, 0644);
            if (fd < 0) { perror("open bucket"); exit(1); }
            g_fds[t][b] = fd;
        }
    }
}

static int write_checkpoint(gen_mode_t mode, uint64_t k0, uint64_t k1, uint64_t c0, uint64_t f0,
                             uint64_t n_total, uint64_t blocks_done, uint64_t feedback_state,
                             int nthreads) {
    /* 1) flush every in-memory write buffer to its fd, then fsync, so the
       on-disk sizes we're about to record actually reflect everything
       generated so far (not just what's been pwrite()'d out of g_buf). */
    flush_all_buffers(nthreads);
    for (int t = 0; t < nthreads; t++)
        for (int b = 0; b < NUM_BUCKETS; b++)
            fsync(g_fds[t][b]);

    ckpt_header_t h;
    memset(&h, 0, sizeof(h));
    h.magic = CKPT_MAGIC;
    h.mode = (uint32_t)mode;
    h.k0 = k0; h.k1 = k1; h.c0 = c0; h.f0 = f0;
    h.n_total = n_total;
    h.blocks_done = blocks_done;
    h.feedback_state = feedback_state;
    h.num_threads = (uint32_t)nthreads;
    h.num_buckets = NUM_BUCKETS;
    h.checksum = 0;

    size_t off_count = (size_t)nthreads * NUM_BUCKETS;
    uint64_t *offs = malloc(off_count * sizeof(uint64_t));
    for (int t = 0; t < nthreads; t++)
        for (int b = 0; b < NUM_BUCKETS; b++)
            offs[t * NUM_BUCKETS + b] = g_off[t][b];

    uint64_t sum = fnv1a(&h, sizeof(h), 0x1234);
    sum = fnv1a(offs, off_count * sizeof(uint64_t), sum);
    h.checksum = sum;

    FILE *f = fopen(ckpt_tmp_path(), "wb");
    if (!f) { perror("fopen ckpt tmp"); free(offs); return -1; }
    fwrite(&h, sizeof(h), 1, f);
    fwrite(offs, sizeof(uint64_t), off_count, f);
    fflush(f);
    fsync(fileno(f));
    fclose(f);
    free(offs);

    if (rename(ckpt_tmp_path(), ckpt_path()) != 0) { perror("rename ckpt"); return -1; }
    /* best-effort directory fsync for durability of the rename itself */
    int dfd = open(rundir_g, O_RDONLY);
    if (dfd >= 0) { fsync(dfd); close(dfd); }
    return 0;
}

/* Returns 1 if a valid checkpoint was loaded (and buckets truncated to match), 0 if fresh start. */
static int try_resume(gen_mode_t mode, uint64_t k0, uint64_t k1, uint64_t c0, uint64_t f0,
                       uint64_t n_total, int nthreads, uint64_t *blocks_done_out,
                       uint64_t *feedback_state_out) {
    FILE *f = fopen(ckpt_path(), "rb");
    if (!f) return 0;
    ckpt_header_t h;
    if (fread(&h, sizeof(h), 1, f) != 1) { fclose(f); fprintf(stderr, "WARNING: checkpoint unreadable, starting fresh\n"); return 0; }
    size_t off_count = (size_t)h.num_threads * h.num_buckets;
    uint64_t *offs = malloc(off_count * sizeof(uint64_t));
    size_t got = fread(offs, sizeof(uint64_t), off_count, f);
    fclose(f);
    if (got != off_count) { fprintf(stderr, "WARNING: checkpoint truncated, starting fresh\n"); free(offs); return 0; }

    uint64_t stored_sum = h.checksum;
    h.checksum = 0;
    uint64_t sum = fnv1a(&h, sizeof(h), 0x1234);
    sum = fnv1a(offs, off_count * sizeof(uint64_t), sum);
    if (sum != stored_sum) {
        fprintf(stderr, "WARNING: checkpoint checksum mismatch -- corrupt, starting fresh\n");
        free(offs); return 0;
    }
    if (h.magic != CKPT_MAGIC || h.mode != (uint32_t)mode || h.k0 != k0 || h.k1 != k1 ||
        h.c0 != c0 || h.f0 != f0 || h.n_total != n_total) {
        fprintf(stderr, "ERROR: checkpoint in %s does not match requested mode/key/n -- refusing to resume blindly.\n", rundir_g);
        fprintf(stderr, "       (checkpoint: mode=%u k0=%016llx k1=%016llx c0=%016llx f0=%016llx n=%llu)\n",
                h.mode, (unsigned long long)h.k0, (unsigned long long)h.k1,
                (unsigned long long)h.c0, (unsigned long long)h.f0, (unsigned long long)h.n_total);
        free(offs); exit(3);
    }
    if ((int)h.num_threads != nthreads) {
        fprintf(stderr, "NOTE: checkpoint was taken with %u threads, resuming with %d -- fine, thread assignment is per-segment only.\n",
                h.num_threads, nthreads);
    }
    /* Truncate every (t,b) bucket file to its checkpointed size -- discards any
       partially-written segment from a crash after the last successful checkpoint. */
    int ckpt_threads = (int)h.num_threads;
    for (int t = 0; t < ckpt_threads && t < nthreads; t++) {
        for (int b = 0; b < NUM_BUCKETS; b++) {
            uint64_t sz = offs[t * NUM_BUCKETS + b];
            if (ftruncate(g_fds[t][b], (off_t)sz) != 0) perror("ftruncate resume");
            g_off[t][b] = sz;
        }
    }
    free(offs);
    *blocks_done_out = h.blocks_done;
    *feedback_state_out = h.feedback_state;
    fprintf(stderr, "Resumed %s from checkpoint: %llu / %llu blocks already done.\n",
            rundir_g, (unsigned long long)h.blocks_done, (unsigned long long)n_total);
    return 1;
}

/* ---- per-segment worker ---- */
typedef struct {
    int tid;
    gen_mode_t mode;
    uint64_t k0, k1;
    uint64_t seg_start_counter; /* c0 + global block index of this thread's first block */
    uint64_t seg_len;           /* number of blocks this thread handles in this segment */
    uint64_t feed_in;           /* feedback value entering this thread's sub-chunk (parc only) */
    uint64_t feed_out;          /* feedback value exiting this thread's sub-chunk (parc only) -- output */
    uint64_t chunk_xor;         /* XOR of d_i over this sub-chunk (parc pass-1 only) -- output */
} worker_arg_t;

static void route_output(int tid, uint64_t value) {
    int b = (int)(value >> (64 - BUCKET_BITS));
    int cnt = g_bufcnt[tid][b];
    g_buf[tid][b][cnt] = value;
    g_bufcnt[tid][b] = cnt + 1;
    if (g_bufcnt[tid][b] == WBUF_CAP) flush_buffer(tid, b);
}
static void route_output_idx(int tid, uint64_t value, uint64_t counter) {
    int b = (int)(value >> (64 - BUCKET_BITS));
    int cnt = g_bufcnt[tid][b];
    g_bufidx[tid][b][cnt].value = value;
    g_bufidx[tid][b][cnt].counter = counter;
    g_bufcnt[tid][b] = cnt + 1;
    if (g_bufcnt[tid][b] == WBUF_CAP) flush_buffer(tid, b);
}

/* PARC pass 1: compute chunk_xor = XOR of d_i=f_i^r_i over the sub-chunk; no output written yet. */
static void *parc_pass1(void *argp) {
    worker_arg_t *a = argp;
    prince_key_t K = { a->k0, a->k1 };
    uint64_t x = 0;
    for (uint64_t i = 0; i < a->seg_len; i++) {
        uint64_t c = a->seg_start_counter + i;
        uint64_t f = prince_encrypt(c, K);
        uint64_t r = prince_reflect_encrypt(c, a->k0, a->k1);
        x ^= (f ^ r);
    }
    a->chunk_xor = x;
    return NULL;
}
/* PARC pass 2: recompute f_i,r_i (cheap vs. the crypto itself being the point) and
   write output_i = f_i ^ running_feedback; running_feedback ^= (f_i^r_i) each step. */
static void *parc_pass2(void *argp) {
    worker_arg_t *a = argp;
    prince_key_t K = { a->k0, a->k1 };
    uint64_t fb = a->feed_in;
    for (uint64_t i = 0; i < a->seg_len; i++) {
        uint64_t c = a->seg_start_counter + i;
        uint64_t f = prince_encrypt(c, K);
        uint64_t r = prince_reflect_encrypt(c, a->k0, a->k1);
        uint64_t out = f ^ fb;
        route_output(a->tid, out);
        fb ^= (f ^ r);
    }
    a->feed_out = fb;
    return NULL;
}
/* Same as parc_pass2, but also tags each output with its counter (= c0 +
   global block index), so finalizeidx can report exactly which positions
   collided, not just that some pair did. */
static void *parc_pass2_idx(void *argp) {
    worker_arg_t *a = argp;
    prince_key_t K = { a->k0, a->k1 };
    uint64_t fb = a->feed_in;
    for (uint64_t i = 0; i < a->seg_len; i++) {
        uint64_t c = a->seg_start_counter + i;
        uint64_t f = prince_encrypt(c, K);
        uint64_t r = prince_reflect_encrypt(c, a->k0, a->k1);
        uint64_t out = f ^ fb;
        route_output_idx(a->tid, out, c);
        fb ^= (f ^ r);
    }
    a->feed_out = fb;
    return NULL;
}
static void *ctr_worker(void *argp) {
    worker_arg_t *a = argp;
    prince_key_t K = { a->k0, a->k1 };
    for (uint64_t i = 0; i < a->seg_len; i++) {
        uint64_t c = a->seg_start_counter + i;
        route_output(a->tid, prince_encrypt(c, K));
    }
    return NULL;
}
static void *posctrl_worker(void *argp) {
    worker_arg_t *a = argp;
    prince_key_t Ka = { a->k0, a->k1 };
    prince_key_t Kb = { ~a->k0, a->k1 };
    for (uint64_t i = 0; i < a->seg_len; i++) {
        uint64_t c = a->seg_start_counter + i;
        uint64_t va = prince_encrypt(c, Ka);
        uint64_t vb = prince_encrypt(c, Kb);
        uint64_t combined = ((va & 0xFFFFFFFF00000000ULL) | (vb & 0x00000000FFFFFFFFULL)) & g_posctrl_mask;
        route_output(a->tid, combined);
    }
    return NULL;
}

typedef struct { uint64_t start, len, c0, k0, k1; int fd; gen_mode_t m; } fargs_t;
static void *flatworker(void *p) {
    fargs_t *a = p;
    prince_key_t Ka = { a->k0, a->k1 };
    prince_key_t Kb = { ~a->k0, a->k1 };
    for (uint64_t i = 0; i < a->len; i++) {
        uint64_t c = a->c0 + a->start + i;
        uint64_t v;
        if (a->m == MODE_CTR) v = prince_encrypt(c, Ka);
        else {
            uint64_t va = prince_encrypt(c, Ka), vb = prince_encrypt(c, Kb);
            v = ((va & 0xFFFFFFFF00000000ULL) | (vb & 0x00000000FFFFFFFFULL)) & g_posctrl_mask;
        }
        uint64_t vbe = to_be64(v);
        pwrite(a->fd, &vbe, 8, (off_t)((a->start + i) * 8));
    }
    return NULL;
}

static double now_sec(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

/* Optional milestone hook, off unless COLLISION_MILESTONE_CMD is set (see header). */
static void milestone(const char *rundir, const char *label, uint64_t blocks_done, uint64_t n_total, double elapsed_sec) {
    const char *hook = getenv("COLLISION_MILESTONE_CMD");
    if (!hook || !*hook) return;
    char cmd[2048];
    snprintf(cmd, sizeof(cmd),
        "%s \"%s\" %llu %llu %.1f 2>>\"%s/milestone_errors.log\"",
        hook, label, (unsigned long long)blocks_done, (unsigned long long)n_total, elapsed_sec, rundir);
    int rc = system(cmd);
    (void)rc; /* best-effort: a hook failure must never abort the run */
}

static void run_mode(gen_mode_t mode, uint64_t k0, uint64_t k1, uint64_t c0, uint64_t f0,
                      uint64_t n_total, const char *rundir, int nthreads, const char *label) {
    strncpy(rundir_g, rundir, sizeof(rundir_g) - 1);
    if (mode == MODE_OFB) nthreads = 1; /* strictly sequential; see header comment */
    if (nthreads > MAX_THREADS) nthreads = MAX_THREADS;
    open_bucket_files(nthreads);

    uint64_t blocks_done = 0, feedback_state = f0;
    int resumed = try_resume(mode, k0, k1, c0, f0, n_total, nthreads, &blocks_done, &feedback_state);
    if (!resumed) {
        fprintf(stderr, "Starting fresh run %s: mode=%s n=%llu threads=%d\n", rundir, mode_name(mode), (unsigned long long)n_total, nthreads);
        write_checkpoint(mode, k0, k1, c0, f0, n_total, 0, f0, nthreads); /* establish a valid checkpoint at block 0 */
    }

    double t_run_start = now_sec();
    double t_last_milestone = t_run_start;
    uint64_t blocks_at_last_milestone = blocks_done;
    int seg_idx = 0;

    while (blocks_done < n_total) {
        uint64_t seg_len = SEG_BLOCKS;
        if (seg_len > n_total - blocks_done) seg_len = n_total - blocks_done;

        pthread_t th[MAX_THREADS];
        worker_arg_t args[MAX_THREADS];

        if (mode == MODE_PARC) {
            /* split seg_len across nthreads contiguous sub-chunks */
            uint64_t base = seg_len / nthreads, rem = seg_len % nthreads, off = 0;
            uint64_t starts[MAX_THREADS], lens[MAX_THREADS];
            for (int t = 0; t < nthreads; t++) {
                uint64_t l = base + (t < (int)rem ? 1 : 0);
                starts[t] = off; lens[t] = l; off += l;
            }
            /* pass 1: parallel chunk XOR sums */
            for (int t = 0; t < nthreads; t++) {
                args[t].tid = t; args[t].mode = mode; args[t].k0 = k0; args[t].k1 = k1;
                args[t].seg_start_counter = c0 + blocks_done + starts[t];
                args[t].seg_len = lens[t];
                pthread_create(&th[t], NULL, parc_pass1, &args[t]);
            }
            for (int t = 0; t < nthreads; t++) pthread_join(th[t], NULL);
            /* sequential fixup: exclusive prefix XOR of chunk sums, starting from feedback_state */
            uint64_t running = feedback_state;
            uint64_t feed_in[MAX_THREADS];
            for (int t = 0; t < nthreads; t++) {
                feed_in[t] = running;
                running ^= args[t].chunk_xor;
            }
            /* pass 2: parallel final output, using each chunk's correct starting feedback */
            for (int t = 0; t < nthreads; t++) {
                args[t].feed_in = feed_in[t];
                pthread_create(&th[t], NULL, g_idx_mode ? parc_pass2_idx : parc_pass2, &args[t]);
            }
            for (int t = 0; t < nthreads; t++) pthread_join(th[t], NULL);
            feedback_state = running; /* == XOR of all chunk sums combined with entering state == exiting state */
        } else if (mode == MODE_OFB) {
            /* strictly sequential: one thread, feedback_state is the running register */
            prince_key_t K = { k0, k1 };
            uint64_t reg = feedback_state;
            for (uint64_t i = 0; i < seg_len; i++) {
                reg = prince_encrypt(reg, K);
                route_output(0, reg);
            }
            feedback_state = reg;
        } else { /* CTR or POSCTRL: fully parallel, no feedback state */
            uint64_t base = seg_len / nthreads, rem = seg_len % nthreads, off = 0;
            for (int t = 0; t < nthreads; t++) {
                uint64_t l = base + (t < (int)rem ? 1 : 0);
                args[t].tid = t; args[t].mode = mode; args[t].k0 = k0; args[t].k1 = k1;
                args[t].seg_start_counter = c0 + blocks_done + off;
                args[t].seg_len = l;
                off += l;
                pthread_create(&th[t], NULL, mode == MODE_CTR ? ctr_worker : posctrl_worker, &args[t]);
            }
            for (int t = 0; t < nthreads; t++) pthread_join(th[t], NULL);
        }

        blocks_done += seg_len;
        seg_idx++;
        write_checkpoint(mode, k0, k1, c0, f0, n_total, blocks_done, feedback_state, nthreads);
        if (g_idx_mode) {
            /* Unlike checkpoint.bin (overwritten every segment, so only the
               latest state survives), this log is append-only: it lets a
               later verification step jump to the nearest retained
               (counter, feedback) state close to a target index instead of
               re-deriving from c0/f0 across the whole run. */
            char segpath[1200];
            snprintf(segpath, sizeof(segpath), "%s/segment_checkpoints.csv", rundir_g);
            FILE *sf = fopen(segpath, "a");
            if (sf) {
                fprintf(sf, "%llu,%016llx\n", (unsigned long long)blocks_done, (unsigned long long)feedback_state);
                fclose(sf);
            }
        }

        double t_now = now_sec();
        fprintf(stderr, "[%s] segment %d done: %llu / %llu blocks (%.2f%%), %.1fs elapsed\n",
                rundir, seg_idx, (unsigned long long)blocks_done, (unsigned long long)n_total,
                100.0 * blocks_done / n_total, t_now - t_run_start);

        /* milestone: roughly every 8 segments (~ a few hundred million blocks) or at completion */
        if (seg_idx % 8 == 0 || blocks_done == n_total) {
            milestone(rundir, label, blocks_done, n_total, t_now - t_run_start);
            t_last_milestone = t_now;
            blocks_at_last_milestone = blocks_done;
        }
        (void)t_last_milestone; (void)blocks_at_last_milestone;
    }

    for (int t = 0; t < nthreads; t++)
        for (int b = 0; b < NUM_BUCKETS; b++)
            close(g_fds[t][b]);
    fprintf(stderr, "[%s] generation complete: %llu blocks, %.1fs total\n", rundir, (unsigned long long)n_total, now_sec() - t_run_start);
}

/* ---- verify mode: flat ordered output for small N, to diff against nist_stream_gen ---- */
static void run_verify(gen_mode_t mode, uint64_t k0, uint64_t k1, uint64_t c0, uint64_t f0,
                        uint64_t n_total, const char *flatfile, int nthreads) {
    int fd = open(flatfile, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { perror("open flatfile"); exit(1); }
    if (ftruncate(fd, (off_t)(n_total * 8)) != 0) perror("ftruncate flatfile");

    if (mode == MODE_PARC) {
        uint64_t base = n_total / nthreads, rem = n_total % nthreads, off = 0;
        pthread_t th[MAX_THREADS];
        uint64_t starts[MAX_THREADS];
        worker_arg_t args[MAX_THREADS];
        for (int t = 0; t < nthreads; t++) {
            uint64_t l = base + (t < (int)rem ? 1 : 0);
            args[t].tid = t; args[t].k0 = k0; args[t].k1 = k1;
            args[t].seg_start_counter = c0 + off; args[t].seg_len = l;
            starts[t] = off;
            off += l;
            pthread_create(&th[t], NULL, parc_pass1, &args[t]);
        }
        for (int t = 0; t < nthreads; t++) pthread_join(th[t], NULL);
        uint64_t running = f0, feed_in[MAX_THREADS];
        for (int t = 0; t < nthreads; t++) { feed_in[t] = running; running ^= args[t].chunk_xor; }
        for (int t = 0; t < nthreads; t++) {
            args[t].feed_in = feed_in[t];
            /* write directly at the right flat offset instead of bucketing */
            prince_key_t K = { k0, k1 };
            uint64_t fb = feed_in[t];
            for (uint64_t i = 0; i < args[t].seg_len; i++) {
                uint64_t c = args[t].seg_start_counter + i;
                uint64_t f = prince_encrypt(c, K);
                uint64_t r = prince_reflect_encrypt(c, k0, k1);
                uint64_t outv = f ^ fb;
                uint64_t outbe = to_be64(outv);
                pwrite(fd, &outbe, 8, (off_t)((starts[t] + i) * 8));
                fb ^= (f ^ r);
            }
        }
    } else if (mode == MODE_OFB) {
        prince_key_t K = { k0, k1 };
        uint64_t reg = f0;
        for (uint64_t i = 0; i < n_total; i++) {
            reg = prince_encrypt(reg, K);
            uint64_t regbe = to_be64(reg);
            pwrite(fd, &regbe, 8, (off_t)(i * 8));
        }
    } else {
        uint64_t base = n_total / nthreads, rem = n_total % nthreads, off = 0;
        pthread_t th[MAX_THREADS];
        fargs_t fa[MAX_THREADS];
        uint64_t starts[MAX_THREADS], lens[MAX_THREADS];
        for (int t = 0; t < nthreads; t++) {
            uint64_t l = base + (t < (int)rem ? 1 : 0);
            starts[t] = off; lens[t] = l; off += l;
        }
        for (int t = 0; t < nthreads; t++) {
            fa[t] = (fargs_t){ starts[t], lens[t], c0, k0, k1, fd, mode };
            pthread_create(&th[t], NULL, flatworker, &fa[t]);
        }
        for (int t = 0; t < nthreads; t++) pthread_join(th[t], NULL);
    }
    close(fd);
}

/* ---- finalize: read each bucket (across all per-thread files), sort, count collisions ---- */
static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}
static void run_finalize(const char *rundir, const char *csv_path, const char *run_label) {
    strncpy(rundir_g, rundir, sizeof(rundir_g) - 1);
    FILE *f = fopen(ckpt_path(), "rb");
    if (!f) { fprintf(stderr, "no checkpoint in %s\n", rundir); exit(1); }
    ckpt_header_t h;
    fread(&h, sizeof(h), 1, f);
    size_t off_count = (size_t)h.num_threads * h.num_buckets;
    uint64_t *offs = malloc(off_count * sizeof(uint64_t));
    fread(offs, sizeof(uint64_t), off_count, f);
    fclose(f);
    if (h.blocks_done != h.n_total) {
        fprintf(stderr, "run %s not complete yet: %llu / %llu\n", rundir,
                (unsigned long long)h.blocks_done, (unsigned long long)h.n_total);
        exit(1);
    }

    unsigned __int128 total_pairs = 0;
    uint64_t total_values = 0;
    for (int b = 0; b < (int)h.num_buckets; b++) {
        size_t cap = 0;
        for (int t = 0; t < (int)h.num_threads; t++) cap += offs[t * h.num_buckets + b] / 8;
        uint64_t *buf = malloc(cap * sizeof(uint64_t));
        size_t n = 0;
        for (int t = 0; t < (int)h.num_threads; t++) {
            FILE *bf = fopen(bpath(t, b), "rb");
            if (!bf) continue;
            size_t cnt = offs[t * h.num_buckets + b] / 8;
            size_t got = fread(buf + n, 8, cnt, bf);
            n += got;
            fclose(bf);
        }
        qsort(buf, n, sizeof(uint64_t), cmp_u64);
        size_t run_i = 0;
        while (run_i < n) {
            size_t run_j = run_i + 1;
            while (run_j < n && buf[run_j] == buf[run_i]) run_j++;
            uint64_t k = run_j - run_i;
            if (k > 1) total_pairs += (unsigned __int128)k * (k - 1) / 2;
            run_i = run_j;
        }
        total_values += n;
        free(buf);
    }
    free(offs);
    /* Bucket files are not deleted here; use the separate "cleanup"
       subcommand once the results derived from them have been saved. */

    double n_d = (double)h.n_total;
    double expected = n_d * (n_d - 1.0) / 18446744073709551616.0 / 2.0; /* N(N-1)/2^65 */
    char hi[64]; unsigned long long pairs_hi = (unsigned long long)total_pairs;
    snprintf(hi, sizeof(hi), "%llu", pairs_hi);

    printf("FINALIZE %s: n=%llu values_counted=%llu observed_collisions=%s expected=%.6f\n",
           run_label, (unsigned long long)h.n_total, (unsigned long long)total_values, hi, expected);

    FILE *csv = fopen(csv_path, "a");
    if (csv) {
        time_t now = time(NULL);
        fprintf(csv, "%s,%s,%llu,%llu,%s,%.6f,%ld\n",
                run_label, mode_name((gen_mode_t)h.mode), (unsigned long long)h.n_total,
                (unsigned long long)total_values, hi, expected, (long)now);
        fclose(csv);
    }
    /* checkpoint and bucket files are left in place; deletion is the
       separate "cleanup" step. */
}

static int cmp_idx(const void *a, const void *b) {
    const idx_entry_t *x = a, *y = b;
    return (x->value > y->value) - (x->value < y->value);
}
/* Same as run_finalize, but buckets hold (value, counter) pairs: for every
   pair of positions with an equal value, emits the exact (i, j, value),
   not just the count. Does not delete the rundir's bucket files (kept
   until each pair has been independently confirmed). */
/* Deletes just the bucket files (the bulk of the disk use) for a rundir,
   leaving checkpoint.bin (and, for idx runs, segment_checkpoints.csv) as a
   small audit trail. Separate from finalize/finalizeidx and never run
   automatically: run it only after the results derived from the buckets
   have been saved. */
static void run_cleanup(const char *rundir) {
    strncpy(rundir_g, rundir, sizeof(rundir_g) - 1);
    FILE *f = fopen(ckpt_path(), "rb");
    if (!f) { fprintf(stderr, "no checkpoint in %s, nothing to clean up\n", rundir); exit(1); }
    ckpt_header_t h;
    fread(&h, sizeof(h), 1, f);
    fclose(f);
    int deleted = 0;
    for (int t = 0; t < (int)h.num_threads; t++)
        for (int b = 0; b < (int)h.num_buckets; b++)
            if (unlink(bpath(t, b)) == 0) deleted++;
    printf("cleanup %s: removed %d bucket files\n", rundir, deleted);
}

static void run_finalize_idx(const char *rundir, const char *out_csv, uint64_t c0) {
    strncpy(rundir_g, rundir, sizeof(rundir_g) - 1);
    FILE *f = fopen(ckpt_path(), "rb");
    if (!f) { fprintf(stderr, "no checkpoint in %s\n", rundir); exit(1); }
    ckpt_header_t h;
    fread(&h, sizeof(h), 1, f);
    size_t off_count = (size_t)h.num_threads * h.num_buckets;
    uint64_t *offs = malloc(off_count * sizeof(uint64_t));
    fread(offs, sizeof(uint64_t), off_count, f);
    fclose(f);
    if (h.blocks_done != h.n_total) {
        fprintf(stderr, "run %s not complete yet: %llu / %llu\n", rundir,
                (unsigned long long)h.blocks_done, (unsigned long long)h.n_total);
        exit(1);
    }

    FILE *out = fopen(out_csv, "w");
    if (!out) { perror("fopen out_csv"); exit(1); }
    fprintf(out, "index_i,index_j,counter_i,counter_j,distance,value_hex\n");

    unsigned __int128 total_pairs = 0;
    for (int b = 0; b < (int)h.num_buckets; b++) {
        size_t cap = 0;
        for (int t = 0; t < (int)h.num_threads; t++) cap += offs[t * h.num_buckets + b] / sizeof(idx_entry_t);
        idx_entry_t *buf = malloc(cap * sizeof(idx_entry_t));
        size_t n = 0;
        for (int t = 0; t < (int)h.num_threads; t++) {
            FILE *bf = fopen(bpath(t, b), "rb");
            if (!bf) continue;
            size_t cnt = offs[t * h.num_buckets + b] / sizeof(idx_entry_t);
            size_t got = fread(buf + n, sizeof(idx_entry_t), cnt, bf);
            n += got;
            fclose(bf);
        }
        qsort(buf, n, sizeof(idx_entry_t), cmp_idx);
        size_t run_i = 0;
        while (run_i < n) {
            size_t run_j = run_i + 1;
            while (run_j < n && buf[run_j].value == buf[run_i].value) run_j++;
            uint64_t k = (uint64_t)(run_j - run_i);
            if (k > 1) {
                /* emit every pair within this equal-value run (k>2 would mean a
                   triple+ collision, handled the same way) */
                for (uint64_t p = run_i; p < run_j; p++) {
                    for (uint64_t q = p + 1; q < run_j; q++) {
                        uint64_t ci = buf[p].counter, cj = buf[q].counter;
                        uint64_t ii = ci - c0, jj = cj - c0;
                        if (ii > jj) { uint64_t t2 = ii; ii = jj; jj = t2; uint64_t t3 = ci; ci = cj; cj = t3; }
                        fprintf(out, "%llu,%llu,%016llx,%016llx,%llu,%016llx\n",
                                (unsigned long long)ii, (unsigned long long)jj,
                                (unsigned long long)ci, (unsigned long long)cj,
                                (unsigned long long)(jj - ii), (unsigned long long)buf[p].value);
                        total_pairs++;
                    }
                }
            }
            run_i = run_j;
        }
        free(buf);
    }
    fclose(out);
    free(offs);
    printf("FINALIZEIDX: %llu pairs written to %s (bucket files left in place)\n",
           (unsigned long long)total_pairs, out_csv);
}

int main(int argc, char **argv) {
    const char *maskenv = getenv("POSCTRL_MASK_BITS");
    if (maskenv) {
        int bits = atoi(maskenv);
        if (bits > 0 && bits < 64) g_posctrl_mask = (1ULL << bits) - 1;
        fprintf(stderr, "POSCTRL_MASK_BITS=%s -> mask=%016llx\n", maskenv, (unsigned long long)g_posctrl_mask);
    }
    if (argc < 2) goto usage;
    if (!strcmp(argv[1], "run")) {
        if (argc != 10) goto usage;
        gen_mode_t mode = parse_mode(argv[2]);
        uint64_t k0 = strtoull(argv[3], NULL, 16);
        uint64_t k1 = strtoull(argv[4], NULL, 16);
        uint64_t c0 = strtoull(argv[5], NULL, 16);
        uint64_t f0 = strtoull(argv[6], NULL, 16);
        uint64_t n = strtoull(argv[7], NULL, 10);
        const char *rundir = argv[8];
        int threads = atoi(argv[9]);
        const char *slash = strrchr(rundir, '/');
        const char *label = slash ? slash + 1 : rundir; /* basename of rundir, e.g. "parc_key0" */
        run_mode(mode, k0, k1, c0, f0, n, rundir, threads, label);
        return 0;
    } else if (!strcmp(argv[1], "verify")) {
        if (argc != 10) goto usage;
        gen_mode_t mode = parse_mode(argv[2]);
        uint64_t k0 = strtoull(argv[3], NULL, 16);
        uint64_t k1 = strtoull(argv[4], NULL, 16);
        uint64_t c0 = strtoull(argv[5], NULL, 16);
        uint64_t f0 = strtoull(argv[6], NULL, 16);
        uint64_t n = strtoull(argv[7], NULL, 10);
        const char *flatfile = argv[8];
        int threads = atoi(argv[9]);
        run_verify(mode, k0, k1, c0, f0, n, flatfile, threads);
        return 0;
    } else if (!strcmp(argv[1], "finalize")) {
        if (argc != 5) goto usage;
        run_finalize(argv[2], argv[3], argv[4]);
        return 0;
    } else if (!strcmp(argv[1], "runidx")) {
        /* parc only: index-tracking run, for finalizeidx */
        if (argc != 10) goto usage;
        gen_mode_t mode = parse_mode(argv[2]);
        if (mode != MODE_PARC) { fprintf(stderr, "runidx only supports parc\n"); exit(2); }
        uint64_t k0 = strtoull(argv[3], NULL, 16);
        uint64_t k1 = strtoull(argv[4], NULL, 16);
        uint64_t c0 = strtoull(argv[5], NULL, 16);
        uint64_t f0 = strtoull(argv[6], NULL, 16);
        uint64_t n = strtoull(argv[7], NULL, 10);
        const char *rundir = argv[8];
        int threads = atoi(argv[9]);
        const char *slash = strrchr(rundir, '/');
        const char *label = slash ? slash + 1 : rundir;
        g_idx_mode = 1;
        run_mode(mode, k0, k1, c0, f0, n, rundir, threads, label);
        return 0;
    } else if (!strcmp(argv[1], "finalizeidx")) {
        if (argc != 5) goto usage;
        uint64_t c0 = strtoull(argv[4], NULL, 16);
        run_finalize_idx(argv[2], argv[3], c0);
        return 0;
    } else if (!strcmp(argv[1], "cleanup")) {
        if (argc != 3) goto usage;
        run_cleanup(argv[2]);
        return 0;
    }
usage:
    fprintf(stderr,
        "Usage:\n"
        "  %s run <parc|ctr|ofb|posctrl> <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <rundir> <threads>\n"
        "  %s verify <parc|ctr|ofb|posctrl> <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <flatfile> <threads>\n"
        "  %s finalize <rundir> <csv_path> <run_label>\n"
        "  %s runidx parc <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <rundir> <threads>\n"
        "  %s finalizeidx <rundir> <out_csv> <c0hex>\n"
        "  %s cleanup <rundir>   (deletes bucket files only -- run ONLY after results are saved+committed)\n",
        argv[0], argv[0], argv[0], argv[0], argv[0], argv[0]);
    return 2;
}
