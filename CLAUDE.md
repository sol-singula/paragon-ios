# Paragon for iPhone — working notes

Owner's brief (2026-11-09): "build a swift app for apple for a paragon app.
key things to consider are a matching ui to match our desktop app but also we
need to be able to ring the phone and send notifications".

- **Never behind the desktop** (founder, 2026-11-09: "ANYTIME we make changes
  to paragon, we update the site, ios app and web app. ALWAYS."). Every
  Paragon feature lands here too, in the same change: desktop release, the
  solbuild.net/paragon copy, and this app. If this app is behind, catch it up
  before calling the work done.
- **One contract.** The desktop app (repo `sol-singula/paragon`, web/src/lib/api.ts)
  is the reference for every function name, argument and shape. Add a screen by
  calling the same `public.paragon_*` function the desktop calls; never add
  rules here. Server changes go in the paragon repo (migrations, functions).
- **An outage never signs anyone out** (founder, 2026-11-09). Only a
  definitive auth answer (refresh token invalid, not found or revoked) ends
  the session; a network error, timeout or 5xx keeps it, `Session` retries
  with backoff and RootView shows "Reconnecting…". A failed data call never
  signs out. Same rule as the desktop's `web/src/lib/connection.ts`.
- **Signed in until Sign out** (founder, 2026-11-10: "they should never have
  to sign in again"). Supabase time-boxes every session at 12 hours
  (`session_expired`; every Paragon sign-out in the logs was that). The
  session stays in the keychain (`Supa`: `KeychainLocalStorage`, service
  supabase.gotrue.swift, after first unlock), and `Core/DeviceKey.swift`
  holds this install's device key (paragon-renew, the desktop's
  `lib/renew.ts`): when the SDK drops a session, `Session.renewOrSignOut`
  trades the key for a new one (`verifyOTP` magiclink) and only a 401
  `device_key_refused` (signed out here, removed from Paragon, banned,
  password changed) shows Sign in. Foreground runs `Session.wake()`. Sign
  out is `.local` (the SDK's default ended the desktop's session too) and
  revokes the key. Build 15.
- **Look.** `Design/Theme.swift` is the desktop's dark theme colour for colour.
  Branch circles follow the desktop's `lib/branches.ts` (SO orange, SH green,
  JG blue, BS white, everything else purple). Atlas is always the violet ring.
- **Calls.** Identity = member id, same as the desktop, so both ring.
  CallManager owns CallKit, PushKit and Twilio Voice; every callback is on the
  main queue. A VoIP push must always be reported to CallKit (iOS kills the app
  otherwise), even one that turns out not to be a call.
- **Call sounds** (founder, 2026-11-09), the desktop's too: incoming rings
  "Low Classic" (`Sounds/ringtone-low-classic.caf`, CallKit's
  `ringtoneSound`); outgoing plays "Pulse" (`Sounds/ringback-pulse.caf`,
  AVAudioPlayer) from `callDidStartRinging` to connect or end. `Sounds/` is a
  resources entry in project.yml. 44.1 kHz mono PCM, one 6 s loop each.
  Nothing of ours plays after connect (Pulse stops in `callDidConnect` and
  never starts once connected). Levels (founder, 2026-11-09): Pulse at
  player volume 0.35; `ringtone-low-classic.caf` is 6 dB quieter than the
  desktop master (CallKit's ring follows the ringer volume). Call voice is
  the system's (`.voiceChat` via Twilio's DefaultAudioDevice). A 31005 while
  ringing out or within 10 s of connect reads "Call ended · They hung up
  right away" and reports `.remoteEnded`.
