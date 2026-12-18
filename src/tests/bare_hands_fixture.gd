extends RefCounted
## Phase 363 — turns the tools-only rule off on a booted root's slices, for runs whose digs and chops test something
## else than tools (the net harness). The unit suite turns it off through the slices' `*_default` statics instead.

static func allow(root: Node) -> void:
	root._voxel._edit.shovel_only = false
	root._tree.axe_only = false
