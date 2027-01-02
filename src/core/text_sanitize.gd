extends RefCounted
## Phase 345/351 — one cleaner for text a player wrote and another player reads (letters, signs): control characters,
## line and paragraph separators and the bidirectional marks and overrides (which reorder the text around them) are
## removed. Newlines are the caller's business: text with lines is split before each line is cleaned.

static func clean(text: String) -> String:
	var out := ""
	for i in text.length():
		if not is_blocked_code(text.unicode_at(i)):
			out += text[i]
	return out.strip_edges()

static func is_blocked_code(c: int) -> bool:
	return c < 32 or (c >= 127 and c <= 159) or c == 0x061C or c == 0x200E or c == 0x200F \
			or (c >= 0x2028 and c <= 0x202E) or (c >= 0x2066 and c <= 0x2069) or c == 0xFEFF
