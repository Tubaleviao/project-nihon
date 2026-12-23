class_name Ed25519
extends RefCounted
## Ed25519 signatures (RFC 8032) and SHA-512 (FIPS 180-4) in GDScript (Phase 299).
##
## PlayerKeyIdentity (Phase 227) picks ed25519 for player and host keys: 32-byte keys, 64-byte signatures.
## This file is the reference; `NativeEd25519` (native/src/native_ed25519.cpp) computes the same bytes
## and is used when the native library is loaded. Godot's own Crypto has neither Ed25519 nor SHA-512.
##
## The field and group arithmetic is a port of TweetNaCl (public domain, Bernstein, van Gastel, Janssen,
## Lange, Schwabe, Smetsers; https://tweetnacl.cr.yp.to/), with two additions: `verify` refuses a scalar
## S >= L (RFC 8032 section 5.1.7), so a signature has one encoding, and a key or R that is small-order or not
## canonically encoded (Phase 394): such a key signs messages nobody signed. A field element is 16 signed limbs
## of 16 bits in a PackedInt64Array; every function returns a new array and never writes its arguments.
##
## A private key here is the 32-byte seed; the public key is derived from it.

const SEED_BYTES := 32
const PUBLIC_KEY_BYTES := 32
const SIGNATURE_BYTES := 64

const _SHA512_H := [
	7640891576956012808, -4942790177534073029, 4354685564936845355, -6534734903238641935,
	5840696475078001361, -7276294671716946913, 2270897969802886507, 6620516959819538809,
]
const _SHA512_K := [
	4794697086780616226, 8158064640168781261, -5349999486874862801, -1606136188198331460,
	4131703408338449720, 6480981068601479193, -7908458776815382629, -6116909921290321640,
	-2880145864133508542, 1334009975649890238, 2608012711638119052, 6128411473006802146,
	8268148722764581231, -9160688886553864527, -7215885187991268811, -4495734319001033068,
	-1973867731355612462, -1171420211273849373, 1135362057144423861, 2597628984639134821,
	3308224258029322869, 5365058923640841347, 6679025012923562964, 8573033837759648693,
	-7476448914759557205, -6327057829258317296, -5763719355590565569, -4658551843659510044,
	-4116276920077217854, -3051310485924567259, 489312712824947311, 1452737877330783856,
	2861767655752347644, 3322285676063803686, 5560940570517711597, 5996557281743188959,
	7280758554555802590, 8532644243296465576, -9096487096722542874, -7894198246740708037,
	-6719396339535248540, -6333637450476146687, -4446306890439682159, -4076793802049405392,
	-3345356375505022440, -2983346525034927856, -860691631967231958, 1182934255886127544,
	1847814050463011016, 2177327727835720531, 2830643537854262169, 3796741975233480872,
	4115178125766777443, 5681478168544905931, 6601373596472566643, 7507060721942968483,
	8399075790359081724, 8693463985226723168, -8878714635349349518, -8302665154208450068,
	-8016688836872298968, -6606660893046293015, -4685533653050689259, -4147400797238176981,
	-3880063495543823972, -3348786107499101689, -1523767162380948706, -757361751448694408,
	500013540394364858, 748580250866718886, 1242879168328830382, 1977374033974150939,
	2944078676154940804, 3659926193048069267, 4368137639120453308, 4836135668995329356,
	5532061633213252278, 6448918945643986474, 6902733635092675308, 7801388544844847127,]