- **Build 7, 2026-11-09** (desktop 0.10.19 main): after a connected call,
  `CallFollowUpBar` (Add promise / Follow up later, × or 30 s or the next
  call clears it) opens `PromiseSheet`; WHEN has Soon / Today / This week
  (`paragon_promise_slot` preview, `paragon_promise_add_vague`); Release's
  reason box is focused on open; All sorts by last activity, Waiting by
  urgency, no Sort picker; several promises fold into "N promises · next
  due …"; Done / Not needed / Hand / Change / Add / Release are instant
  (`GoneIDs`, `InboxModel.localTick`, back on a refusal); the timeline
  re-settles at the bottom; the composer starts one line and grows to 8 lines
  then scrolls (founder, 2026-11-10; Team's too), placeholder "Message".
- **Build 8, 2026-11-09**: the inbox tab (Waiting / All), branch filter and homeowners-only are the person's
  (`paragon_ui_prefs` / `_set`, as on the desktop): a UserDefaults copy
  applies at launch, the server's answer wins before the first queue read
  (`InboxModel.loadPrefs`, `choose(show:)`, `choose(brand:)`). No Who picker.
- **Build 9, 2026-11-09**: the call screen has the desktop's "Orbit"
  (`OrbitRing` round the avatar: amber 1.6 s a lap ringing, green 3.2 s
  connected; still for Reduce Motion), the client facts under the name (Job,
  Last, who else is on), Mute / Keypad / Speaker, then Add and Transfer once
  connected (`AddToCallSheet`: teammates from `paragon_call_targets` with
  `Presence` dots, or a number). Add is the desktop's conference
  (paragon-voice `control` add / remove / people, `CallManager.people`, read
  every 3 s); `Active.parent` is the server's call sid. The green "Return to
  call" bar runs a light streak. No Hold here: a hold ends our leg and the
  resume rings back, which this app does not answer by itself yet.
- **Build 10, 2026-11-09**: change a contact's name (founder: "we need
  functionality to change contact name"). "Edit name" in the conversation's
  ⋯ (or tap the name in its header), on a held inbox or Personal row, and
  the pencil in Contact info opens `RenameSheet` (prefilled, focused).
  Instant through `Core/Renames.swift` (the desktop's `lib/renames.ts`):
  the new name is on the row and header at once, `paragon_person_rename`
  runs behind it, a refusal puts the old one back with the reason, and the
  toast "Renamed to X · Undo" (`Toast.show(action:)`) renames back.
- **Build 11, 2026-11-10** (founder): everything is promises, nothing is
  owed: tabs are Waiting / All (`InboxModel.Show`), no Owed tab, label or
  count. No "Hand to…": the promise sheet's Change… (`PromiseTarget.Mode
  .change`, now with `owner`) is WHO, WHEN, WHAT; a new WHO saves after the
  time and text (`paragon_promise_reassign` / card_act 'hand'). Rows are
  always two lines (the promise as Name · what, or the preview); a promise
  shows no time on the row (it comes up when due), only "29m late" once
  late; owners by first name, never You / Team ("Anyone" when nobody has
  it); every span is short (`Stamp.compact`: 29m, 4h, 2d). **The one
  badge**: the app icon and the Inbox tab show only LATE waiting
  conversations, `paragon_badge_count()` (`Badge.refresh`, at launch, on
  coming to the front, after every inbox load); paragon-push sends the same
  number on every push and a badge-only push when it changes. Team and
  Alerts tabs carry no badge. **No Alerts page** (founder, same day:
  "Remove the 'alerts' page on iOS"): the tab, `AlertsView` and
  `AlertsModel` are gone; pushes still arrive, and a tapped one opens its
  conversation (or Personal, or Team), else the inbox (`Router.open(push:)`).
- **Build 12, 2026-11-10** (desktop: search names, Homeowners only,
  release hides, promise instead): search results keep the name's width
  (Text and Call are round icon buttons, `IconCircleButton`); the filter
  menu has a **Homeowners only** toggle (`InboxModel.choose(homeownersOnly:)`,
  saved as `inbox.homeowners_only`), so there is a Who switch again, the
  desktop's; a released conversation stays out of Inbox and Personal on the
  server (`paragon.release_hides`), and Personal drops the row at once; the
  Release sheet has **Add a promise instead** (dismisses, then
  `PromiseSheet` with WHAT = the reason), highlighted with a hint when the
  reason reads like a job still to do (`looksLikeFollowUp`, the desktop's
  words).
- **Build 13, 2026-11-10** (founder): a promise or follow up without a
  call: a handshake in the composer (`Composer.promise`) opens
  `PromiseSheet`, and the conversation's ⋯ has **Follow up later…**
  (`ConversationHeader.followUp`, WHAT "Follow up with <name>"), in Inbox
  and Personal conversations. The WHO picker shows names only, never a role
  (founder: nobody should feel inferior to a role); Transfer already did.
  Homeowners only is off unless the saved pref is `true`. The open
  conversation is a pushed screen (`router.inboxPath`), so a row leaving the
  list never closes it.
- **Build 14, 2026-11-10** (founder: "the whole 'private' thing makes no
  sense", "many more quick options on moving promises", moved to tomorrow
  9 am "it should naturally release"). No private eye on a row: promises
  are the team's (the server's `private` is always false). WHEN in
  `PromiseSheet` is the server's list (`paragon_promise_choices`: In 1 hour,
  In 3 hours, Soon / First thing, Later today, This afternoon, Today,
  Tomorrow, Tomorrow 9 am, Tomorrow afternoon, This week, Next Monday 9 am,
  Next week, In 2 weeks, Next month, in the line's hours) in Today / next
  day / Later rows (`FlowRow`); violet ones Atlas places. Add saves a
  choice through `paragon_promise_add_vague`, Change through
  `paragon_promise_move`; a picked time as before. An older server gets the
  old chips. A promise is on a row only once due (`RowItem.isDueNow`), and
  a promise added or moved to later takes its conversation out of Waiting
  at once until something new happens (`LaterMarks`). A waiting row never
  shows a time ahead: how long they have waited, or how late.
- **Build 16, 2026-11-10** (founder, "Flame sweep"): the activity feed,
  a band under the inbox list (`Features/Inbox/FeedBand.swift`, the
  desktop's `ActivityFeed.tsx`): `paragon_activity_feed(p_since)`, read
  every 30 s while the inbox shows, at most three cards newest on top, five
  minutes each, a fourth pushes the oldest off. A card drops in on a spring
  and one flame gradient crosses it (`FeedCardView`); still for Reduce
  Motion. No label, no points. "All quiet for now" when nothing is new; no
  band while searching or when the server has no such function.
- **Build 22, 2026-11-10: feed reactions** (founder): cards stay ten
  minutes; staff react with an emoji (`FeedReactionsRow`: a quick row, +
  for the picker, in a popover), shared with everyone
  (`paragon_feed_react`, `paragon_feed_reactions(ids)` on each poll); the
  emojis keep moving while shown (`AnimatedEmoji`, bounce / wiggle / pulse,
  still for Reduce Motion); long-press one for who. "All activity" at the
  band's bottom right opens the last 24 hours (`ActivityListView`,
  `paragon_activity_feed(p_since, p_limit: 300)`), where you react too.
- **Build 17, 2026-11-10: gold cards** (founder: "add golden ones ... the
  email forms ANYTIME we get a form request ... MOST PRIORITY ... just ready
  to call"). The desktop's `screens/inbox/Gold.tsx`, here
  `Features/Inbox/Gold.swift`. A `paragon_queue` row with `gold` and an item
  of kind `web_form` (its `web_form`: the form, `try`, `max_tries`) is gold
  (`QueueItem.goldItem` / `isGold`, `Theme.gold`), first in Waiting whatever
  the sort keys say, "Website form · what they want" on the second line and
  "Try 2 of 3" where the time goes. Never a promise: no hand, no violet, no
  Done / Not needed / Change. Hold the row: Try again later
  (`paragon_web_form_later`, instant through `GoneIDs` + `LaterMarks`) or
  Talked to them (`paragon_web_form_done`). The conversation has a gold wash
  and `GoldPanel` on top: the form, a big gold Call (`calls.place`), Try
  again later, Not gold any more. An older server sends no gold and nothing
  shows. The server side is the paragon repo's "Gold cards" note.
- **Notifications.** paragon-push sends APNs for `paragon.notifications` rows
  and personal-line texts. No automatic texts to customers come from here:
  everything the app sends is a person pressing Send.
- **It is an Xcode project** (owner, 2026-11-09): `Paragon.xcodeproj` is
  committed and the owner opens it as it is. `project.yml` is its source:
  change targets and settings there, push, and CI regenerates and commits
  the project once it builds. Never hand-edit the .pbxproj. The config with
  the public anon key is committed so it opens with nothing to fill in.
- CI (`.github/workflows/build.yml`) builds for the simulator, unsigned. Check
  it after a push; nothing else here compiles Swift.
- Commits: no model names in messages.
- **Caught up 2026-11-09** with the desktop's 0.10.13: Team chat (tab, channels,
  paging, faces, @mentions, photos/GIFs in `paragon-team` through signed
  links, reactions on long-press, reply, edit/delete, the per-channel bell,
  DND), photos in and out of customer texts (`paragon-shared`, then
  `paragon-send` with `attachments`), emoji, faces on what we sent (by name
  from `paragon_team`, Atlas's ring for Atlas), presence (the desktop's
  Realtime channel `paragon-presence`, keyed by member id; green dot, red
  phone for `on_call`), the house photo full screen, "Founder" for the
  owner role (`Role.label`), and a read-only Costs for founders. Lines admin
  stays desktop only.
- Storage goes through Supabase Storage's REST endpoints (`Core/Storage.swift`),
  not the SDK, like every other request here. `muted_until` / `dnd_until` can
  be `"infinity"` (`TeamTime`). Team reads poll (4 s in a channel, 15 s for
  the overview) where the desktop uses Realtime.
- **Round 2, 2026-11-09** (desktop 0.10.14): previews are one line ending
  in "…" (`Preview.line`); hold an inbox or Personal row to Release
  (`paragon_thread_release`, `ReleaseSheet`); founders and managers tap a
  teammate's face in Team (or the Personal menu) to open their personal line
  (`paragon_personal(p_member)`, `Router.personalOf`); Contact info
  (`ContactInfoSheet`, `paragon_person` + `paragon_person_details`) from a
  conversation or a Personal thread; "Who is this?" (`WhoIsThisBar`) while
  `ask_type`, and a "New" tag on Personal rows. No owner's name anywhere:
  `threads[].owner` and `history[].owner` are not decoded.

- **Search and the hour's light, 2026-11-09**: the Inbox, Personal and Team
  lists sit on `DayGlow` (`Design/DayGlow.swift`, the desktop's `lib/phase.ts`
  phases and hues), a still gradient re-read every two minutes that
  crossfades once on a change; never a repeating animation or a blur (that
  is what made the Setter app slow). Inbox search is the desktop's: as you
  type (2+ characters, 300 ms) `global_search` plus `paragon_queue` with
  `p_search`, grouped, and every client or conversation has Text and Call
  (`SearchHitRow`). A lead with no conversation opens `NewMessageSheet`
  filled from `paragon_lead_contact`; Call starts the thread, then calls.

- **The mockup's look, 2026-11-09** (founder-approved `paragon-ios-screens`):
  the tab bar is ours (`Design/TabBar.swift`, `ParagonTabBar`): flat, full
  width, panel at 94% with a hairline, teal for the chosen tab, rose counts.
  The system bar is hidden on every screen (`hidesSystemTabBar()` on each
  tab root and each pushed screen), so iOS 26's glass pill never shows; the
  bar steps aside for the keyboard and inside a customer conversation. Tab
  roots and conversations draw their own top bar (`TopBar`,
  `ConversationHeader`) with the system navigation bar hidden; the edge
  swipe back is kept by the UINavigationController extension there. Section
  headers are `SectionLabel` / `Section(label:)`: small, uppercase,
  letter-spaced. Branch marks are solid circles with white letters (dark on
  Blackswan's white).

- **Instant send, 0.10.15 (build 2), 2026-11-09** (founder: "the second we
  hit send, it should go to the conversation"): Send never waits. Texts go
  to `Outbox` (`Core/Outbox.swift`), Team posts to `TeamOutbox`: the bubble
  shows at once with the local pictures, our face and "Sending…", the box
  clears and keeps the keyboard; uploads and `paragon-send` /
  `paragon_team_post` run behind, one at a time per thread so order holds.
  A text steps aside when the timeline has its `message_id` (or the same
  words out within two minutes); a Team post as soon as the post answers
  with the message. A failure stays rose, "Not sent · Tap to retry", with
  the server's reason, and Delete in its menu. The stores outlive the
  screen. Every rule is still the server's (line, locks, STOP). The build
  number goes up with every upload.

- **Promises and the one inbox, build 3, 2026-11-09** (the paragon repo's
  CLAUDE.md, "Promises and the one inbox", is the contract): hold an inbox
  or Personal row, or open the conversation's ⋯, for **Add promise…**
  (`Features/Promises/Promises.swift`, `PromiseSheet`): WHO from
  `paragon_promise_people` (me first, greyed with `why_not`), WHEN (In 1
  hour, 4 PM today, Tomorrow 9 AM, or the picker), WHAT (200 characters).
  A promise given to someone else takes the row off my inbox at once
  (`InboxModel.clear`) and `Toast` says "Promised to Ryan · due 9:00 am".
  The Atlas guide is gone: a row with `atlas` (or items) is a conversation
  row tinted violet with a thin violet edge and one who · when · what line
  (`QueueRow.itemLine`); its menu has Done, Not needed, Change…
  (promises through `paragon_promise_*`, other cards through
  `paragon_atlas_card_act`). Most urgent is the server's order
  (`sort_key`, plain code-unit compare); overdue is rose and relative to
  `due_at`. A conversation lists its open promises at the top
  (`OpenPromises`, `paragon_thread_promises`, never the owner's name). The
  tab's count is waiting rows plus my overdue promises. Every new queue
  field is optional, and items decode leniently (`LossyList`, `Lenient`).
- **Build 18, 2026-11-10**: the inbox filter is one choice (founder: "All"
  "Homeowners only" "Logistics only" or branch specific, All by default):
  `InboxModel.filter` = all | homeowners | logistics | brand:<brand>, saved as
  `inbox.filter` (the server also writes homeowners_only / brand for older
  builds), read through `paragon_queue(p_filter, ...)` with the old call as a
  fallback. The All tab reads **Recent**, newest first. Calls lead with the
  branch: CallKit's name is "SH · Sonya Russell" (`CallManager.callerName`,
  `Branch.of(brand).code`) in and out, the call screen shows the line under the
  branch, and the card is read with the call's sid
  (`API.callCard(thread, parent:)`) so it names the line dialed, not the 877.
- **Build 19, 2026-11-10**: whose promises show (founder: "make sure i only see
  my own"): the filter menu's My promises (default) / All promises,
  `InboxModel.promises`, saved as `inbox.promises`, sent as `p_promises`. One
  promise per conversation: a row's menu and the conversation's menu say
  **Change promise…** while one is open, and the Add sheet finds the open one
  (`findExisting`) and becomes Change promise (the server changes it).
- **Build 20, 2026-11-10**: search a number (founder: "if it doesnt exist, we
  need the option to still click text or call ... it should ask us what line").
  A search of 10 digits (or 11 starting with 1, any formatting;
  `LinePick.digits`) also asks `API.phoneLookup` (`paragon_phone_lookup`); a
  person found shows as a conversation, and when nobody has the number (no
  conversation, no client exactly matching) a **Number** row, formatted, with
  Text and Call. Return in the search texts it, Cmd+Return calls it. A number
  with conversations never asks (its own line); one without opens
  `LinePickerSheet`: `LinePick.usable` (New message's rule now too, minus the
  lines I am blocked from, `LineInfo.blocked`), the area code's state first,
  then most texts, "SH · Solara Main", the first row saying why. Picking calls
  `startThread(brand, state)`; Text opens it with the composer focused
  (`ComposerFocus`, `Composer.autoFocus`), Call places the call.

## Leaving a conversation after acting in it (founder, 2026-11-10)

"It should always clear spam." Marked spam (Who is this? or Contact info):
the row comes off the list (`InboxModel.clear(follow: false)`) and the
screen pops back to it. A text sent, a call ending, any other type, a
promise or gold's buttons re-read the inbox, and the inbox re-reads when you
come back (`inboxPath` shrinks), so the row is already gone. A read never
swaps the open conversation for the next one any more; Release and a promise
given to someone else still do (`clear`). The desktop matches (`actedOn`).

## Build 23, 2026-11-11 (founder)

- **Typing is the composer's own.** `Composer` keeps the words in its own
  `@State` (no binding up to the conversation), so a keystroke redraws the
  box only, never the timeline, and the 6-second read can't touch the text.
  Drafts are per conversation (`Drafts`, in Composer.swift: memory at once,
  UserDefaults `paragon.drafts.v1` half a second after typing stops and when
  the box goes or the app leaves the front), keyed `thread:<id>`; Send
  clears it. The composer is `.id(draftKey)`, so a branch chip brings that
  thread's draft.
- **Opens at the very bottom.** `TimelineList`'s bottom mark sits under the
  content's padding, outside the LazyVStack; open scrolls there unanimated
  and again as the lazy rows settle (to 1.6 s). `pinned` (the mark within
  90 pt of the viewport) keeps you at the bottom when something new comes,
  the keyboard comes up or the composer grows; ours always scrolls.
  Build 35 (owner, 2026-11-24: still had to scroll up sometimes): the list also watches its content height. For 3 s
  after opening (`stickUntil`, ended by any drag), and whenever pinned, content that grows (a photo loading, history
  arriving, a banner above) scrolls back to the bottom, and growth no longer counts as scrolling up, which used to
  turn `pinned` off and leave later rows below the fold.
- **Urgent / Recent / Personal.** "Waiting" reads **Urgent** everywhere
  (the server's value stays `waiting`). No Personal tab: a member with a
  personal line (a `paragon_lines` row of kind `personal` whose
  `owner_member_id` is me, or any `paragon_personal` rows) gets the inbox
  filter **Personal**, every conversation on the line newest first, no
  sub-filters; it is not saved to `paragon_ui_prefs` (the desktop knows
  waiting / all only). A teammate's line (founders and managers, from Team)
  still opens `PersonalView`, off the tab bar, with no sub-filters either.
  A personal-line push opens its thread over the inbox.
- **No New message button**: search a name or a number and Text it.
- **Reactions** (the desktop's `lib/reactions.ts`, `Reactions` in
  Timeline.swift): hold a text to react; it goes as a text through the
  Outbox (the Android / Quo form). Reactions read as one quiet line.
- **A reply or a reaction answers them at once**: `Outbox.send` marks the
  thread (`InboxModel.answered(thread:)`): out of Urgent, off the late
  count and the row's late clock until they write again (waiting since
  after the mark) or the send fails; the queue is read as soon as the send
  lands.
- **Gold at once**: a `lead.*` push in the foreground or tapped, a new
  `lead` card on the feed, and coming to the front each read the queue now
  (`InboxModel.refreshSoon`, one read however many come together; no faster
  poll). A gold card is due two minutes early (`RowItem.isDueNow`) for a
  phone clock behind the server's.
- **Calls stay out of Recents**: `includesCallsInRecents = false`; CallKit
  still rings.
- **The line picker offers Solara One**: `LinePick.offered` is kind
  `customer` or brand `Solara One` (its line is kind `contractor`).

## Build 24, 2026-11-16 (desktop 0.10.32)

- **Same address** (`Core/BranchMember.swift`, `SameAddress`, the desktop's `lib/sameAddress.ts`):
  `paragon_same_address(p_people)` asked in one batch for the rows on screen (30 ms window, up to
  200 ids, kept 3 minutes). An amber "Same address" chip after the conversation count on an inbox
  row; "Same address as Trent, Jarvi +N" (up to 3) under the name in the conversation header, a
  name opens that person.
- **Branch members** (`paragon_me().branch`, `Me.branch`, `BranchMember.on`): plain grey marks,
  numbered when there are several ("Conversation 1 / 2" in the stack menu), no brand in the header,
  search lines, call screen or CallKit name, no "Sends as", no branch filters, no "Also" row, no
  line picker, no New message, no Number row in search and no Text / Call on a client nobody has
  talked to ("You can reply only where they already talk with us"). The server enforces all of it.
  There are no Atlas, Crew or dashboard entries on iPhone to hide.
- **After-call card** (`Features/Conversation/IntakeCard.swift`, the desktop's
  `screens/inbox/IntakeCard.tsx`, "Popup 2"): under every answered call in the timeline.
  `paragon_call_intake` (with `held_until`, `claimed_by`, `draft`, `geo`), read every 4 s while busy
  and 15 s while ready, stopping once settled. Hidden while held for the rep who took the call;
  "X is adding this to Nexus…" while someone else's press runs; Try again on a failed read; Already
  booked with a hide. The form: client (name, address, email, what they want, branch), then the
  appointment (type chips, day, time in the customer's zone, who goes from
  `paragon_call_intake_assignee` with the desktop's notes and "Use <name>", notes, the confirmation
  text switches or "this type sends no confirmation"). Who goes must be picked before it books.
  Edits saved with `paragon_call_intake_draft` (700 ms after typing), a changed address re-placed
  through `paragon-intake` `geocode`. The button claims (`paragon_call_intake_claim`), creates the
  lead (`paragon_nexus_lead_create`, linking a duplicate), books as the member's own Nexus login
  the way the desktop does (`NexusBooking`: `users` / `enterprise_users`, the calendar's roster,
  `appointment_types`, `resolve_appointment_timezone`, `appointments`, `activity_main`,
  `activity_log`, `paragon_booking_link`, through `API.table`, plain PostgREST), then
  `paragon_call_intake_set('done')`; a failure releases the claim.
- **Contact plan** (`Features/Conversation/ContactPlan.swift`, design "Plan 1"): new on iPhone, at
  the bottom of Contact info. `paragon_contact_plan` every minute (4 s while updating): the label,
  its state and "+ Follow-up" on one line, one row per item with a single quiet line under it, the
  next one highlighted, Atlas's last change for a day, and no "Booked: …" note under an appointment
  row.
- My promises already sends `p_promises` and filters nothing here, so the server's new rule (only
  mine for every card kind but gold web forms) needed no change.

## Build 25, 2026-11-16 (founder: "iOS users aren't really able to see who's on the phone live like you would on desktop")

- **The team is live** (`TeamStore`, the desktop's `lib/team.ts`): `paragon_team` re-read every
  10 s while the app is in the front, at once when it comes back, and 800 ms after a call here
  connects or ends (2.5 s after one is placed; `TeamStore.refreshSoon`, hooked in `CallManager`).
  The presence ping stays every 30 s. `onCallWith` is person id → the teammate on the phone with
  them (me included, calls with no person left out); `othersOnCall` is everyone but me.
- **On the phone strip** (`Features/Inbox/OnThePhone.swift`, the desktop's team rail): under the
  Urgent / Recent row, only while a teammate other than me is on a call. "N on the phone", then a
  chip each: face with the red phone, first name, "with <call_with> · 4:07" ticking (`CallSpan`,
  the desktop's). A tap opens `call_person_id`'s conversation (`Router.open(.person)`); no person,
  no tap. No line or brand on it for anyone; `call_with` is the server's.
- **Inbox rows**: a person on the phone with one of us reads "Ryan on the phone · <last message>"
  (red phone; "You are on the phone" for mine) on the second line (gold keeps its own), and is out
  of Urgent and its count while the call lasts (the desktop's `isWaiting`); Recent still shows it.
- **Conversation**: "Ryan is on the phone with them · 4:07" under the name while someone else is on
  with them; Call carries a phone and the first press reads "Call anyway?" (6 s), the second calls.
- No server change. (Sitting in came to iPhone in build 48.)

## Build 29, 2026-11-23: Microphone & speaker (owner)

"Click something in our personal settings to adjust/test mic. or even adjust the source." Settings → **Microphone &
speaker** (`Features/Settings/AudioTestView.swift`), the desktop's page on the phone: pick the microphone (the iPhone's,
a wired or Bluetooth headset: `AVAudioSession.availableInputs`), a live level, record five seconds and hear it back, and
the system route picker for where sound plays. The choice is this phone's (`AudioPrefs`, UserDefaults
`paragon.audio.input`); `CallManager`'s audio block applies it on every call (`AudioPrefs.applyInput()`), and a headset
that is not connected falls back to the default. Not offered during a call.


## Build 30, 2026-11-23: Atlas missions (owner)

Singula's prospecting agents run in Paragon as Atlas following **Missions** (desktop and web: the Atlas bar, the
Atlas card, the ring in Urgent, Settings → Missions; database in the paragon repo,
`20261123200000_paragon_atlas_missions.sql`). On the iPhone:

- `Me.atlasControl` / `missionEditor` (Mason, Ryan, Aaron, Taylor / Mason, Ryan) and `QueueItem.atlasThread`.
- Inbox rows: an Atlas hand-off wears the violet ring with Atlas's orbit on the face's corner (tag 2).
- `AtlasMissionBar` above the message box on a `prospecting` thread, for Atlas control only: what Atlas is doing,
  Interrupt, Back to Atlas, and the mission menu (`paragon_thread_atlas` / `_set`, read every 20 s while open).
  A reply from the phone pauses Atlas by itself (the server writes it to the engine as a human send).
- Settings → Atlas → Missions (`MissionsView`) for mission editors: edit and save as a new version.
- People & access switches stay on the desktop, like the rest of People.

## Build 31, 2026-11-23: the Urgent order is the server's (owner)

The owner picked the proposed Urgent order (canvas "Urgent order: 20 cases"): emergencies, a new website form, missed
calls and voicemails, texts, website Try 2-3, promises once due, Atlas hand-offs, follow-ups Try 1-2-3, website Try
4+ (`paragon.queue_core`, paragon repo `20261123240000_urgent_order.sql`). `InboxModel.visible` no longer lifts gold
above the keys; it does so only for a server that sends none.

## Build 32, 2026-11-23: first-try website leads in orange (owner)

A gold card nobody has called yet (Try 1) is orange #FF8A3D (text #FFB27A) with "Not called yet"; from Try 2 it is
gold (`GoldTone.of(webForm)` in `Gold.swift`, the desktop's `goldTone()`): the Urgent row's fill and edge, its Try
chip and second line, and the conversation's gold panel and Call button.

## Build 33, 2026-11-23: the wall on a call is asked on screen (owner)

"It does the audio thing, but it doesn't let me push 2 or push any button to override it." The voice menu's 1 / 2
never reached paragon-voice. `CallManager.place` now asks `paragon_call_walled(thread)` first; when walled, RootView's
dialog offers Call anyway (ten minutes), Call, never ask again for them, and Cancel, records it with
`paragon_wall_override` and then dials (`dial`). A server without the check falls through to the voice menu.
Transfers on the Solara One logistics line now list someone who talked to the person for another brand
(`paragon_call_targets`, server only).

## Build 34, 2026-11-23: the contact plan shows Atlas re-planning after texts (owner)

Twenty quiet minutes after the last text Atlas reads the conversation once and moves the plan (paragon
`20261123280000_conversation_settled.sql`). `ContactPlanSection` shows it from `paragon_contact_plan`'s `settle`:
"Texting · plan updates ~3:22" while the texts go on, "Reading where the texts ended", then "After the texts" with
what Atlas decided ("Ended with the quote sent, waiting on them. Next: follow up on the $2,140.52 quote, Wed 10 AM").

## Build 36, 2026-11-25: a branch member can start as their brand (owner)

`paragon_me().start_brand` (`Me.startBrand`, `BranchMember.startBrand` / `.canStart`; paragon
`20261125110000_branch_member_starts_on_brand.sql`): a branch member with one (Troy, Solara AZ1, "Just Glass") may
start a conversation. Text / Call on a lead nobody has, and on a typed number (the Number row is back for them), open
New message with the brand fixed: no brand, line or state picker, footer "Sends as Just Glass". The state is the
place's, else the area code's (`p_state_guessed` true), else empty; `paragon_start_thread` always uses their brand and
falls back to their own state's line. Its errors show as they come ("They already talk with us in another
conversation…"). A branch member with no start_brand (Alyssa) is unchanged.

## Build 42, 2026-12-04: Atlas's posts as flags, and Viewed (owner)

Design D (`AtlasEventCard.swift`): Signed & filed (green) and the new **Viewed** (blue, event `viewed`: a customer opens
their proposal for the first time) are one line in a tinted swallowtail flag (`SwallowtailFlag`, `AtlasFlag`): label and
icon, then customer · place · amount · sent by (never the company; Viewed's amount only when > 0), truncating; outlined
buttons after it (`OutlinedButtonStyle`): Open (solbuild.net/admin/lead/<id>) and, for Signed, Signed copy (icon only and
no "sent by" on compact width). The tint drifts (gradient 3x the flag's width, 10 s back and forth; still for Reduce
Motion). The 6 pm leaderboard keeps its accent bar. Unknown event types show the message body. The channel's gear
("What Atlas posts here", owners only, `paragon_team_atlas_posts` / `_set`) has Signed & filed, Viewed and the leaderboard.

## Build 45, 2026-12-05: voice to text, and a calmer composer (owner)

"The area around our text box ... is very complicated and compact ... we need to add another for voice to text ... a smart
model that can accurately know what they're saying." The composer is **+ · box · mic · Send**: photos, files, GIF, emoji
and Add a promise moved into the + menu (nothing removed). The mic (`Core/Dictation.swift`) records AAC .m4a with
AVAudioRecorder (16 kHz mono, at most 3 minutes, never during a call), tap again or Done to stop, Cancel throws it away;
`API.dictate` posts it to `paragon-dictate` (paragon repo) with the thread and person, and the words are added to the end
of the box to read and edit: dictation never sends. The server transcribes with OpenAI gpt-4o-transcribe told our trade
words and the conversation (read with the member's own token), then Claude cleans it up; the audio file is deleted at
once and neither the audio nor the words are stored. The microphone description says it is also used to dictate.

## Build 46, 2026-12-06: Release always asks keep or stop (owner)

`ReleaseSheet` is the desktop's dialog: "Release <name>?", the reason box, then "Keep reaching out to this number?" with
two equal buttons, **Keep their plan** (cyan) and **Stop all contact** (rose), nothing picked on open. Release needs a
reason of 3+ characters and a choice. `API.releaseThread(_:reason:cancelPlans:)` sends `p_cancel_plans` to
`paragon_thread_release`: false keeps their tries, promises and follow-ups; true removes every promise, the contact plan
and every text and call reminder for the number (it comes back only if they text or call). "Add a promise instead" is a
small violet link now, not a button.

## Build 47, 2026-12-06: links open, "via Toll free" (owner)

"make links in or outbound clickable": `Linkify.attributed` (Timeline.swift) makes http(s):// and www. addresses in a
text tappable (cyan, underlined), the desktop's `lib/linkify.tsx` rule, in their texts and ours (sending ones too). A
text that came in on another line than the conversation's (`TimelineEvent.via`, from `paragon_person`: an old Solara
customer texting the 877) reads "9:14 am · via Toll free" under it.

## Build 48, 2026-12-08: sit in on a teammate's call (owner: "it seems we cant listen in on calls on mobile.. fix that")

Build 47's links never got their own number (project.yml stayed at 46), so they ship in 48 too. Founders and managers
get the desktop's **Sit in on the call** (listen only): the On the phone strip's chip is a menu for them (Open the call
with …, Sit in on the call), and so is a teammate on a call in Team's faces (their personal line, Open the call, Sit
in). `CallManager.listen(member:name:)` asks paragon-voice `control` `listen` (`API.callListen`, `{parent, thread_id,
teammate}`; the server moves their call into its conference without a sound and refuses anyone but a founder or
manager), then places a CallKit outgoing call ("Sitting in · Ryan", no DTMF, hold or grouping, not in Recents) that
connects with `params = ["listen": parent]` and nothing else, muted; the server's TwiML joins the conference muted too,
so nothing said here can reach the call. CallKit's unmute and keypad are refused for it; no ringback, no people poll,
no after-call bar. `Active.listening` shows `ListenScreen`: violet, "Sitting in", "<teammate> with <customer>", the
clock, the job, Speaker and **Stop listening** (`end()`, this leg only); the tucked bar is violet "Sitting in · Ryan".
Their call ending ends it ("Ryan's call ended").

## Build 52, 2026-12-11: the end of day leaderboard shows everyone with a number (owner)

"make sure our end-of-day report has everyone that made a sale ... or that has statistics": a row shows when any of sold,
signed, appointments, calls, talk time or texts is above zero (it needed calls or texts, so Troy's two sales on Dec 10 were
left off). paragon.team_board now returns those rows, sellers who are not Paragon members included.

## Build 58, 2026-12-17: the promise picker 3b and hanging up ends the call (owner: "build the promise popup and the hang-up fix on the iPhone")

- **The promise picker 3b** (the desktop's 0c83da6, `moreChoices()` / `WhenPicker` in web/src/screens/inbox/Promises.tsx):
  `PromiseSheet` keeps WHO, WHEN, WHAT stacked (the desktop's two panes, on a phone). WHEN is three columns side by
  side, Today, the next work day ("Tomorrow Thu 18", or its weekday) and Later, each time with its clock time under it
  ("≈" when Atlas places it, the day for Later), in time order. `PromiseTimes.more` adds the desktop's extra times to
  the server's list: In 15 minutes; the next work day at 8, 11 (Late morning), noon, 4 and 5; the work day after it,
  Friday and three months out at 9. A Today or next-day time past 5 pm is greyed, dashed, "after 5 pm", and cannot be
  picked. The added times are `local:` hints, saved as their exact time (`promiseAdd` / `promiseUpdate`), never sent as
  a hint. The date picker is behind **Another date and time** (always shown when the server has no list).
- **Hanging up ends the call at Twilio** (the desktop's 63e7cb2, Taylor / Timothy Linskey): every hang-up of my own
  call out (the CallKit end action, so the app's button and the system's alike; never a call in or a sit-in) also asks
  `paragon-call-hangup` (`API.callHangup`, `{parent, thread}`, the member's session) by the call's sid, else the
  conversation. The call is remembered for ten minutes (`CallManager.hungUpByMe`): one that still connects is
  disconnected at once and hung up at Twilio again, never shown; one hung up while its token loaded never dials.

## Build 59, 2026-12-28: team chat scrolls right, and one odd value never empties Team (owner)

"our team chats show weird. scrolling is odd, sometimes it doesnt even scroll all the way to the bottom or cuts off texts
and in ryans, he sees no conversations even though he's logged in correctly."

- **No channels** (Ryan): Settings → Notifications saves quiet hours one field at a time, so only a start was stored and
  `paragon_team_channels` answered `me.quiet.end: null`; `TeamQuiet.end` was required, so the whole Team page failed to
  read. `TeamQuiet` fills a missing part with the server's defaults (21:00 to 07:00), and people, channels, messages and
  Atlas's cards are read one by one (`LossyList`): one that can't be read never takes the rest. "You're not in a channel
  yet" shows only after a good read. The server half is the paragon repo's `20261228220000_member_quiet_whole.sql`.
- **Scrolling** (`ChannelView.list`): the customer conversation's list (`TimelineList`), rows measured up front (lazy
  past 300), the bottom mark under the padding, unanimated moves repeated while rows settle, a finger ends them. Where
  the list is lives in `Place`, not in state, so a scrolled frame redraws nothing. Earlier messages load at the top after
  the open, keeping your place; someone reading back is never moved and gets a **New messages** button.
- **Signed / Viewed flags** wrap whole under their label on a phone instead of one cut line.
- **Figtree** (owner: "Switch to Figtree"), also in build 59: words use `.fig(size, weight:)` (or `.ui`, `.meta`, `.name`
  …), never `.system(size:)`, which stays for symbols and the monospaced keypad. Files in `Fonts/`, one per weight.
  Sizes are scaled 1.05 so text reads as large as before.

## Build 60, 2026-12-28: the vibrant inbox (owner, picked from the preview; the desktop's `inbox/rows.css`)

`Features/Inbox/InboxCard.swift`: `CardKind` (call, new, retry, promise, follow, missed, text) and `CardFill` are the look
of a row and of the block over its conversation (`GoldPanel`, `OpenPromises`). A new lead is gold and the only card that
glows; every later try is one amber; promises and follow-ups say the first name of whoever it is on; on the phone is
bright green with moving bars. Rows are cards with no separators, side lines or arrows (the `NavigationLink` sits under
the card). Branch marks are solid gradients (`Branch.mark`). `CometBorder`: a new lead arrives whole, with a streak that
laps its border twice and fades moving forward, once per card (`Arrivals`), off with Reduce Motion.
Build 61: short cards close together, 48 pt with 3 pt between and a 32 pt photo, text sizes unchanged (owner, 2026-12-28:
"i want to be able to see far more cards but text size be consistent"). Never grow a card to fit something new.
Build 62 too: `CometBorder` circles until one of us texts or calls (`WebForm.touched`), five minutes at most from when the card
came up (owner, 2026-12-28: "a lot of people somehow don't realize when a new lead comes in"); `Arrivals` is gone. Reduce Motion
gets a steady bright ring.
Build 62 too: the end of day post has a **Sale velocity** line (owner, 2026-12-28): sold per working day over the last 30
working days, percent of the daily goal ($8,000), and the change against yesterday and last week (`TeamEvent.Velocity`,
`velocityText`). Posts from before it have no line.
Build 62: a plain conversation has no tint, and Atlas's posts wear the same theme (owner, 2026-12-28: "act like a theme"):
`PostLine` / `PostKind` in `AtlasEventCard.swift`, one colored line each (Viewed blue, Signed & filed green, Today orange into
pink, End of day violet with Day / Week / Month in it), a report's numbers on a plain card under it. The 8 am post is drawn now
(it used to be its plain words). The swallowtail flags and the accent bar are gone. `-DEMOSCREEN posts` shows one of each.
Build 62 too: everyone on a call shows on the phone (owner, 2026-12-29): `TeamStore.allOnCall(with:)` and `names()` ("Preston and
Taylor on the phone") on the row, the header line and Call; Sit in on an added person asks for whose call it is (`listenId`).
