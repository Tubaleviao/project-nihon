// Phase 299 — NativeEd25519: Ed25519 signatures and SHA-512. See native_ed25519.h.
//
// The field and group arithmetic, the scalar reduction mod L and the SHA-512 are a port of TweetNaCl
// (https://tweetnacl.cr.yp.to/, version 20140427; Daniel J. Bernstein, Wesley Janssen, Tanja Lange,
// Peter Schwabe, Bernard van Gastel, Tim Lange, Sjaak Smetsers), which is in the public domain, with one
// addition: verify refuses a scalar S >= L (RFC 8032 section 5.1.7). Left shifts of values that can be
// negative are written as multiplications; right shifts of int64_t are arithmetic, as TweetNaCl assumes.
#include "native_ed25519.h"

#include <cstdint>
#include <cstring>
#include <vector>

using namespace godot;

namespace {

typedef int64_t gf[16];

const uint64_t SHA_K[80] = {
	0x428a2f98d728ae22ULL, 0x7137449123ef65cdULL, 0xb5c0fbcfec4d3b2fULL, 0xe9b5dba58189dbbcULL,
	0x3956c25bf348b538ULL, 0x59f111f1b605d019ULL, 0x923f82a4af194f9bULL, 0xab1c5ed5da6d8118ULL,
	0xd807aa98a3030242ULL, 0x12835b0145706fbeULL, 0x243185be4ee4b28cULL, 0x550c7dc3d5ffb4e2ULL,
	0x72be5d74f27b896fULL, 0x80deb1fe3b1696b1ULL, 0x9bdc06a725c71235ULL, 0xc19bf174cf692694ULL,
	0xe49b69c19ef14ad2ULL, 0xefbe4786384f25e3ULL, 0x0fc19dc68b8cd5b5ULL, 0x240ca1cc77ac9c65ULL,
	0x2de92c6f592b0275ULL, 0x4a7484aa6ea6e483ULL, 0x5cb0a9dcbd41fbd4ULL, 0x76f988da831153b5ULL,
	0x983e5152ee66dfabULL, 0xa831c66d2db43210ULL, 0xb00327c898fb213fULL, 0xbf597fc7beef0ee4ULL,
	0xc6e00bf33da88fc2ULL, 0xd5a79147930aa725ULL, 0x06ca6351e003826fULL, 0x142929670a0e6e70ULL,
	0x27b70a8546d22ffcULL, 0x2e1b21385c26c926ULL, 0x4d2c6dfc5ac42aedULL, 0x53380d139d95b3dfULL,
	0x650a73548baf63deULL, 0x766a0abb3c77b2a8ULL, 0x81c2c92e47edaee6ULL, 0x92722c851482353bULL,
	0xa2bfe8a14cf10364ULL, 0xa81a664bbc423001ULL, 0xc24b8b70d0f89791ULL, 0xc76c51a30654be30ULL,
	0xd192e819d6ef5218ULL, 0xd69906245565a910ULL, 0xf40e35855771202aULL, 0x106aa07032bbd1b8ULL,
	0x19a4c116b8d2d0c8ULL, 0x1e376c085141ab53ULL, 0x2748774cdf8eeb99ULL, 0x34b0bcb5e19b48a8ULL,
	0x391c0cb3c5c95a63ULL, 0x4ed8aa4ae3418acbULL, 0x5b9cca4f7763e373ULL, 0x682e6ff3d6b2b8a3ULL,
	0x748f82ee5defb2fcULL, 0x78a5636f43172f60ULL, 0x84c87814a1f0ab72ULL, 0x8cc702081a6439ecULL,
	0x90befffa23631e28ULL, 0xa4506cebde82bde9ULL, 0xbef9a3f7b2c67915ULL, 0xc67178f2e372532bULL,
	0xca273eceea26619cULL, 0xd186b8c721c0c207ULL, 0xeada7dd6cde0eb1eULL, 0xf57d4f7fee6ed178ULL,
	0x06f067aa72176fbaULL, 0x0a637dc5a2c898a6ULL, 0x113f9804bef90daeULL, 0x1b710b35131c471bULL,
	0x28db77f523047d84ULL, 0x32caab7b40c72493ULL, 0x3c9ebe0a15c9bebcULL, 0x431d67c49c100d4cULL,
	0x4cc5d4becb3e42b6ULL, 0x597f299cfc657e2aULL, 0x5fcb6fab3ad6faecULL, 0x6c44198c4a475817ULL,
};

const uint64_t SHA_H0[8] = {
	0x6a09e667f3bcc908ULL, 0xbb67ae8584caa73bULL, 0x3c6ef372fe94f82bULL, 0xa54ff53a5f1d36f1ULL,
	0x510e527fade682d1ULL, 0x9b05688c2b3e6c1fULL, 0x1f83d9abfb41bd6bULL, 0x5be0cd19137e2179ULL,
};

inline uint64_t rotr(uint64_t x, int n) { return (x >> n) | (x << (64 - n)); }

void sha512_raw(uint8_t out[64], const uint8_t *m, size_t n) {
	uint64_t hs[8];
	memcpy(hs, SHA_H0, sizeof(hs));
	std::vector<uint8_t> data(m, m + n);
	data.push_back(0x80);
	while (data.size() % 128 != 112) {
		data.push_back(0);
	}
	const uint64_t bits = (uint64_t)n * 8ULL;
	for (int i = 0; i < 8; i++) {
		data.push_back(0);   // high 64 bits of the length
	}
	for (int i = 0; i < 8; i++) {
		data.push_back((uint8_t)(bits >> (8 * (7 - i))));
	}
	uint64_t w[80];
	for (size_t off = 0; off < data.size(); off += 128) {
		for (int t = 0; t < 16; t++) {
			uint64_t v = 0;
			for (int k = 0; k < 8; k++) {
				v = (v << 8) | data[off + t * 8 + k];
			}
			w[t] = v;
		}
		for (int t = 16; t < 80; t++) {
			const uint64_t x = w[t - 15];
			const uint64_t y = w[t - 2];
			const uint64_t s0 = rotr(x, 1) ^ rotr(x, 8) ^ (x >> 7);
			const uint64_t s1 = rotr(y, 19) ^ rotr(y, 61) ^ (y >> 6);
			w[t] = w[t - 16] + s0 + w[t - 7] + s1;
		}
		uint64_t a = hs[0], b = hs[1], c = hs[2], d = hs[3], e = hs[4], f = hs[5], g = hs[6], h = hs[7];
		for (int t = 0; t < 80; t++) {
			const uint64_t S1 = rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41);
			const uint64_t ch = (e & f) ^ (~e & g);
			const uint64_t t1 = h + S1 + ch + SHA_K[t] + w[t];
			const uint64_t S0 = rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39);
			const uint64_t maj = (a & b) ^ (a & c) ^ (b & c);
			h = g;
			g = f;
			f = e;
			e = d + t1;
			d = c;
			c = b;
			b = a;
			a = t1 + S0 + maj;
		}
		hs[0] += a; hs[1] += b; hs[2] += c; hs[3] += d;
		hs[4] += e; hs[5] += f; hs[6] += g; hs[7] += h;
	}
	for (int i = 0; i < 8; i++) {
		for (int k = 0; k < 8; k++) {
			out[i * 8 + k] = (uint8_t)(hs[i] >> (8 * (7 - k)));
		}
	}
}

