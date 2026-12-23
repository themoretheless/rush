// Planets that attract each other
#include "kernel.h"
#include <math.h>

struct body { double x, y, z, vx, vy, vz, mass; };

static KEEP void advance(struct body *b, int64_t n, double dt) {
    for (int64_t i = 0; i < n; i++) {
        struct body *p = &b[i];
        for (int64_t j = i + 1; j < n; j++) {
            struct body *q = &b[j];
            double dx = p->x - q->x, dy = p->y - q->y, dz = p->z - q->z;
            double d2 = dx * dx + dy * dy + dz * dz;
            double mag = dt / (d2 * sqrt(d2));
            p->vx -= dx * q->mass * mag;
            p->vy -= dy * q->mass * mag;
            p->vz -= dz * q->mass * mag;
            q->vx += dx * p->mass * mag;
            q->vy += dy * p->mass * mag;
            q->vz += dz * p->mass * mag;
        }
    }
    for (int64_t i = 0; i < n; i++) {
        b[i].x += dt * b[i].vx;
        b[i].y += dt * b[i].vy;
        b[i].z += dt * b[i].vz;
    }
}

int main(void) {
    static struct body b[5];
    for (int64_t i = 0; i < 5; i++) {
        b[i].x = i * 3.0 - 4.0;
        b[i].y = i * i * 0.5;
        b[i].z = 1.0 - i;
        b[i].mass = 1.0 / (i + 1);
    }
    for (int64_t s = 0; s < 20; s++) advance(b, 5, 0.01);
    for (int64_t i = 0; i < 5; i++) rt_test_print_f64(b[i].x);
    return 0;
}