const _GF0 := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
const _GF1 := [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
const _D := [0x78a3, 0x1359, 0x4dca, 0x75eb, 0xd8ab, 0x4141, 0x0a4d, 0x0070, 0xe898, 0x7779, 0x4079, 0x8cc7, 0xfe73, 0x2b6f, 0x6cee, 0x5203]
const _D2 := [0xf159, 0x26b2, 0x9b94, 0xebd6, 0xb156, 0x8283, 0x149a, 0x00e0, 0xd130, 0xeef3, 0x80f2, 0x198e, 0xfce7, 0x56df, 0xd9dc, 0x2406]
const _X := [0xd51a, 0x8f25, 0x2d60, 0xc956, 0xa7b2, 0x9525, 0xc760, 0x692c, 0xdc5c, 0xfdd6, 0xe231, 0xc0a4, 0x53fe, 0xcd6e, 0x36d3, 0x2169]
const _Y := [0x6658, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666, 0x6666]
const _I := [0xa0b0, 0x4a0e, 0x1b27, 0xc4ee, 0xe478, 0xad2f, 0x1806, 0x2f43, 0xd7a7, 0x3dfb, 0x0099, 0x2b4d, 0xdf0b, 0x4fc1, 0x2480, 0x2b83]
## The group order L, little-endian bytes.
const _L := [0xed, 0xd3, 0xf5, 0x5c, 0x1a, 0x63, 0x12, 0x58, 0xd6, 0x9c, 0xf7, 0xa2, 0xde, 0xf9, 0xde, 0x14,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10]


## The y coordinates of the eight points of order 1, 2, 4 and 8, as 32 little-endian bytes in hex.
const SMALL_ORDER_Y := [
	"0000000000000000000000000000000000000000000000000000000000000000",
	"0100000000000000000000000000000000000000000000000000000000000000",
	"26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
	"c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
	"ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
]


# --- public API: each routes to NativeEd25519 when the native library has it, else the `_gd` reference ---

const NATIVE := "NativeEd25519"
const NativeLoader := preload("res://src/core/native_loader.gd")

## A new random 32-byte private key (seed).
static func generate_seed() -> PackedByteArray:
	return Crypto.new().generate_random_bytes(SEED_BYTES)


## The public key of a 32-byte seed; empty for a seed of another size.
static func public_key(seed: PackedByteArray) -> PackedByteArray:
	if NativeLoader.use_native(NATIVE, "public_key"):
		return NativeLoader.instance(NATIVE).call("public_key", seed)
	return public_key_gd(seed)


static func public_key_gd(seed: PackedByteArray) -> PackedByteArray:
	if seed.size() != SEED_BYTES:
		return PackedByteArray()
	var d := _clamped(sha512_gd(seed))
	return _pack(_scalarbase(d))


## The 64-byte signature of `message` by the seed's key; empty for a seed of another size.
static func sign(seed: PackedByteArray, message: PackedByteArray) -> PackedByteArray:
	if NativeLoader.use_native(NATIVE, "sign"):
		return NativeLoader.instance(NATIVE).call("sign", seed, message)
	return sign_gd(seed, message)


static func sign_gd(seed: PackedByteArray, message: PackedByteArray) -> PackedByteArray:
	if seed.size() != SEED_BYTES:
		return PackedByteArray()
	var h := sha512_gd(seed)
	var d := _clamped(h)
	var pk := _pack(_scalarbase(d))
	var prefixed := h.slice(32, 64)
	prefixed.append_array(message)
	var r := _reduce(sha512_gd(prefixed))
	var big_r := _pack(_scalarbase(r))
	var hram_in := big_r.duplicate()
	hram_in.append_array(pk)
	hram_in.append_array(message)
	var k := _reduce(sha512_gd(hram_in))
	var x := PackedInt64Array()
	x.resize(64)
	for i in 32:
		x[i] = r[i]
	for i in 32:
		var ki := k[i]
		for j in 32:
			x[i + j] += ki * d[j]
	var sig := big_r
	sig.append_array(_mod_l(x))
	return sig


## True when `signature` is the key's signature of `message`. Any malformed input is false.
static func verify(public_key_bytes: PackedByteArray, message: PackedByteArray, signature: PackedByteArray) -> bool:
	if NativeLoader.use_native(NATIVE, "verify"):
		return bool(NativeLoader.instance(NATIVE).call("verify", public_key_bytes, message, signature))
	return verify_gd(public_key_bytes, message, signature)


static func verify_gd(public_key_bytes: PackedByteArray, message: PackedByteArray, signature: PackedByteArray) -> bool:
	if public_key_bytes.size() != PUBLIC_KEY_BYTES or signature.size() != SIGNATURE_BYTES:
		return false
	if not _scalar_canonical(signature.slice(32, 64)):
		return false
	if not point_acceptable(public_key_bytes) or not point_acceptable(signature.slice(0, 32)):
		return false
	var q := _unpackneg(public_key_bytes)
	if q.is_empty():
		return false
	var hram_in := signature.slice(0, 32)
	hram_in.append_array(public_key_bytes)
	hram_in.append_array(message)
	var h := _reduce(sha512_gd(hram_in))
	var p := _scalarmult(q, h)
	p = _add(p, _scalarbase(signature.slice(32, 64)))
	var t := _pack(p)
	var diff := 0
	for i in 32:
		diff |= t[i] ^ signature[i]
	return diff == 0


## Phase 394 — false when the encoded point's y is not below the field prime 2^255 - 19 (a second spelling of another
## point), or is that of one of the eight points whose order divides 8. The sign bit is ignored: both signs of a
## small-order y are small-order. Whether the point is on the curve is `_unpackneg`'s question.
static func point_acceptable(encoded: PackedByteArray) -> bool:
	if encoded.size() != PUBLIC_KEY_BYTES:
		return false
	var y := encoded.duplicate()
	y[31] &= 0x7f
	if y[31] == 0x7f and y[0] >= 0xed:
		var all_ones := true
		for i in range(1, 31):
			all_ones = all_ones and y[i] == 0xff
		if all_ones:
			return false
	return not (y.hex_encode() in SMALL_ORDER_Y)


# --- SHA-512 ---

static func _rotr(x: int, n: int) -> int:
	return ((x >> n) & ((1 << (64 - n)) - 1)) | (x << (64 - n))


static func _shr(x: int, n: int) -> int:
	return (x >> n) & ((1 << (64 - n)) - 1)


## SHA-512 of `message` (64 bytes). GDScript ints are 64-bit and wrap, so the sums need no masking;
## right shifts are arithmetic and are masked.
static func sha512(message: PackedByteArray) -> PackedByteArray:
	if NativeLoader.use_native(NATIVE, "sha512"):
		return NativeLoader.instance(NATIVE).call("sha512", message)
	return sha512_gd(message)


static func sha512_gd(message: PackedByteArray) -> PackedByteArray:
	var data := message.duplicate()
	var bits := message.size() * 8
	data.append(0x80)
	var pad := (112 - data.size() % 128 + 128) % 128
	var tail := PackedByteArray()
	tail.resize(pad + 16)
	for i in 8:
		tail[pad + 8 + i] = (bits >> (8 * (7 - i))) & 0xff
	tail[pad + 7] = (message.size() >> 61) & 0xff
	data.append_array(tail)
	var hs := PackedInt64Array(_SHA512_H)
	var w := PackedInt64Array()
	w.resize(80)
	for off in range(0, data.size(), 128):
		for t in 16:
			var v := 0
			var base := off + t * 8
			for k in 8:
				v = (v << 8) | data[base + k]
			w[t] = v
		for t in range(16, 80):
			var x := w[t - 15]
			var y := w[t - 2]
			var s0 := _rotr(x, 1) ^ _rotr(x, 8) ^ _shr(x, 7)
			var s1 := _rotr(y, 19) ^ _rotr(y, 61) ^ _shr(y, 6)
			w[t] = w[t - 16] + s0 + w[t - 7] + s1
		var a := hs[0]
		var b := hs[1]
		var c := hs[2]
		var d := hs[3]
		var e := hs[4]
		var f := hs[5]
		var g := hs[6]
		var hh := hs[7]
		for t in 80:
			var big_s1 := _rotr(e, 14) ^ _rotr(e, 18) ^ _rotr(e, 41)
			var ch := (e & f) ^ (~e & g)
			var t1: int = hh + big_s1 + ch + _SHA512_K[t] + w[t]
			var big_s0 := _rotr(a, 28) ^ _rotr(a, 34) ^ _rotr(a, 39)
			var maj := (a & b) ^ (a & c) ^ (b & c)
			hh = g
			g = f
			f = e
			e = d + t1
			d = c
			c = b
			b = a
			a = t1 + big_s0 + maj
		hs[0] += a
		hs[1] += b
		hs[2] += c
		hs[3] += d
		hs[4] += e
		hs[5] += f
		hs[6] += g
		hs[7] += hh
	var out := PackedByteArray()
	out.resize(64)
	for i in 8:
		for k in 8:
			out[i * 8 + k] = (hs[i] >> (8 * (7 - k))) & 0xff
	return out


# --- field arithmetic mod 2^255 - 19 (TweetNaCl) ---

static func _gf(v: Array) -> PackedInt64Array:
	return PackedInt64Array(v)


## Carries every limb into 16 bits, folding the top carry back times 38. Writes `o` (a temporary).
static func _car(o: PackedInt64Array) -> PackedInt64Array:
	for i in 16:
		o[i] += 65536
		var c := o[i] >> 16
		if i < 15:
			o[i + 1] += c - 1
		else:
			o[0] += 38 * (c - 1)
		o[i] -= c << 16
	return o


static func _fadd(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var o := PackedInt64Array()
	o.resize(16)
	for i in 16:
		o[i] = a[i] + b[i]
	return o


static func _fsub(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var o := PackedInt64Array()
	o.resize(16)
	for i in 16:
		o[i] = a[i] - b[i]
	return o


static func _fmul(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var t := PackedInt64Array()
	t.resize(31)
	for i in 16:
		var ai := a[i]
		if ai == 0:
			continue
		for j in 16:
			t[i + j] += ai * b[j]
	for i in 15:
		t[i] += 38 * t[i + 16]
	t.resize(16)
	return _car(_car(t))


## Swaps nothing when b is 0, everything when b is 1: returns [p', q'].
static func _sel(p: PackedInt64Array, q: PackedInt64Array, b: int) -> Array:
	var c := ~(b - 1)
	var p2 := p.duplicate()
	var q2 := q.duplicate()
	for i in 16:
		var t := c & (p2[i] ^ q2[i])
		p2[i] ^= t
		q2[i] ^= t
	return [p2, q2]


static func _pack25519(n: PackedInt64Array) -> PackedByteArray:
	var t := _car(_car(_car(n.duplicate())))
	var m := PackedInt64Array()
	m.resize(16)
	for _j in 2:
		m[0] = t[0] - 0xffed
		for i in range(1, 15):
			m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1)
			m[i - 1] &= 0xffff
		m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1)
		var b := (m[15] >> 16) & 1
		m[14] &= 0xffff
		t = _sel(t, m, 1 - b)[0]
	var o := PackedByteArray()
	o.resize(32)
	for i in 16:
		o[2 * i] = t[i] & 0xff
		o[2 * i + 1] = (t[i] >> 8) & 0xff
	return o


static func _neq25519(a: PackedInt64Array, b: PackedInt64Array) -> bool:
	return _pack25519(a) != _pack25519(b)


static func _par25519(a: PackedInt64Array) -> int:
	return _pack25519(a)[0] & 1


static func _unpack25519(n: PackedByteArray) -> PackedInt64Array:
	var o := PackedInt64Array()
	o.resize(16)
	for i in 16:
		o[i] = n[2 * i] + (n[2 * i + 1] << 8)
	o[15] &= 0x7fff
	return o


static func _inv25519(i: PackedInt64Array) -> PackedInt64Array:
	var c := i.duplicate()
	for a in range(253, -1, -1):
		c = _fmul(c, c)
		if a != 2 and a != 4:
			c = _fmul(c, i)
	return c


static func _pow2523(i: PackedInt64Array) -> PackedInt64Array:
	var c := i.duplicate()
	for a in range(250, -1, -1):
		c = _fmul(c, c)
		if a != 1:
			c = _fmul(c, i)
	return c


# --- the group (extended coordinates [X, Y, Z, T]) ---

static func _add(p: Array, q: Array) -> Array:
	var a := _fmul(_fsub(p[1], p[0]), _fsub(q[1], q[0]))
	var b := _fmul(_fadd(p[0], p[1]), _fadd(q[0], q[1]))
	var c := _fmul(_fmul(p[3], q[3]), _gf(_D2))
	var d := _fmul(p[2], q[2])
	d = _fadd(d, d)
	var e := _fsub(b, a)
	var f := _fsub(d, c)
	var g := _fadd(d, c)
	var h := _fadd(b, a)
	return [_fmul(e, f), _fmul(h, g), _fmul(g, f), _fmul(e, h)]


static func _cswap(p: Array, q: Array, b: int) -> Array:
	var np := []
	var nq := []
	for i in 4:
		var s := _sel(p[i], q[i], b)
		np.append(s[0])
		nq.append(s[1])
	return [np, nq]


static func _pack(p: Array) -> PackedByteArray:
	var zi := _inv25519(p[2])
	var tx := _fmul(p[0], zi)
	var ty := _fmul(p[1], zi)
	var r := _pack25519(ty)
	r[31] ^= _par25519(tx) << 7
	return r


static func _scalarmult(q_in: Array, s: PackedByteArray) -> Array:
	var p := [_gf(_GF0), _gf(_GF1), _gf(_GF1), _gf(_GF0)]
	var q := q_in
	for i in range(255, -1, -1):
		var b := (s[i >> 3] >> (i & 7)) & 1
		var sw := _cswap(p, q, b)
		p = sw[0]
		q = sw[1]
		q = _add(q, p)
		p = _add(p, p)
		sw = _cswap(p, q, b)
		p = sw[0]
		q = sw[1]
	return p


static func _scalarbase(s: PackedByteArray) -> Array:
	var q := [_gf(_X), _gf(_Y), _gf(_GF1), _fmul(_gf(_X), _gf(_Y))]
	return _scalarmult(q, s)


## The negated point of a 32-byte encoding, or [] when it is not on the curve.
static func _unpackneg(p: PackedByteArray) -> Array:
	var r2 := _gf(_GF1)
	var r1 := _unpack25519(p)
	var num := _fmul(r1, r1)
	var den := _fmul(num, _gf(_D))
	num = _fsub(num, r2)
	den = _fadd(r2, den)
	var den2 := _fmul(den, den)
	var den4 := _fmul(den2, den2)
	var den6 := _fmul(den4, den2)
	var t := _fmul(_fmul(den6, num), den)
	t = _pow2523(t)
	t = _fmul(_fmul(_fmul(t, num), den), den)
	var r0 := _fmul(t, den)
	var chk := _fmul(_fmul(r0, r0), den)
	if _neq25519(chk, num):
		r0 = _fmul(r0, _gf(_I))
	chk = _fmul(_fmul(r0, r0), den)
	if _neq25519(chk, num):
		return []
	if _par25519(r0) == (p[31] >> 7):
		r0 = _fsub(_gf(_GF0), r0)
	return [r0, r1, r2, _fmul(r0, r1)]


# --- scalars mod L ---

static func _clamped(h: PackedByteArray) -> PackedByteArray:
	var d := h.slice(0, 32)
	d[0] &= 248
	d[31] &= 127
	d[31] |= 64
	return d


## Reduces 64 signed limbs (bytes with carries) mod L into 32 bytes. Writes `x` (a temporary).
static func _mod_l(x: PackedInt64Array) -> PackedByteArray:
	for i in range(63, 31, -1):
		var carry := 0
		var j := i - 32
		while j < i - 12:
			x[j] += carry - 16 * x[i] * _L[j - (i - 32)]
			carry = (x[j] + 128) >> 8
			x[j] -= carry << 8
			j += 1
		x[j] += carry
		x[i] = 0
	var carry2 := 0
	for j in 32:
		x[j] += carry2 - (x[31] >> 4) * _L[j]
		carry2 = x[j] >> 8
		x[j] &= 255
	for j in 32:
		x[j] -= carry2 * _L[j]
	var r := PackedByteArray()
	r.resize(32)
	for i in 32:
		x[i + 1] += x[i] >> 8
		r[i] = x[i] & 255
	return r


static func _reduce(h: PackedByteArray) -> PackedByteArray:
	var x := PackedInt64Array()
	x.resize(64)
	for i in 64:
		x[i] = h[i]
	return _mod_l(x)


## True when the 32-byte little-endian scalar is below L.
static func _scalar_canonical(s: PackedByteArray) -> bool:
	for i in range(31, -1, -1):
		if s[i] < _L[i]:
			return true
		if s[i] > _L[i]:
			return false
	return false