const gf GF0 = { 0 };
const gf GF1 = { 1 };
const gf D = { 0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070, 0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203 };
const gf D2 = { 0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0, 0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406 };
const gf GX = { 0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c, 0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169 };
const gf GY = { 0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666 };
const gf GI = { 0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43, 0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83 };
const int64_t L[32] = { 0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10 };

inline void set25519(gf r, const gf a) { memcpy(r, a, sizeof(gf)); }

void car25519(gf o) {
	for (int i = 0; i < 16; i++) {
		o[i] += 65536;
		const int64_t c = o[i] >> 16;
		if (i < 15) {
			o[i + 1] += c - 1;
		} else {
			o[0] += 38 * (c - 1);
		}
		o[i] -= c * 65536;
	}
}

void sel25519(gf p, gf q, int64_t b) {
	const int64_t c = ~(b - 1);
	for (int i = 0; i < 16; i++) {
		const int64_t t = c & (p[i] ^ q[i]);
		p[i] ^= t;
		q[i] ^= t;
	}
}

void pack25519(uint8_t o[32], const gf n) {
	gf m, t;
	set25519(t, n);
	car25519(t);
	car25519(t);
	car25519(t);
	for (int j = 0; j < 2; j++) {
		m[0] = t[0] - 0xffed;
		for (int i = 1; i < 15; i++) {
			m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
			m[i - 1] &= 0xffff;
		}
		m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
		const int64_t b = (m[15] >> 16) & 1;
		m[14] &= 0xffff;
		sel25519(t, m, 1 - b);
	}
	for (int i = 0; i < 16; i++) {
		o[2 * i] = (uint8_t)(t[i] & 0xff);
		o[2 * i + 1] = (uint8_t)((t[i] >> 8) & 0xff);
	}
}

