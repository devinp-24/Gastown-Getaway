// Synthesises a seamless loop of an engine at one speed: every cylinder's exhaust pulse in
// firing order, through its own header pipe, its bank's exhaust and a muffler, plus intake
// roar and valve noise. Built and run by tools/make_sounds.py.
//
// Reads "name value..." lines on stdin, writes 32-bit float samples at 64 kHz to stdout.
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define FS 64000.0
#define MAXC 16
#define BUF 8192

static unsigned rs = 1;
static double rnd(void) { rs ^= rs << 13; rs ^= rs >> 17; rs ^= rs << 5; return rs / 4294967296.0 * 2.0 - 1.0; }

typedef struct { double b[BUF]; int d; double lp, k, g; } Pipe;  // closed at the valves, open at the end
static double pipe(Pipe *p, long n, double in) {
	double back = p->b[(n - 2 * p->d + 4 * BUF) % BUF];
	p->lp += p->k * (back - p->lp);
	double w = in - p->g * p->lp;
	p->b[n % BUF] = w;
	return p->b[(n - p->d + 4 * BUF) % BUF];
}
typedef struct { double b0, b1, b2, a1, a2, x1, x2, y1, y2; } Bq;
static double bq(Bq *f, double x) {
	double y = f->b0 * x + f->b1 * f->x1 + f->b2 * f->x2 - f->a1 * f->y1 - f->a2 * f->y2;
	f->x2 = f->x1; f->x1 = x; f->y2 = f->y1; f->y1 = y; return y;
}
static void lowpass(Bq *f, double fc, double q) {
	double w = 2 * M_PI * fc / FS, al = sin(w) / (2 * q), c = cos(w), a = 1 + al;
	memset(f, 0, sizeof *f); f->b0 = f->b2 = (1 - c) / 2 / a; f->b1 = (1 - c) / a; f->a1 = -2 * c / a; f->a2 = (1 - al) / a;
}
static void peak(Bq *f, double fc, double q, double db) {
	double A = pow(10, db / 40), w = 2 * M_PI * fc / FS, al = sin(w) / (2 * q), c = cos(w), a = 1 + al / A;
	memset(f, 0, sizeof *f); f->b0 = (1 + al * A) / a; f->b1 = -2 * c / a; f->b2 = (1 - al * A) / a; f->a1 = -2 * c / a; f->a2 = (1 - al / A) / a;
}
static void band(Bq *f, double fc, double q) {
	double w = 2 * M_PI * fc / FS, al = sin(w) / (2 * q), c = cos(w), a = 1 + al;
	memset(f, 0, sizeof *f); f->b0 = al / a; f->b2 = -al / a; f->a1 = -2 * c / a; f->a2 = (1 - al) / a;
}

