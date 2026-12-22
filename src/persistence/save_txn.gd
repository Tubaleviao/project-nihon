extends RefCounted
## Save transaction — a set of staged `.tmp` files made live together (Phase 121).
##
## A save stages every file it writes (region files, `world.json`) as a `<path>.tmp` sibling, then
## `commit` makes them live: a small journal naming every target is written first, each target is
## moved aside to `<path>.bak` and its `.tmp` renamed into place, and the journal is deleted last-but-
## one (before the `.bak` files). A failed step rolls every moved file back, so a failure leaves the
## full old state. A crash mid-commit leaves the journal behind and `recover` (run on load) rolls
## back from the `.bak` files; a crash before the journal exists leaves only `.tmp` files, which
## `recover` deletes; a crash after the journal was deleted leaves the full new state.
##
## `fault` is a test hook: `fault.call(step)` returning true fails that step ("journal", "backup",
## "region_rename", "world_rename") with no change to the disk.
const Diag := preload("res://src/core/diag.gd")

const TMP_EXT := ".tmp"
const BAK_EXT := ".bak"
## Phase 383 — the world record a commit replaced, kept until the next good commit. Its own name, because a `.bak`
## means "a commit is moving this file": a rollback restores it and `recover` sweeps it.
const PREV_EXT := ".prev"

## Phase 383 — write `bytes` to `path` and prove they are there. A full disk can refuse them at the write, or only when
## the buffer is flushed on close, so the file's length is read back. Returns OK or the error; a short file is left
## for the caller, who knows whether `path` is a temporary. `fault` step "store" cuts the write short.
static func write_bytes(path: String, bytes: PackedByteArray, fault: Callable = Callable()) -> int:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		var err := FileAccess.get_open_error()
		Diag.error("SaveTxn: cannot open %s for write — %s" % [path, error_string(err)])
		return err
	var stored := file.store_buffer(bytes.slice(0, bytes.size() / 2) if _fails(fault, "store") else bytes)
	file.flush()
	file.close()
	var check := FileAccess.open(path, FileAccess.READ)
	var landed: int = check.get_length() if check != null else -1
	if check != null:
		check.close()
	if not stored or landed != bytes.size():
		Diag.error("SaveTxn: %s holds %d of %d bytes — the write failed" % [path, landed, bytes.size()])
		return ERR_FILE_CANT_WRITE
	return OK

## `write_bytes` for a temporary file: a failed one is removed, so it can never be renamed into place.
static func write_tmp(path: String, text: String, fault: Callable = Callable()) -> int:
	var err := write_bytes(path, text.to_utf8_buffer(), fault)
	if err != OK and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return err

## Write `text` to `<path>.tmp` and rename it over `path`. On any failure `path` is as it was.
static func replace_text(path: String, text: String, fault: Callable = Callable(), tmp_ext: String = TMP_EXT) -> int:
	var tmp := path + tmp_ext
	var err := write_tmp(tmp, text, fault)
	if err != OK:
		return err
	err = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		Diag.error("SaveTxn: rename %s → %s failed — %s" % [tmp, path, error_string(err)])
		DirAccess.remove_absolute(tmp)
	return err

## Make the staged `ops` live. Each op is { "path": String, "tmp": String ("" removes the target),
## "kind": "region" | "world" }. Returns OK, or the first error with every moved file put back.
## Phase 138 — `other_journals` are the journals of other transactions over the same files (the region
## store's own, or the outer save's): while any exists, a `.bak` here may be their only old copy.
## Phase 347 review (#930) — bumped when a commit starts and again when it ends, whatever its outcome. A reader that
## copies the save's files without a lock (a backup snapshot on a worker) compares the count before and after its copy:
## a change means a commit ran during the copy and the copied set may be one-sided (a friend pair half old, half new).
static var commits := 0

static func commit(ops: Array, journal_path: String, fault: Callable = Callable(), other_journals: Array = []) -> int:
	if ops.is_empty():
		return OK
	commits += 1
	var err := _commit(ops, journal_path, fault, other_journals)
	commits += 1
	return err