bool neq25519(const gf a, const gf b) {
	uint8_t c[32], d[32];
	pack25519(c, a);
	pack25519(d, b);
	return memcmp(c, d, 32) != 0;
}

int par25519(const gf a) {
	uint8_t d[32];
	pack25519(d, a);
	return d[0] & 1;
}

void unpack25519(gf o, const uint8_t n[32]) {
	for (int i = 0; i < 16; i++) {
		o[i] = n[2 * i] + ((int64_t)n[2 * i + 1] * 256);
	}
	o[15] &= 0x7fff;
}

void fadd(gf o, const gf a, const gf b) {
	for (int i = 0; i < 16; i++) {
		o[i] = a[i] + b[i];
	}
}

void fsub(gf o, const gf a, const gf b) {
	for (int i = 0; i < 16; i++) {
		o[i] = a[i] - b[i];
	}
}

void fmul(gf o, const gf a, const gf b) {
	int64_t t[31];
	for (int i = 0; i < 31; i++) {
		t[i] = 0;
	}
	for (int i = 0; i < 16; i++) {
		for (int j = 0; j < 16; j++) {
			t[i + j] += a[i] * b[j];
		}
	}
	for (int i = 0; i < 15; i++) {
		t[i] += 38 * t[i + 16];
	}
	for (int i = 0; i < 16; i++) {
		o[i] = t[i];
	}
	car25519(o);
	car25519(o);
}

void finv(gf o, const gf i) {
	gf c;
	set25519(c, i);
	for (int a = 253; a >= 0; a--) {
		fmul(c, c, c);
		if (a != 2 && a != 4) {
			fmul(c, c, i);
		}
	}
	set25519(o, c);
}

void pow2523(gf o, const gf i) {
	gf c;
	set25519(c, i);
	for (int a = 250; a >= 0; a--) {
		fmul(c, c, c);
		if (a != 1) {
			fmul(c, c, i);
		}
	}
	set25519(o, c);
}

// Extended coordinates [X, Y, Z, T].
void gadd(gf p[4], gf q[4]) {
	gf a, b, c, d, t, e, f, g, h;
	fsub(a, p[1], p[0]);
	fsub(t, q[1], q[0]);
	fmul(a, a, t);
	fadd(b, p[0], p[1]);
	fadd(t, q[0], q[1]);
	fmul(b, b, t);
	fmul(c, p[3], q[3]);
	fmul(c, c, D2);
	fmul(d, p[2], q[2]);
	fadd(d, d, d);
	fsub(e, b, a);
	fsub(f, d, c);
	fadd(g, d, c);
	fadd(h, b, a);
	fmul(p[0], e, f);
	fmul(p[1], h, g);
	fmul(p[2], g, f);
	fmul(p[3], e, h);
}