int main(void) {
	int cyl = 4, bank[MAXC] = {0}, cycles = 16;
	double fire[MAXC] = {0}, head[MAXC], pipe_len[2] = {2.6, 2.9}, rpm = 3000, load = 1, muffle = 1800, boom = 95, boom_db = 5,
		drive = 1.5, rough = 0.25, vary = 0.07, intake = 0.25, valves = 0.05, sharp = 1.0, ring = 0.45, knock = 0, seed = 1, split = 0.0, edge = 7, bright = 260, flow = 0.5;
	for (int i = 0; i < MAXC; i++) head[i] = 0.7;
	char k[64];
	while (scanf("%63s", k) == 1) {
#define ONE(n) else if (!strcmp(k, #n)) { if (scanf("%lf", &n) != 1) return 2; }
#define ARR(n) else if (!strcmp(k, #n)) { for (int i = 0; i < cyl; i++) if (scanf("%lf", &n[i]) != 1) return 2; }
		if (!strcmp(k, "cyl")) { if (scanf("%d", &cyl) != 1) return 2; }
		else if (!strcmp(k, "cycles")) { if (scanf("%d", &cycles) != 1) return 2; }
		else if (!strcmp(k, "bank")) { for (int i = 0; i < cyl; i++) if (scanf("%d", &bank[i]) != 1) return 2; }
		else if (!strcmp(k, "pipes")) { if (scanf("%lf %lf", &pipe_len[0], &pipe_len[1]) != 2) return 2; }
		ARR(fire) ARR(head) ONE(rpm) ONE(load) ONE(muffle) ONE(boom) ONE(boom_db) ONE(drive) ONE(rough) ONE(vary) ONE(intake)
		ONE(valves) ONE(sharp) ONE(ring) ONE(knock) ONE(seed) ONE(split) ONE(edge) ONE(bright) ONE(flow)
		else return 3;
	}
	long len = 2 * lround(cycles * 120.0 / rpm * FS / 2);
	double step = cycles * 720.0 / len;  // degrees a sample: a whole number of cycles
	float *noise = malloc(len * sizeof *noise), *out = malloc(len * sizeof *out);
	rs = 12345u * (unsigned)seed + 77u;
	for (int i = 0; i < 40; i++) rnd();
	for (long i = 0; i < len; i++) noise[i] = rnd();
	double *amp = malloc(cycles * cyl * sizeof *amp), own[MAXC];
	for (int c = 0; c < cyl; c++) own[c] = 1 + 0.5 * vary * rnd();
	for (int i = 0; i < cycles * cyl; i++) amp[i] = own[i % cyl] * (1 + vary * (0.6 + 0.9 * (1 - load)) * rnd());
	static Pipe hp[MAXC], ex[2];
	double c0 = 480;  // speed of sound in hot exhaust
	for (int c = 0; c < cyl; c++) { hp[c].d = lround(head[c] / c0 * FS); hp[c].k = 0.45; hp[c].g = 0.32; }
	for (int b = 0; b < 2; b++) { ex[b].d = lround(pipe_len[b] / c0 * FS); ex[b].k = 0.16; ex[b].g = ring; }
	Bq mu[2], mu2[2], bo, in1, tick, kn, top;
	for (int b = 0; b < 2; b++) { lowpass(&mu[b], muffle * (0.55 + 0.45 * load), 0.8); lowpass(&mu2[b], muffle * 2.2, 0.6); }
	peak(&bo, boom, 1.4, boom_db); band(&in1, 750, 0.6); band(&tick, 5200, 1.2); band(&kn, 2600, 0.9); lowpass(&top, 12000, 0.7);
	double hpx = 0, hpy = 0, was[2] = {0, 0};
	Bq rush; band(&rush, 1900, 0.45);
	double width = (9 + rpm * 0.0009) / sharp;  // the blowdown's length in degrees grows with revs
	for (int pass = 0; pass < 3; pass++)
		for (long i = 0; i < len; i++) {
			long n = pass * len + i;
			double th = i * step, col[2] = {0, 0}, suck = 0, ticks = 0, bang = 0;
			double hiss = noise[i], hiss2 = noise[(i * 7 + 13) % len];
			for (int c = 0; c < cyl; c++) {
				double at = th - fire[c] + 720;
				int cy = ((int)floor(at / 720) - 1 + cycles) % cycles;
				double a = fmod(at, 720), x = (a - 128) / width, q = 0;
				double A = amp[cy * cyl + c];
				if (x > 0 && a < 390) {
					q = 1.6 * (1 - exp(-x * edge)) * exp(-x) * (0.25 + 0.75 * load);  // the valve cracks open: a steep front
					if (a > 180 && a < 360) q += 0.16 * sin((a - 180) / 180 * M_PI);  // the piston pushing out the rest
					q *= A * (1 + rough * hiss);
				}
				col[bank[c]] += pipe(&hp[c], n, q);
				if (a > 370 && a < 560) suck += sin((a - 370) / 190 * M_PI);
				double v = fmin(fabs(a - 128), fabs(a - 372));
				if (v < 9) ticks += 1 - v / 9;
				if (knock > 0 && a < 26) bang += A * exp(-a / 7);
			}
			double y = 0, gas = 0;
			for (int b = 0; b < 2; b++) {
				double s = pipe(&ex[b], n, col[b]);
				gas += fabs(s);
				// Loud pulses steepen on their way down the pipe, and what leaves the tailpipe
				// is how fast the flow changes, which favours the high notes.
				s = tanh(drive * s) / drive;
				double rad = s + (s - was[b]) * FS / (2 * M_PI * bright);
				was[b] = s;
				s = rad;
				s = bq(&mu2[b], bq(&mu[b], s));
				y += s * (b ? 1 - split : 1);
			}
			y = bq(&bo, y);
			double h = y - hpx + 0.9955 * hpy; hpx = y; hpy = h;   // no DC, little below 45 Hz
			y = tanh(h * 0.45) / 0.45;
			y += flow * (0.3 + 0.7 * load) * bq(&rush, hiss2 * gas);  // gas rushing out with each pulse
			y += intake * (0.15 + 0.85 * load) * bq(&in1, hiss2 * (0.25 + suck)) * 1.6;
			y += valves * bq(&tick, hiss * ticks) * 3 + knock * bq(&kn, hiss2 * bang) * 4;
			out[i] = bq(&top, y);
		}
	fwrite(out, sizeof *out, len, stdout);
	return 0;
}
