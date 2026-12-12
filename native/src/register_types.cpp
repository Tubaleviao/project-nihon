#include "register_types.h"

#include "native_bake.h"
#include "native_chunk_builder.h"
#include "native_ed25519.h"
#include "native_world_shape.h"

#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_nihon_native(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(NativeChunkBuilder);
	GDREGISTER_CLASS(NativeWorldShape);   // Phase 248
	GDREGISTER_CLASS(NativeBake);   // Phase 245
	GDREGISTER_CLASS(NativeEd25519);   // Phase 299
}

void uninitialize_nihon_native(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
}

extern "C" {
GDExtensionBool GDE_EXPORT nihon_native_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, const GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_nihon_native);
	init_obj.register_terminator(uninitialize_nihon_native);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