void cswap(gf p[4], gf q[4], uint8_t b) {
	for (int i = 0; i < 4; i++) {
		sel25519(p[i], q[i], b);
	}
}

void gpack(uint8_t r[32], gf p[4]) {
	gf tx, ty, zi;
	finv(zi, p[2]);
	fmul(tx, p[0], zi);
	fmul(ty, p[1], zi);
	pack25519(r, ty);
	r[31] ^= (uint8_t)(par25519(tx) << 7);
}

void scalarmult(gf p[4], gf q[4], const uint8_t *s) {
	set25519(p[0], GF0);
	set25519(p[1], GF1);
	set25519(p[2], GF1);
	set25519(p[3], GF0);
	for (int i = 255; i >= 0; i--) {
		const uint8_t b = (s[i / 8] >> (i & 7)) & 1;
		cswap(p, q, b);
		gadd(q, p);
		gadd(p, p);
		cswap(p, q, b);
	}
}

void scalarbase(gf p[4], const uint8_t *s) {
	gf q[4];
	set25519(q[0], GX);
	set25519(q[1], GY);
	set25519(q[2], GF1);
	fmul(q[3], GX, GY);
	scalarmult(p, q, s);
}

// The negated point of a 32-byte encoding; false when it is not on the curve.
bool unpackneg(gf r[4], const uint8_t p[32]) {
	gf t, chk, num, den, den2, den4, den6;
	set25519(r[2], GF1);
	unpack25519(r[1], p);
	fmul(num, r[1], r[1]);
	fmul(den, num, D);
	fsub(num, num, r[2]);
	fadd(den, r[2], den);
	fmul(den2, den, den);
	fmul(den4, den2, den2);
	fmul(den6, den4, den2);
	fmul(t, den6, num);
	fmul(t, t, den);
	pow2523(t, t);
	fmul(t, t, num);
	fmul(t, t, den);
	fmul(t, t, den);
	fmul(r[0], t, den);
	fmul(chk, r[0], r[0]);
	fmul(chk, chk, den);
	if (neq25519(chk, num)) {
		fmul(r[0], r[0], GI);
	}
	fmul(chk, r[0], r[0]);
	fmul(chk, chk, den);
	if (neq25519(chk, num)) {
		return false;
	}
	if (par25519(r[0]) == (p[31] >> 7)) {
		fsub(r[0], GF0, r[0]);
	}
	fmul(r[3], r[0], r[1]);
	return true;
}

// Reduces 64 signed limbs mod L into 32 bytes. Writes x.
void mod_l(uint8_t r[32], int64_t x[64]) {
	for (int i = 63; i >= 32; i--) {
		int64_t carry = 0;
		int j = i - 32;
		for (; j < i - 12; j++) {
			x[j] += carry - 16 * x[i] * L[j - (i - 32)];
			carry = (x[j] + 128) >> 8;
			x[j] -= carry * 256;
		}
		x[j] += carry;
		x[i] = 0;
	}
	int64_t carry = 0;
	for (int j = 0; j < 32; j++) {
		x[j] += carry - (x[31] >> 4) * L[j];
		carry = x[j] >> 8;
		x[j] &= 255;
	}
	for (int j = 0; j < 32; j++) {
		x[j] -= carry * L[j];
	}
	for (int i = 0; i < 32; i++) {
		x[i + 1] += x[i] >> 8;
		r[i] = (uint8_t)(x[i] & 255);
	}
}

void reduce(uint8_t r[32], const uint8_t h[64]) {
	int64_t x[64];
	for (int i = 0; i < 64; i++) {
		x[i] = h[i];
	}
	mod_l(r, x);
}

bool scalar_canonical(const uint8_t *s) {
	for (int i = 31; i >= 0; i--) {
		if ((int64_t)s[i] < L[i]) {
			return true;
		}
		if ((int64_t)s[i] > L[i]) {
			return false;
		}
	}
	return false;
}