static func _commit(ops: Array, journal_path: String, fault: Callable, other_journals: Array) -> int:
	var targets: Array = []
	var foreign_journal := false
	for other in other_journals:
		if str(other) != "" and FileAccess.file_exists(str(other)):
			foreign_journal = true
	if foreign_journal and not FileAccess.file_exists(journal_path):
		# Another transaction's journal is live: a `.bak` here may be its only old copy and the rename below
		# would overwrite it. Refuse before touching anything; the staged ops are kept for a retry once it settled.
		for op in ops:
			if FileAccess.file_exists(str(op["path"]) + BAK_EXT):
				# The staged ops stay intact (tmp files kept) so the caller can retry the same commit.
				Diag.warn("SaveTxn: %s is held by another transaction's journal — commit deferred" % (str(op["path"]) + BAK_EXT))
				return ERR_BUSY
	for op in ops:
		# Without a journal any `.bak` here is a leftover of a finished commit (its cleanup failed):
		# stale. Clear it, or a rollback of this commit could restore it over newer content. A surviving
		# journal means an interrupted commit whose `.bak` files are the only old copy: leave them.
		var stale := str(op["path"]) + BAK_EXT
		if FileAccess.file_exists(stale) and not FileAccess.file_exists(journal_path):
			DirAccess.remove_absolute(stale)
		targets.append({ "path": str(op["path"]), "had": FileAccess.file_exists(str(op["path"])) })
	if _fails(fault, "journal"):
		discard(ops)
		return ERR_CANT_CREATE
	var jerr := write_tmp(journal_path, JSON.stringify({ "targets": targets }))
	if jerr != OK:
		discard(ops)
		return jerr
	var done: Array = []
	for op in ops:
		var path := str(op["path"])
		var err := OK
		if FileAccess.file_exists(path):
			err = ERR_CANT_CREATE if _fails(fault, "backup") else DirAccess.rename_absolute(path, path + BAK_EXT)
		if err == OK and str(op.get("tmp", "")) != "":
			err = ERR_CANT_CREATE if _fails(fault, str(op.get("kind", "region")) + "_rename") \
					else DirAccess.rename_absolute(str(op["tmp"]), path)
			if err != OK and FileAccess.file_exists(path + BAK_EXT):
				done.append(path)   # moved aside already: roll it back with the rest
		if err != OK:
			Diag.error("SaveTxn: committing %s failed — %s; rolling back %d file(s)" % [path, error_string(err), done.size()])
			var clean := _rollback(done)
			discard(ops)
			if clean:
				DirAccess.remove_absolute(journal_path)
			return err
		done.append(path)
	# The commit point: past it a crash keeps the new state. If the journal cannot be removed the commit
	# did not happen: the `.bak` files stay and everything is put back.
	if DirAccess.remove_absolute(journal_path) != OK and FileAccess.file_exists(journal_path):
		Diag.error("SaveTxn: cannot remove %s — rolling back %d file(s)" % [journal_path, done.size()])
		var clean_back := _rollback(done)
		discard(ops)
		if clean_back:
			DirAccess.remove_absolute(journal_path)
		return ERR_FILE_CANT_WRITE
	for op in ops:
		var bak := str(op["path"]) + BAK_EXT
		if not FileAccess.file_exists(bak):
			continue
		if str(op.get("kind", "")) != "world" or DirAccess.rename_absolute(bak, str(op["path"]) + PREV_EXT) != OK:
			DirAccess.remove_absolute(bak)
	return OK

## True while a commit's journal exists, so a target missing beside its `.bak` is mid-commit, not gone.
static func in_flight(journal_path: String) -> bool:
	return FileAccess.file_exists(journal_path)

## Delete the staged `.tmp` files of `ops` (a save that is not going to commit).
static func discard(ops: Array) -> void:
	for op in ops:
		var tmp := str(op.get("tmp", ""))
		if tmp != "" and FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)

## Put every path in `done` back to its `.bak` (or remove it when it had none). True when all landed.
static func _rollback(done: Array) -> bool:
	var ok := true
	for i in range(done.size() - 1, -1, -1):
		var path := str(done[i])
		var bak := path + BAK_EXT
		if FileAccess.file_exists(bak):
			if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
				ok = false
				continue
			if DirAccess.rename_absolute(bak, path) != OK:
				ok = false
		elif FileAccess.file_exists(path):
			if DirAccess.remove_absolute(path) != OK:
				ok = false
	return ok

## Run on load: finish or undo a save that was interrupted, then delete stray `.tmp` / `.bak` files
## in `dirs`. `other_journals` are journals of other transactions over the same dirs: while any of them
## still exists its `.bak` files are kept. Returns how many files were removed or restored.
static func recover(journal_path: String, dirs: Array, other_journals: Array = []) -> int:
	var touched := 0
	if FileAccess.file_exists(journal_path):
		var f := FileAccess.open(journal_path, FileAccess.READ)
		var data: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
		if f != null:
			f.close()
		if data is Dictionary and (data as Dictionary).get("targets", null) is Array:
			Diag.warn("SaveTxn: an interrupted save was found — rolling back to the previous world")
			var targets: Array = data["targets"]
			# A target moved aside is restored from its `.bak`; one that had no previous file is
			# removed; one that was never reached (it had a file, no `.bak` yet) is left alone.
			var moved: Array = []
			for t in targets:
				if not (t is Dictionary):
					continue
				var tpath := str(t.get("path", ""))
				if tpath != "" and (not bool(t.get("had", true)) or FileAccess.file_exists(tpath + BAK_EXT)):
					moved.append(tpath)
			touched += moved.size()
			if _rollback(moved):
				DirAccess.remove_absolute(journal_path)
		else:
			DirAccess.remove_absolute(journal_path)   # torn before any rename: nothing to undo
	var keep_bak := FileAccess.file_exists(journal_path)
	for other in other_journals:
		keep_bak = keep_bak or FileAccess.file_exists(str(other))
	for dir in dirs:
		var d := DirAccess.open(str(dir))
		if d == null:
			continue
		for name in d.get_files():
			if name.ends_with(TMP_EXT) or (name.ends_with(BAK_EXT) and not keep_bak):
				if DirAccess.remove_absolute(str(dir).path_join(name)) == OK:
					touched += 1
	return touched

static func _fails(fault: Callable, step: String) -> bool:
	return fault.is_valid() and bool(fault.call(step))
