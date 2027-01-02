extends RefCounted
## Phase 328 — how every window looks and how big it may be. One opaque style (alpha 1.0; no translucent variant),
## and a size budget: a window is at most the game viewport minus a margin, and a taller body scrolls.

const MARGIN := 16.0
## Font size of a window's body text (Phase 326: the tutorial panel is one smaller).
const BODY_FONT := 15
const BG := Color(0.11, 0.12, 0.15, 1.0)
const BORDER := Color(0.32, 0.34, 0.40, 1.0)
## Phase 359 — text of an error or refusal shown in a window (pink).
const ERROR := Color(1.0, 0.55, 0.72, 1.0)
## The window chrome, built by `_build_window` from these: inner margin on every side, gap between title bar and body,
## and the room reserved for the title bar (its real height is checked against this by the window rules tests).
const PAD := 12
const SEPARATION := 8
const TITLE_BAR_H := 32
## Height the window's own chrome (margins, title bar, separation) takes around its scrolling body.
const CHROME_H := float(2 * PAD + SEPARATION + TITLE_BAR_H)
## Width the window's own chrome (left and right margins) takes around its scrolling body.
const CHROME_W := float(2 * PAD)

## The one window background.
static func opaque_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = BG
	s.border_color = BORDER
	s.set_border_width_all(1)
	s.set_corner_radius_all(4)
	return s

## The largest size a window may have in `viewport`.
static func max_size(viewport: Vector2) -> Vector2:
	return Vector2(maxf(viewport.x - 2.0 * MARGIN, 1.0), maxf(viewport.y - 2.0 * MARGIN, 1.0))

## `size` limited to the budget.
static func clamp_size(size: Vector2, viewport: Vector2) -> Vector2:
	return size.min(max_size(viewport))

## Phase 349 — a full-screen panel's content in `scroll`: as large as it asks, never past the viewport's budget.
static func fit_scroll(scroll: ScrollContainer, content: Control, viewport: Vector2) -> void:
	var budget := max_size(viewport) - Vector2(2.0 * PAD, 2.0 * PAD)
	scroll.custom_minimum_size = content.get_combined_minimum_size().min(budget.max(Vector2.ONE))

## Fit window `p` (a window panel built by `_build_window`) to `viewport`: its scrolling body takes at most the room
## left under the budget, so a taller body scrolls instead of growing the window.
static func fit(p: Control, viewport: Vector2) -> void:
	var budget := max_size(viewport)
	var scroll: ScrollContainer = p.get_meta("body_scroll", null)
	if scroll != null:
		var body: Control = scroll.get_child(0)
		if body.has_method("fit"):   # Phase 349: a body with its own list sizes it to the viewport first
			body.fit(viewport)
		var want := body.get_combined_minimum_size().y
		scroll.custom_minimum_size.y = clampf(want, 0.0, maxf(budget.y - CHROME_H, 0.0))
		scroll.custom_minimum_size.x = minf(body.get_combined_minimum_size().x, maxf(budget.x - CHROME_W, 0.0))
	p.custom_minimum_size = Vector2(minf(420.0, budget.x), minf(300.0, budget.y))
	p.reset_size()
	p.size = p.size.min(budget)
