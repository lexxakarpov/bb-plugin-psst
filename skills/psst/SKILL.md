---
name: psst
description: Control or troubleshoot Psst, the bb interface in the Mac's notch (double-tap Option), with bb psst.
---

# Psst

Psst is bb in the notch: a small Mac app where the user reads and answers threads, starts new ones, makes projects and attaches screenshots, by keyboard, mouse or voice.

- `bb psst status --json`: helper PID, connection and last error. Start here when the island does not appear.
- `bb psst restart`: relaunch the app. `bb psst rebuild`: recompile it. macOS then asks for the microphone and screen recording again, unless the user has made the signing certificate with `native/certificate.sh`; that adds a key to their login keychain, so run it only when they ask.
- `bb psst route "<text>" --json`: which project, new project, model or existing thread a phrase selects, how many screenshots it asks for, and which model decided. Use it when the wrong project is picked, then suggest a line such as `my shop = webshop` in the `aliases` setting. The phrase may be in any language.
- `bb psst say "<text>"`: puts text into the window. With `--send` it really sends: a thread is created, and a project too if the text asks for one. Only add it when the user asked for that.
- A dictation is sent by a closing command in any language, such as “send it” or «отправляй» (then 1.5 s of silence), Enter or the button. A pause alone sends only with the `autoSend` setting on; it is off by default (`bb plugin config psst`).
- `bb psst status` also names the voice service that reads dictations. It is the one bb uses for its own microphone button (`bb settings ai-services show`); with voice off there, Psst cannot take dictation.
- The bb logo in the notch blinks and looks around while threads run. `bb plugin config psst` has the switch, `liveEyes`: off leaves a still logo while the window is folded. The same switch is in the window's settings menu, “Lively eyes”.
- How dark the open window is: `bb plugin config psst`, `darkness`, a whole number from 0 (clear glass) to 10 (almost black), default 3. The same slider is in the window's settings menu, “Darkness”.
- A picture an agent viewed comes from Claude Code's session log on this Mac (`~/.claude/projects/*/<session>.jsonl`), so it shows even when the file is gone. “the file is gone” means neither has it: another provider, another machine or a log that was cleaned up.
- ⌥↓ and ⌥↑ go through the active threads (working, waiting for the user, failed, or finished and unread), in the open Psst window and in bb itself. From another app: ⌥⌥, holding the second press, with an arrow. In bb they are the commands “Psst: next active thread” and “Psst: previous active thread”; the user sees and changes their keys in Settings, Keyboard.
- The user renames an open thread by clicking its name (⌘R), and one in the list by holding the mouse button down on its name. Holding it down on the dot of a thread marks the thread unread, or read again; ⌘U does it for the open thread. The box beside the name of an open thread archives it with its child threads; “Undo” beside the logo takes that back for ten seconds. When the open thread is archived or deleted, the window goes back to the list by itself.
- A light going round the dot of a thread means that something runs there in the background, whether or not its agent works: a watcher, a command, a helper or a workflow. In an open chat, a line above the field has the name of the oldest one, its age and “Stop”; “2 more” unfolds the others. `bb thread background-tasks list <id>` shows the same tasks.
- Side chats: the bubble with a plus beside the name of an open thread (⌘S) makes a hidden fork of it (`originPluginId: psst`) and opens it below the thread, or beside it with the setting `sideChat` = `beside` (“Side chats and files” in the window's settings menu). It has the context of the thread and writes nothing back. The list shows it below its thread, like the child threads of agents and the side chats made in bb. A side chat that was closed without a message is archived.
- Questions and permission requests of an agent stand in full at the end of its chat, in every provider's threads. The user picks an option, writes an answer of their own (Enter sends it) or clicks “Dismiss”.
- A link to a file opens the file in the window, in a tile of its own below its thread (or beside it, with the same `sideChat` setting): Markdown rendered, code, text and pictures. So write file links as Markdown links with a path, absolute or relative to the thread's folder; `path:12`, `path#L12` and `path#heading` lead to the place. The tile follows changes of the file on disk. Links inside a file open in the same tile, and Esc leads back. ⌘W closes it, ⌘O opens it in bb, a right click on its name offers its app, Finder and its path. Web links and HTML files go to the default browser, PDFs, films and office documents to their apps, folders and other files to Finder. From a thread on another machine only text and pictures open. “There is no file …” above the field means that the link points nowhere.
- Up to four chats and files share the window. The user drags a thread from the sidebar, or an open chat by its name, to the place that lights up; ⌘1 to ⌘4 or a click choose the chat the field below writes to; it is the one at full brightness. ⌘W closes one. Dragging needs the sidebar for threads that are not open yet.
- ⌘E or the arrows beside the gear switch between the narrow and the wide window. A message longer than three lines folds with the arrow at the top right of the field, and scrolls there.
- What another thread writes into an open one stands on a card with the name of that thread (a click opens it), and so does the outcome of a child thread. bb's own instructions for the agent in such messages are left out.
- “@” in a field lists the threads by name or project; Enter, Tab or a click makes a tag. The text then holds `@thread:<id>`, and bb gets it as a mention, as from its own composer. `bb psst say "look at @thread:<id>"` shows up as a tag, too.
- A finished thread counts as read in Psst after it has stayed open for `readAfterSeconds` (default 5; 0 is at once), in the window's settings menu “Mark as read after”. bb's own windows mark a thread read as soon as it is opened.
- `sidebar` (off by default; “Sidebar” in the window's settings menu) keeps Psst's own list of threads at the left of the window, also beside an open chat, instead of below the field. ⌘\ or the button beside the logo slides it out and back. It is not bb's sidebar: its groups and order do not follow bb's list plugin, only `groupByProject`. While the window is open the rows keep their places; the next opening sorts them afresh.
- The line at the foot of the sidebar shows the limits of the accounts in use from the Account Pooler plugin (`bb pool status --json`, asked once a minute): Claude 5h and 7d, ChatGPT 7d. No line means that the plugin is off, or no enabled account of it is active and routed.
- `bb plugin logs psst`: voice service errors, build failures and models that did not answer.

New projects always go into `~/projects/<name>`; a folder that already exists there is used as it is.

If screen recording is switched on in System Settings and Psst still asks for it, the entry belongs to a build with another signature. `tccutil reset ScreenCapture app.psst.island` followed by `bb psst restart` removes it; the user then allows it once more.

Only the user can grant the permissions, in System Settings, Privacy & Security: Microphone, and Screen & System Audio Recording for screenshots.
