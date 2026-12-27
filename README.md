<p align="right"><b>English</b> · <a href="README.ru.md">Русский</a></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-en.png">
  <img src="docs/images/hero-light-en.png" alt="OWA Widget. Meeting in 12 minutes. The link is already here.">
</picture>

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)](#requirements)
[![Apple Silicon & Intel](https://img.shields.io/badge/Apple%20Silicon%20%26%20Intel-universal-lightgrey)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange)](DEVELOPMENT.md)
[![Latest release](https://img.shields.io/github/v/release/ilyabazhenov/mac-owa-widget?label=latest%20release)](https://github.com/ilyabazhenov/mac-owa-widget/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

**OWA Widget** lives in the macOS menu bar and keeps your whole workday within reach: Exchange / OWA, Google and iCloud meetings on one timeline, one-click join for Teams, Zoom, Webex, Google Meet and KTalk, invitation replies and a free slot for the next meeting.

**[Download for macOS](https://github.com/ilyabazhenov/mac-owa-widget/releases/latest)** · [Website](https://ilyabazhenov.github.io/mac-owa-widget/) · [Install](#installation) · [FAQ](#faq)

Free and open source. The first launch needs one Terminal command — see [Installation](#installation).

## At a glance

- **Calendar focus** — the timeline opens at the current hour by default (15:00 at 15:27). Settings → Menu bar and popover also offers the current half hour, next meeting and the previous two-hour offset. Next meeting keeps the current half hour in view during a meeting or when none are left today. Both calendars use this setting.
- **Keep compact calendar on top** — right-click the menu bar icon to enable. Drag by the date, browse days with the arrows and click a meeting for details. The close button turns it off. Screen sharing mode hides it temporarily.
- **Command palette** — press Ctrl+Option+K anywhere or right-click the menu bar icon. Search actions, meetings, watched colleagues and loaded conversations locally. Use @ with at least two characters to query the directory. Return on a contact copies their email. Select Search entire mailbox to search in the mail window. Disabled in screen sharing mode.
- **Movable alerts** — drag a reminder or invitation by its title. Updates stay in place until the panel closes. The next panel uses your configured position.
- **Screen sharing mode** — right-click the menu bar icon before sharing. Look for the crossed-out eye. App windows are covered, the desktop panel disappears and reminders show only the time. This clears OWA Widget notifications and suppresses new system alerts while sync continues. Close system dialogs and external apps separately. Turn it off from the same menu.
- **Desktop widget** — right-click the menu bar icon to show today’s next two meetings, availability and unread Inbox count when mail is enabled. Once today’s meetings end, the panel shows the first later meeting with its date and time. Click a meeting for details. The panel runs while OWA Widget is open. Choose at least one of the three sections in Settings → Menu bar and popover.
- **Next meeting** — a Join button shows up half an hour before the start and stays while the meeting runs.
- **Read-only calendars** remain visible on the timeline. Their events do not affect availability, the desktop meeting list or next-meeting focus.
- **Overlaps side by side** — parallel meetings never stack; the current half hour is highlighted and the past fades out.
- **All-day, out of the way** — on-call shifts, vacations and trips live in their own strip above the timeline.
- **New invitations** — everything waiting for your answer, right at the top.
- **Mail** — unread mail in the popover, a window with folders, search and replies with attachments (the paper clip, ⇧⌘A or drag and drop, up to 25 MB per file and 36 MB per email); turned on in Settings, messages are never stored on disk. Mail can stay out of the popover and open only in its window (the envelope, the menu bar icon’s right-click menu or **Ctrl+Option+M**).
- **A week back, a month ahead** — the arrows or a two-finger swipe on the trackpad.
- **Your way** — three window sizes, light or dark theme, your own display time zone.

---

`09:58–10:00 · join`

### The call is in two minutes. No digging for the link.

The app finds the Teams, Zoom, Webex, Google Meet or KTalk link on its own — in the online meeting field, the location or the description. All that's left is to click.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/menubar-en.png">
  <img src="docs/images/menubar-light-en.png" alt="Menu bar modes, a meeting reminder and the calendar changes panel">
</picture>

- **Smart status** in the menu bar: time until the meeting and until it ends, with a pulse when it's time to join. **Countdown** and **Next / Now / Free** modes are there too.
- A reminder with a **Join** button on the display where your cursor is.
- **Ctrl+Option+J** joins the current meeting from any app; if several start at once, you pick one.
- Moved or cancelled meetings and new invitations show up in a panel you can answer from. Each new or moved meeting says whether the time is free or what it overlaps. A cancelled meeting can be removed from the calendar right there, from its card or the right-click menu — one, or all cancelled ones at once. The ✉︎ counter in the menu bar keeps track of the unanswered ones.

`11:00–11:45 · agenda`

### The whole agenda, not the first 255 characters.

The meeting card shows the description the way it was written: a timetable stays a table, lists stay lists, `https` links are clickable. Participants and your RSVP live there too.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/details-en.png">
    <img src="docs/images/details-light-en.png" alt="Meeting card with RSVP buttons and the agenda" width="460">
  </picture>
</p>

- **Accept**, **Tentative** or **Decline** without opening Outlook; your current response is highlighted. Answer one occurrence or the whole series, add a comment, or answer without emailing the organizer.
- Required and optional participants; long lists collapse so they don't push the agenda away.
- Files attached to an Exchange meeting: a click opens Quick Look; save one or all of them.
- Copy the title, the join link, or the title with time and link in one go.

`13:30–14:00 · new meeting`

### Find the hour when all five are free.

Add people from the Exchange address book and the grid shows everyone's week, while **Best options** suggests a good slot for each day. Pick 30 min, 1 h, 1.5 h or 2 h and only the windows the meeting fits into remain.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/create-meeting-en.png">
  <img src="docs/images/create-meeting-light-en.png" alt="New meeting window with the availability grid and best slot suggestions">
</picture>

- Free, tentative, busy and out of office for every attendee, a week at a time.
- Required and optional attendees; frequent contacts are one click away.
- Book time just for yourself, without attendees. Open the window with **+** or **Ctrl+Option+N**.

`14:30–14:35 · AI assistant`

### Ask your AI assistant about your day. You still make the call.

OWA Widget connects to AI assistants over MCP. The assistant sees your meetings, finds colleagues in the Exchange address book and free time, and creates a meeting only after you confirm it in the app's own window.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/assistant-en.png">
  <img src="docs/images/assistant-light-en.png" alt="The assistant finds a shared free hour and sends the meeting to OWA Widget for confirmation">
</picture>

- Read-only by default; creating meetings is a separate switch.
- Mail is a separate decision: **Let AI assistants read mail** (each client is asked about mail again). Under it, two more switches, both off by default: **Let assistants prepare emails** — an email goes out only after you press **Send** in OWA Widget's panel; **Let assistants change mail marks: read** — the assistant marks conversations read or unread without asking each time, since a mark can be undone and nothing is sent. Moving, flagging and deleting mail are not available to assistants.
- Every meeting goes through a confirmation window: **Send**, **Cancel**, or **Edit** in the regular New Meeting window.
- The assistant knows who you are and tells you apart from namesakes.
- Turn it on in **Settings → AI (MCP)** and copy the ready-made connection line for your MCP client. For example:

  ```bash
  claude mcp add owa-widget -- "/Applications/OWAWidget.app/Contents/Helpers/owawidget-mcp"
  codex mcp add owa-widget -- "/Applications/OWAWidget.app/Contents/Helpers/owawidget-mcp"
  ```

  Any stdio MCP client works the same way: the command is the path to `owawidget-mcp`, with no arguments.
- A new client reads nothing until you allow it in OWA Widget's window. Settings list every client with its name, path and access. OWA Widget works out who connected itself instead of taking the client's word for it.

<details>
<summary>MCP tools</summary>

- **Calendar:** `get_status`, `get_current_and_next`, `list_events`, `get_schedule_stats`, `find_events_with_person`, `get_event_details`, `match_event`, `find_people`, `get_my_org`, `get_person_profile`, `find_free_slots`, `get_changes` (what changed since the last call, by cursor: meetings from the app's own sync, and the inbox for a client allowed to read mail; subscribe to `owawidget://changes` to be told when to call it); `create_meeting`, `cancel_meeting` and `respond_to_meeting` (accept, tentative or decline an invitation — one occurrence or the whole series, with a note or without telling the organizer; by the meeting's `event_id` or by the invitation's `message_id` from mail) — each behind its own switch, confirmed in OWA Widget's window.
- **Mail** (with **Let AI assistants read mail** on): `get_mail_digest`, `list_mail_folders`, `list_mail`, `search_mail`, `get_mail_thread`, `get_mail_message`, `get_mail_attachment` (behind **Let assistants download attachments**, off by default: attachment files and pasted images, up to 150 MB, in pieces of up to 4 MB) — reading marks nothing as read; `prepare_mail` (behind **Let assistants prepare emails**, sent only after **Send** in OWA Widget's panel; `attachments` adds files — an email's or a meeting's by `attachment_id`, or one from the Mac by `path` behind **Allow attaching files from the Mac**; the panel lists each file with where it came from and opens it for a look); `set_mail_read` (behind **Let assistants change mail marks: read**) — marks up to 50 conversations read or unread per call and changes nothing else; `move_mail` and `set_mail_flag` (behind **Let assistants move and flag mail**) — move up to 50 conversations to Archive or the user's own folders (never to Deleted Items, Drafts, Outbox, Junk or Sent; the answer carries an `undo_id` that moves them back) and set or clear their flags.
- **What is allowed:** `get_status` and `get_changes` return `settings` — which switches in Settings → AI (MCP) are on, with their names from the settings window, so a client knows its rights up front instead of by a refusal. Flipping a switch reaches a connected client without reconnecting: the `owawidget://changes` subscription rings, and when the mail tools came or went, `notifications/tools/list_changed` follows.

Answers are kept short so an assistant spends less of its context on them. What changed in November 2026 (no field was renamed; fields that only repeated others are left out, and some are new):

- `list_events`: `query` matches words in any form instead of exact text: each word must start a word of the title, location or organizer ("телефония" finds "телефонии"); a word in capitals ("ИЗТ") is first matched as a whole word, and as a word start only when that finds nothing.
- `search_mail`: a search by filters alone (`from`, `since`/`until`, `has_attachments`, `folder`) finds mail — before, it returned nothing. An empty page always has `more_available: false`.
- `get_mail_thread`: new `detail` (`compact` by default, `full` for the earlier format). In the compact view only the newest message has `to` and `cc`; an older one has no recipients when the same people took part as in the message just above it (the next newer), otherwise `recipients_changed` (`added`: on that newer message and not on this one; `removed`: on this one and not on the newer). A change is named once, on the message where it happened. A message's `subject` appears only when it differs from the conversation's beyond RE:/FW:. A signature after "Best regards", "С уважением" or `--` is cut together with the `---` rule above it (`signature_cut: true`), except with `include_html`. With `more_recipients` on the newest or an older message, that message lists all its recipients. `get_mail_message` is unchanged.
- `get_mail_thread` and `get_mail_message`: a meeting message's `meeting` now also says which calendar meeting it is about and how it stands, as the mail window shows it: `event_id` (as in `list_events`), `my_response` (the user's answer in the calendar), `is_recurring: true` for a series, `cancelled: true`; an invitation lists `conflicts` — the user's other meetings at that time, as `list_events` gives them (no cancelled, declined or all-day ones), when the synced calendar covers that time, and in a thread only on the newest invitation of each meeting. `response` of an attendee's answer is now in snake_case like every other value (`not_responded` instead of `notResponded`) — the one value that changed in form; an attendee's answer is only ever `accepted`, `tentative` or `declined`, as before.
- `list_mail`, `search_mail`, `get_mail_digest`: a conversation of meeting messages of one kind has `kind` (`meeting_request`, `meeting_response`, `meeting_cancellation`), and one with an invitation `meeting: {start, end}` — the time of the calendar meeting, as in the mail window's list.
- `respond_to_meeting`: takes the invitation's `message_id` instead of `event_id`, for a meeting outside the synced window (its period is loaded from the calendar); the same confirmation and error codes, plus `mail_not_allowed` when the client may not read mail.
- With **Let assistants download attachments** on (off by default; `download_attachments` in `settings`) — `get_mail_thread` and `get_mail_message`: every file attachment has `attachment_id` (an attached message, `attached_message: true`, has none). With `include_html`, images attached to the message (pasted screenshots, logos in signatures) stay in `html` as `src="cid:<content_id>"` instead of being left out, and `inline_images` lists them (`content_id`, `attachment_id`, `type`, `size`). New `get_mail_attachment` returns the bytes by `attachment_id`: a whole image as an `image` block, anything else as an embedded `resource`, in pieces of up to 4 MB (`offset`, `next_offset`); Exchange is asked once per file.
- `get_event_details`: files attached to the meeting are in `attachments` (`name`, `type`, `size`, and `attachment_id` with **Let assistants download attachments** on), and the same `get_mail_attachment` returns them, with no access to mail needed. `list_events` and the other lists mark such meetings with `has_attachments: true`.
- `get_mail_thread` with `include_html`: at most 300000 characters of markup per answer. A message past that has `html: null` and `html_omitted`; `get_mail_message` returns its markup whole.
- `list_mail`, `search_mail`, `get_mail_digest`: `to` names at most 3 recipients, one per item (before, one string with all of them), plus `to_more` with how many more. `folder_id` is left out for conversations in the Inbox; `folder` stays, and search results now name their folder.
- `search_mail` and how Exchange matches words: a result must contain every word of `query`, and each word also matches words that start with it and its other forms ("панель" finds "панели", "опти" finds "оптимизировать"); `a OR b` finds any of them. When several plain words find nothing together, the answer has `per_word` (`{word, count}` for up to 4 words, each found alone with the same filters — with `only: "people"`, conversations from people only; `more_available: true` means at least `count`) and a `note`; when no word finds anything alone, the `note` points at the filters. Each word is one more request to Exchange and counts against the assistant's limit; when the limit has no room for them, only the `note` comes.
- `list_mail` and `search_mail`: new `only: "systems"`, the reverse of `only: "people"`: just CI, trackers, no-reply and other automated mail (`from_system`). `search_mail` says in `skipped_from_people` how many it left out. `list_mail` with `only` now gives `next_cursor` (and a `note`) even when its two pages kept nothing; the cursor goes on after the last conversation looked at, not the last one returned. A full `limit` with `since` no longer loses the rest of the page: before, a conversation older than `since` further down the page dropped the cursor.
- `search_mail`: new `only: "people"` leaves out notifications and other automated mail and reads up to 3 pages to fill `limit` (`skipped_notifications` says how many were left out; when 3 pages were not enough, `next_cursor` and a `note`). Exchange gives at most 25 results per request, so a `limit` above 25 now reads a second page instead of returning 25.
- `search_mail`: `suggested_filters` come back for broad searches. Exchange counts them over all results but gives them with the first page only when it holds every result; for a larger set they arrive with a later request of the same search, so a new search asks once more for them (one request, after 0.8 s). For some mid-sized searches Exchange never counts them.

</details>

`16:00–16:15 · search`

### Where was that meeting about the budget?

Search by title, organizer, participants, location and description, a week back and a month ahead. And at the bottom of the window, the colleagues you call most: see who is free and jump into their Teams or Zoom room.

<table>
<tr>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/search-en.png">
  <img src="docs/images/search-light-en.png" alt="Meeting search results grouped by day">
</picture>
</td>
<td width="50%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/colleagues-en.png">
  <img src="docs/images/colleagues-light-en.png" alt="Colleagues section with availability and join buttons">
</picture>
</td>
</tr>
</table>

`17:30–18:00 · personal`

### Work Exchange, personal Google, family iCloud.

Several Exchange / OWA servers, including ones behind Windows single sign-on, and any calendar your Mac already syncs. All on one timeline.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-en.png">
  <img src="docs/images/settings-light-en.png" alt="Accounts list, macOS calendar picker and preferences">
</picture>

- **Microsoft Exchange / OWA**: Exchange 2016, 2019 and Exchange Online, including servers behind Windows single sign-on (NTLM). Several accounts at once.
- **macOS Calendar**: Google, iCloud, local and other Internet Accounts your Mac syncs. Pick which calendars to show. They are read-only: RSVP, new meetings and Colleagues go through OWA.
- Menu bar mode, window size, theme, display time zone, reminders, the join hotkey and invitation alerts in Settings.

`18:00 · privacy`

### Your calendar stays yours.

- **Passwords in Keychain.** Accounts, the meeting cache and attendee history are encrypted on disk with a key kept in the Keychain.
- **Only your server.** Credentials go where you pointed them; a sign-in redirected elsewhere needs your confirmation.
- **HTTPS and certificate pinning.** A changed certificate shows the old and new fingerprints, so a renewal can be told from an intercept.
- **A log with nothing personal.** The diagnostic log stays on your Mac and holds no meeting titles, addresses, passwords or server responses.
- **AI assistant only when you turn it on.** Once it is on, meeting titles, locations, descriptions and attendees go to the AI service you use; check that your company's policy allows it.

---

## Requirements

| | |
|---|---|
| **macOS** | 13 Ventura or later, Apple Silicon or Intel |
| **Calendar** | Exchange 2016, 2019, Online — and/or Google, iCloud via macOS |
| **Network** | Access to Exchange or a corporate VPN; not needed for Mac calendars |

## Installation

Two minutes, once.

1. Download the macOS `.zip` from the [latest release](https://github.com/ilyabazhenov/mac-owa-widget/releases/latest).
2. Unzip it and move `OWAWidget.app` to `/Applications`.
3. Launch it. The icon appears in the menu bar; there is no Dock icon.

   ```bash
   open /Applications/OWAWidget.app
   ```

The app is signed with an Apple Developer ID and notarized by Apple, so macOS opens it like any other app. [Sparkle](https://sparkle-project.org) installs updates with the **Install** button right in the app window: it downloads the update, verifies its signature and relaunches. Automatic checks can be turned off in **Settings › Preferences › Updates**.

## First setup

Open **Settings** from the menu bar icon, go to **Accounts**, click **+** and pick the account type.

**Microsoft Exchange (OWA)**

1. Enter the server URL, your account and password, and a display name. The server URL is the address of your corporate webmail: `mail.company.com`, `https://owa.company.com` or `https://outlook.company.com/owa`. If your company uses Windows single sign-on, enter the account as `DOMAIN\login` with your PC password.
2. Click **Test Connection**, then **Add**. Connect to VPN first if Exchange is only reachable from the corporate network.

**macOS Calendar (Google, iCloud, local)**

1. Allow access to Calendar when macOS asks.
2. Tick the calendars you want and click **Add**. They come from **System Settings › Internet Accounts**; add a Google or iCloud account there if the list is empty.

Allow notifications when macOS asks, so you get reminders before meetings.

## FAQ

**Where do I find my OWA server address?**
It's the address you open corporate webmail with in the browser. Ask your IT department if you are not sure.

**Can I use it without Exchange?**
Yes. Add a **macOS Calendar** account and the widget shows the calendars your Mac syncs. They are read-only: RSVP, new meetings and Colleagues need Exchange / OWA.

**Why does macOS ask for Calendar access?**
Only to read Google, iCloud and local calendars. If you use Exchange / OWA alone, you can decline it.

**Do I need a VPN?**
If Exchange is only reachable from the corporate network, yes: the app needs the same server your browser sees. Google and iCloud calendars don't need it.

**Why is there no Join button for a meeting?**
The button appears when the online meeting field, location or description contains a call link. Check that the organizer added one.

**Where does my data go if I connect an AI assistant?**
The app itself sends it nowhere: the assistant reads it over a local connection on your Mac. What the assistant reads — meeting titles, descriptions and attendees — goes to the AI service you use. While access is off, the assistant sees nothing.

**Can I open an email in OWA Widget from a link — in a notification or a note?**
Yes, the app has `owawidget://` links:

- `owawidget://mail` opens the mail window and brings it to the front;
- `owawidget://thread?id=<id>` opens a conversation;
- `owawidget://message?id=<id>` opens a conversation and scrolls to the message.

MCP hands an AI assistant a ready link: the `open_url` field of `get_mail_thread` and `get_mail_message`. It carries the message's full id, so it keeps working after the app restarts. A short `thread_id` from `list_mail` works in a link too, but only until OWA Widget restarts. With several accounts the link also carries `account=<account_id>`. A notification that opens the email when clicked:

```bash
terminal-notifier -title "Important email" -message "Release 1.3" -open "owawidget://message?id=…"
```

Links only open the window: nothing can be sent, deleted or changed through them. An email opened from a link is marked as read just as when you open it yourself (the setting is in Mail). With mail turned off, a link does nothing.

**Why does macOS ask for access to the Keychain?**
The account passwords and the key that encrypts app data live in the Keychain. macOS asks when an app with a different signature reads them, for example the first time after updating from a version released before the app was signed with a Developer ID. Click **Always Allow**: plain **Allow** lets the app in for this launch only, and the question comes back next time.

## Diagnostics

On every launch OWA Widget writes a short lifecycle log: launch, menu bar icon, account state, sync errors. It holds metadata only — no meeting titles, email addresses or passwords.

```text
~/Library/Application Support/OWAWidget/diagnostic.log           # current session
~/Library/Application Support/OWAWidget/diagnostic.previous.log  # previous session
```

- **The menu bar icon is visible:** right-click it → **Copy diagnostics**. The report lands on the clipboard.
- **The icon is missing:** open the file directly:

  ```bash
  open ~/Library/Application\ Support/OWAWidget/diagnostic.log
  ```

Attach it to a [GitHub issue](https://github.com/ilyabazhenov/mac-owa-widget/issues); it is usually enough to see where launch or sync went wrong.

**The app stutters or freezes.** The log already notes every moment the app was busy for more than 50 ms, with the parts of the window that redrew. For a closer look, lower the bar to one frame, quit and relaunch OWA Widget, repeat what stutters, and copy the diagnostics:

```bash
defaults write com.owawidget.MacOwaWidget perfSlowTurnMs 16
```

Turn it back off afterwards with `defaults delete com.owawidget.MacOwaWidget perfSlowTurnMs`.

## Development

Building from source, architecture, screenshots and releases are covered in [DEVELOPMENT.md](DEVELOPMENT.md).

## License

[MIT](LICENSE)