// The y coordinates of the eight points of order 1, 2, 4 and 8 (`Ed25519.SMALL_ORDER_Y`).
const uint8_t SMALL_ORDER_Y[5][32] = {
	{ 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 },
	{ 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 },
	{ 0x26, 0xe8, 0x95, 0x8f, 0xc2, 0xb2, 0x27, 0xb0, 0x45, 0xc3, 0xf4, 0x89, 0xf2, 0xef, 0x98, 0xf0, 0xd5, 0xdf, 0xac, 0x05, 0xd3, 0xc6, 0x33, 0x39, 0xb1, 0x38, 0x02, 0x88, 0x6d, 0x53, 0xfc, 0x05 },
	{ 0xc7, 0x17, 0x6a, 0x70, 0x3d, 0x4d, 0xd8, 0x4f, 0xba, 0x3c, 0x0b, 0x76, 0x0d, 0x10, 0x67, 0x0f, 0x2a, 0x20, 0x53, 0xfa, 0x2c, 0x39, 0xcc, 0xc6, 0x4e, 0xc7, 0xfd, 0x77, 0x92, 0xac, 0x03, 0x7a },
	{ 0xec, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f },
};

// `Ed25519.point_acceptable`: false for a y not below 2^255 - 19 and for a small-order point.
bool point_acceptable(const uint8_t *p) {
	uint8_t y[32];
	memcpy(y, p, 32);
	y[31] &= 0x7f;
	if (y[31] == 0x7f && y[0] >= 0xed) {
		bool all_ones = true;
		for (int i = 1; i < 31; i++) {
			all_ones = all_ones && y[i] == 0xff;
		}
		if (all_ones) {
			return false;
		}
	}
	for (const auto &small : SMALL_ORDER_Y) {
		if (memcmp(y, small, 32) == 0) {
			return false;
		}
	}
	return true;
}

void clamp(uint8_t d[32], const uint8_t h[64]) {
	memcpy(d, h, 32);
	d[0] &= 248;
	d[31] &= 127;
	d[31] |= 64;
}

std::vector<uint8_t> to_vec(const PackedByteArray &a) {
	std::vector<uint8_t> v((size_t)a.size());
	for (int64_t i = 0; i < a.size(); i++) {
		v[(size_t)i] = a[i];
	}
	return v;
}

PackedByteArray to_packed(const uint8_t *p, int n) {
	PackedByteArray out;
	out.resize(n);
	for (int i = 0; i < n; i++) {
		out.set(i, p[i]);
	}
	return out;
}

} // namespace

void NativeEd25519::_bind_methods() {
	ClassDB::bind_method(D_METHOD("version"), &NativeEd25519::version);
	ClassDB::bind_method(D_METHOD("functions"), &NativeEd25519::functions);
	ClassDB::bind_method(D_METHOD("public_key", "seed"), &NativeEd25519::public_key);
	ClassDB::bind_method(D_METHOD("sign", "seed", "message"), &NativeEd25519::sign);
	ClassDB::bind_method(D_METHOD("verify", "public_key", "message", "signature"), &NativeEd25519::verify);
	ClassDB::bind_method(D_METHOD("sha512", "message"), &NativeEd25519::sha512);
}

int NativeEd25519::version() const {
	return 2;   // 1 = Phase 299: public_key, sign, verify, sha512; 2 = Phase 394: verify refuses small-order and non-canonical points
}

PackedStringArray NativeEd25519::functions() const {
	PackedStringArray out;
	out.push_back("public_key");
	out.push_back("sign");
	out.push_back("verify");
	out.push_back("sha512");
	return out;
}

