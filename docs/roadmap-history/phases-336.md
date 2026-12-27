# Roadmap history — Phase 336

## Phase 336 — The friends list: kept across restarts, online at a glance, a whisper away (done)

Phase 330 records an accepted friend request on both characters in host memory only (`FriendSlice.friends_of`), and
its source says the list is a later phase; #888 kept friendships on disconnect for this phase to persist. A player has
no way to see who their friends are, whether they are online, or to stop being someone's friend.

- Persistence: friendships are saved with the character's record on the host (`PersistenceSlice`, schema bumped with a
  migration that reads old saves as no friends) and restored on load; both sides of a friendship are written together,
  so a crash between them leaves no one-sided friend.
- Host projection: `FriendSlice.list_for(party)` returns, per friend, the display name, online or offline and, when
  offline, the last-seen time; the host syncs it to the owning peer only (on join, on a change, on a friend's
  connect/disconnect), never another player's list.
- Unfriend: an intent from the owner removes the friendship on both characters and tells the other side if online;
  rate-limited and validated like every social intent (the target must be a current friend).
- A Friends window (a dock entry and a shortcut in `controls_rows()`, following Phase 328's one-window rule): the list
  sorted online first, with Whisper (opens chat with the Phase 204 whisper command filled for that friend) and Remove
  (a confirm). Every label, the empty-list text and the last-seen time go through `I18n.t()` with locale-formatted time.
- A friend coming online or going offline shows a toast to the other side (a key + the name), off in settings.

**Acceptance criteria**
- [x] Suite (host): an accepted friendship survives a save and load on both characters; a save from before this phase
  loads with an empty list; the two-sided write leaves no one-sided friend if the second write fails (fault injected).
- [x] Suite (host): `list_for` marks a connected friend online and a disconnected one offline with a last-seen time; the
  sync reaches only the owner's peer (packet capture in the test).
- [x] Suite (host): an unfriend removes both sides; an unfriend of a non-friend, or over the rate limit, is refused with a
  reason key.
- [x] Suite: the Friends window lists online friends first, Whisper fills the chat input with the whisper command, the
  window obeys `UiSlice.open_window`; every new key exists in `en` and `pt_BR`.
- [x] Net harness step: two clients become friends, one disconnects and the other's list shows it offline; after an
  unfriend both lists are empty. (`friends_list_offline`: the harness runs one client process, so the host's own player
  is the other side; its synced list is checked as well as the host projection.)
- [x] The headless suite is green on both boot paths.
