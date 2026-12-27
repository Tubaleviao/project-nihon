#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

namespace godot {

// Phase 299 — Ed25519 (RFC 8032) and SHA-512 bound to GDScript, bit-exact with `src/networking/ed25519_signature.gd`.
// A port of TweetNaCl (public domain); see native_ed25519.cpp. Stateless: any thread may call it.
class NativeEd25519 : public RefCounted {
	GDCLASS(NativeEd25519, RefCounted)

protected:
	static void _bind_methods();

public:
	// Bumped whenever a bound function changes behaviour.
	int version() const;
	// Names of the functions this build implements natively.
	PackedStringArray functions() const;

	// `Ed25519.public_key_gd`: empty unless the seed is 32 bytes.
	PackedByteArray public_key(const PackedByteArray &p_seed) const;
	// `Ed25519.sign_gd`: 64 bytes; empty unless the seed is 32 bytes.
	PackedByteArray sign(const PackedByteArray &p_seed, const PackedByteArray &p_message) const;
	// `Ed25519.verify_gd`: false on wrong sizes, S >= L, a point that is off the curve, small-order or not
	// canonically encoded, or a bad signature.
	bool verify(const PackedByteArray &p_public_key, const PackedByteArray &p_message, const PackedByteArray &p_signature) const;
	// `Ed25519.sha512_gd`: 64 bytes.
	PackedByteArray sha512(const PackedByteArray &p_message) const;
};

} // namespace godot