PackedByteArray NativeEd25519::public_key(const PackedByteArray &p_seed) const {
	if (p_seed.size() != 32) {
		return PackedByteArray();
	}
	const std::vector<uint8_t> seed = to_vec(p_seed);
	uint8_t h[64], d[32], pk[32];
	sha512_raw(h, seed.data(), 32);
	clamp(d, h);
	gf p[4];
	scalarbase(p, d);
	gpack(pk, p);
	return to_packed(pk, 32);
}

PackedByteArray NativeEd25519::sign(const PackedByteArray &p_seed, const PackedByteArray &p_message) const {
	if (p_seed.size() != 32) {
		return PackedByteArray();
	}
	const std::vector<uint8_t> seed = to_vec(p_seed);
	const std::vector<uint8_t> msg = to_vec(p_message);
	uint8_t h[64], d[32], pk[32];
	sha512_raw(h, seed.data(), 32);
	clamp(d, h);
	gf p[4];
	scalarbase(p, d);
	gpack(pk, p);

	std::vector<uint8_t> buf(32 + msg.size());
	memcpy(buf.data(), h + 32, 32);
	if (!msg.empty()) {
		memcpy(buf.data() + 32, msg.data(), msg.size());
	}
	uint8_t hr[64], r[32], big_r[32];
	sha512_raw(hr, buf.data(), buf.size());
	reduce(r, hr);
	scalarbase(p, r);
	gpack(big_r, p);

	buf.assign(64 + msg.size(), 0);
	memcpy(buf.data(), big_r, 32);
	memcpy(buf.data() + 32, pk, 32);
	if (!msg.empty()) {
		memcpy(buf.data() + 64, msg.data(), msg.size());
	}
	uint8_t hk[64], k[32];
	sha512_raw(hk, buf.data(), buf.size());
	reduce(k, hk);

	int64_t x[64];
	for (int i = 0; i < 64; i++) {
		x[i] = 0;
	}
	for (int i = 0; i < 32; i++) {
		x[i] = r[i];
	}
	for (int i = 0; i < 32; i++) {
		for (int j = 0; j < 32; j++) {
			x[i + j] += (int64_t)k[i] * (int64_t)d[j];
		}
	}
	uint8_t sig[64];
	memcpy(sig, big_r, 32);
	mod_l(sig + 32, x);
	return to_packed(sig, 64);
}

bool NativeEd25519::verify(const PackedByteArray &p_public_key, const PackedByteArray &p_message, const PackedByteArray &p_signature) const {
	if (p_public_key.size() != 32 || p_signature.size() != 64) {
		return false;
	}
	const std::vector<uint8_t> pk = to_vec(p_public_key);
	const std::vector<uint8_t> msg = to_vec(p_message);
	const std::vector<uint8_t> sig = to_vec(p_signature);
	if (!scalar_canonical(sig.data() + 32)) {
		return false;
	}
	if (!point_acceptable(pk.data()) || !point_acceptable(sig.data())) {
		return false;
	}
	gf q[4];
	if (!unpackneg(q, pk.data())) {
		return false;
	}
	std::vector<uint8_t> buf(64 + msg.size());
	memcpy(buf.data(), sig.data(), 32);
	memcpy(buf.data() + 32, pk.data(), 32);
	if (!msg.empty()) {
		memcpy(buf.data() + 64, msg.data(), msg.size());
	}
	uint8_t hh[64], h[32];
	sha512_raw(hh, buf.data(), buf.size());
	reduce(h, hh);
	gf p[4], sb[4];
	scalarmult(p, q, h);
	scalarbase(sb, sig.data() + 32);
	gadd(p, sb);
	uint8_t t[32];
	gpack(t, p);
	uint8_t diff = 0;
	for (int i = 0; i < 32; i++) {
		diff |= (uint8_t)(t[i] ^ sig[(size_t)i]);
	}
	return diff == 0;
}

PackedByteArray NativeEd25519::sha512(const PackedByteArray &p_message) const {
	const std::vector<uint8_t> msg = to_vec(p_message);
	uint8_t out[64];
	sha512_raw(out, msg.data(), msg.size());
	return to_packed(out, 64);
}
